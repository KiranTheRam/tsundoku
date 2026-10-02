import XCTest
@testable import Tsundoku

final class TrackerProgressRuleTests: XCTestCase {
    func testVolumeRuleProducesOnlyCompletedVolumeProgress() throws {
        let partialFirst = evaluate(
            .volumesFromBookNumber(offset: 0),
            books: [book("v1", 1, false, .volume)]
        )
        XCTAssertEqual(partialFirst.desiredState?.chapterProgress, nil)
        XCTAssertEqual(partialFirst.desiredState?.volumeProgress, 0)
        XCTAssertEqual(partialFirst.desiredState?.status, .current)

        let completedFirst = evaluate(
            .volumesFromBookNumber(offset: 0),
            books: [book("v1", 1, true, .volume), book("v2", 2, false, .volume)]
        )
        XCTAssertEqual(completedFirst.desiredState?.chapterProgress, nil)
        XCTAssertEqual(completedFirst.desiredState?.volumeProgress, 1)
        XCTAssertEqual(completedFirst.desiredState?.status, .current)
    }

    func testChapterRuleProducesOnlyChapterProgressAndSortsInput() throws {
        let result = evaluate(
            .chaptersFromCompletedItemCount(offset: 0),
            books: [
                book("c3", 3, true, .chapter),
                book("c1", 1, true, .chapter),
                book("c2", 2, false, .chapter)
            ]
        )

        XCTAssertEqual(result.desiredState?.chapterProgress, 1)
        XCTAssertNil(result.desiredState?.volumeProgress)
    }

    func testManualRuleCanDeliberatelyProduceBothDimensions() throws {
        let rule = TrackerProgressRule.manualPerItem([
            "one": TrackerManualItemProgress(chapterProgress: 6, volumeProgress: 1),
            "two": TrackerManualItemProgress(chapterProgress: 12, volumeProgress: 2)
        ])
        let result = evaluate(rule, books: [book("one", 1, true), book("two", 2, true)])

        XCTAssertEqual(result.desiredState?.chapterProgress, 12)
        XCTAssertEqual(result.desiredState?.volumeProgress, 2)
        XCTAssertEqual(result.desiredState?.status, .completed)
    }

    func testManualRuleIgnoresMappingsForItemsNoLongerInCatalog() throws {
        let rule = TrackerProgressRule.manualPerItem([
            "current": TrackerManualItemProgress(volumeProgress: 1),
            "removed": TrackerManualItemProgress(chapterProgress: 99)
        ])
        let result = evaluate(rule, books: [book("current", 1, true, .volume)])

        XCTAssertNil(result.desiredState?.chapterProgress)
        XCTAssertEqual(result.desiredState?.volumeProgress, 1)
        XCTAssertEqual(result.desiredState?.status, .completed)
    }

    func testGapsAndDecimalSpecialsNeverAdvancePastConfidentSequenceOrComplete() throws {
        let gap = evaluate(
            .chaptersFromBookNumber(offset: 0),
            books: [book("one", 1, true), book("three", 3, true)]
        )
        XCTAssertEqual(gap.desiredState?.chapterProgress, 1)
        XCTAssertEqual(gap.desiredState?.status, .current)
        XCTAssertNotNil(gap.notice)

        let special = evaluate(
            .chaptersFromBookNumber(offset: 0),
            books: [book("one", 1, true), book("special", 1.5, true), book("two", 2, true)]
        )
        XCTAssertEqual(special.desiredState?.chapterProgress, 2)
        XCTAssertEqual(special.desiredState?.status, .current)
        XCTAssertNotNil(special.notice)
    }

    func testCompletionRequiresAccountableCatalogAndMatchingTrackerTotal() throws {
        let books = [book("one", 1, true), book("two", 2, true)]
        let complete = TrackerProgressCalculator.evaluate(
            rule: .volumesFromBookNumber(offset: 0),
            books: books,
            trackerVolumeTotal: 2
        )
        XCTAssertEqual(complete.desiredState?.status, .completed)

        let mismatch = TrackerProgressCalculator.evaluate(
            rule: .volumesFromBookNumber(offset: 0),
            books: books,
            trackerVolumeTotal: 3
        )
        XCTAssertEqual(mismatch.desiredState?.volumeProgress, 2)
        XCTAssertEqual(mismatch.desiredState?.status, .current)
        XCTAssertTrue(mismatch.canPublish)
        XCTAssertTrue(mismatch.notice?.contains("does not match the tracker total") == true)
    }

    func testAuthoritativeUnreadIsExplicitZeroOnlyForControlledDimension() throws {
        let books = [book("one", 1, false), book("two", 2, false)]
        let chapters = evaluate(.chaptersFromBookNumber(offset: 0), books: books)
        XCTAssertEqual(chapters.desiredState?.chapterProgress, 0)
        XCTAssertNil(chapters.desiredState?.volumeProgress)

        let volumes = evaluate(.volumesFromCompletedItemCount(offset: 0), books: books)
        XCTAssertNil(volumes.desiredState?.chapterProgress)
        XCTAssertEqual(volumes.desiredState?.volumeProgress, 0)
    }

    func testLegacyRuleRepresentationsDecodeAndMigrateOnlyFromPersistedItemIntent() throws {
        let decoder = JSONDecoder()
        let oldBookNumber = try decoder.decode(
            TrackerProgressRule.self,
            from: Data(#"{"bookNumber":{"offset":1}}"#.utf8)
        )
        let oldCount = try decoder.decode(
            TrackerProgressRule.self,
            from: Data(#"{"completedBookCount":{"offset":-1}}"#.utf8)
        )
        let oldManual = try decoder.decode(
            TrackerProgressRule.self,
            from: Data(#"{"manualPerBook":{"_0":{"a":7}}}"#.utf8)
        )

        XCTAssertEqual(
            oldBookNumber.resolvingLegacyIntent(using: [book("a", 1, true, .volume)]),
            .volumesFromBookNumber(offset: 1)
        )
        XCTAssertEqual(
            oldCount.resolvingLegacyIntent(using: [book("a", 1, true, .chapter)]),
            .chaptersFromCompletedItemCount(offset: -1)
        )
        XCTAssertEqual(
            oldManual.resolvingLegacyIntent(using: [book("a", 1, true, .volume)]),
            .manualPerItem(["a": TrackerManualItemProgress(volumeProgress: 7)])
        )
        XCTAssertNil(oldBookNumber.resolvingLegacyIntent(using: [
            book("a", 1, true, .chapter), book("b", 2, true, .volume)
        ]))
    }

    func testVersionTwoRulesRoundTrip() throws {
        let rules: [TrackerProgressRule] = [
            .chaptersFromBookNumber(offset: 1),
            .chaptersFromCompletedItemCount(offset: -1),
            .volumesFromBookNumber(offset: 0),
            .volumesFromCompletedItemCount(offset: 2),
            .manualPerItem(["a": TrackerManualItemProgress(chapterProgress: 3, volumeProgress: 1)]),
            .disabled
        ]
        for rule in rules {
            XCTAssertEqual(try JSONDecoder().decode(TrackerProgressRule.self, from: JSONEncoder().encode(rule)), rule)
        }
    }

    func testInitialReconciliationComparesOnlyKnownDimensions() {
        let desired = TrackerDesiredState(chapterProgress: nil, volumeProgress: 2, status: .current)
        XCTAssertEqual(
            TrackerInitialReconciliationPolicy.decision(
                desired: desired,
                remote: .entry(remote(chapters: 99, volumes: 2, status: .current))
            ),
            .alreadyEqual
        )
        XCTAssertEqual(
            TrackerInitialReconciliationPolicy.decision(
                desired: desired,
                remote: .entry(remote(chapters: 99, volumes: 3, status: .current))
            ),
            .reviewRequired
        )
        XCTAssertEqual(
            TrackerInitialReconciliationPolicy.decision(
                desired: desired,
                remote: .entry(remote(chapters: 99, volumes: 1, status: .current))
            ),
            .providerAhead
        )
    }

    func testProgressFingerprintDistinguishesDimensionsStatusAndRule() {
        let base = fingerprint(.init(chapterProgress: 3, volumeProgress: nil, status: .current))
        let volume = fingerprint(.init(chapterProgress: nil, volumeProgress: 3, status: .current))
        let status = fingerprint(.init(chapterProgress: 3, volumeProgress: nil, status: .completed))
        let otherRule = TrackerProgressFingerprint(
            linkID: "link",
            service: .aniList,
            mediaID: 1,
            update: .init(chapterProgress: 3, volumeProgress: nil, status: .current),
            rule: .chaptersFromCompletedItemCount(offset: 0)
        )

        XCTAssertNotEqual(base, volume)
        XCTAssertNotEqual(base, status)
        XCTAssertNotEqual(base, otherRule)
    }

    func testProgressFingerprintCanonicalizesEquivalentRuleEncodings() throws {
        let decoded = try JSONDecoder().decode(
            TrackerProgressRule.self,
            from: Data(#"{"offset":0,"schemaVersion":2,"kind":"chaptersFromBookNumber"}"#.utf8)
        )
        let desired = TrackerDesiredState(chapterProgress: 3, volumeProgress: nil, status: .current)

        XCTAssertEqual(
            fingerprint(desired),
            TrackerProgressFingerprint(
                linkID: "link",
                service: .aniList,
                mediaID: 1,
                update: desired,
                rule: decoded
            )
        )
    }

    private func evaluate(
        _ rule: TrackerProgressRule,
        books: [TrackerBookProgress]
    ) -> TrackerProgressEvaluation {
        TrackerProgressCalculator.evaluate(rule: rule, books: books)
    }

    private func book(
        _ id: String,
        _ number: Double,
        _ completed: Bool,
        _ unit: TrackerProgressUnit = .chapter
    ) -> TrackerBookProgress {
        TrackerBookProgress(bookID: id, numberSort: number, completed: completed, trackerProgressUnit: unit)
    }

    private func remote(
        chapters: Int,
        volumes: Int?,
        status: TrackerListStatus
    ) -> TrackerRemoteEntry {
        TrackerRemoteEntry(
            mediaID: 1,
            chapterProgress: chapters,
            volumeProgress: volumes,
            status: status,
            updatedAt: nil
        )
    }

    private func fingerprint(_ desired: TrackerDesiredState) -> TrackerProgressFingerprint {
        TrackerProgressFingerprint(
            linkID: "link",
            service: .aniList,
            mediaID: 1,
            update: desired,
            rule: .chaptersFromBookNumber(offset: 0)
        )
    }
}
