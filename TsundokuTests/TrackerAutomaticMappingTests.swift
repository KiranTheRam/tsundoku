import XCTest
@testable import Tsundoku

final class TrackerAutomaticMappingTests: XCTestCase {
    func testUnrecognizedFilesMoveFirstWithoutChangingCatalogOrderWithinGroups() {
        let items = [book("c1", number: 1), book("extra", number: 1.5),
                     book("c2", number: 2), book("outside", number: 9)]
        let ordered = TrackerAutomaticMapping.prioritizingUnrecognized(
            items, progress: { $0 }, overrides: [:], chapterTotal: 2, volumeTotal: nil
        )
        XCTAssertEqual(ordered.map(\.bookID), ["extra", "outside", "c1", "c2"])
        let resolved = TrackerAutomaticMapping.prioritizingUnrecognized(
            items, progress: { $0 }, overrides: ["extra": .init(), "outside": .init(chapterProgress: 2)],
            chapterTotal: 2, volumeTotal: nil
        )
        XCTAssertEqual(resolved.map(\.bookID), items.map(\.bookID))
    }

    func testTrackerOptionsRespectKnownTotalsAndDoNotInventUnknownRanges() {
        let options = TrackerProgressOptions(total: 12)
        XCTAssertEqual(options.numbers, 0...12)
        XCTAssertEqual(options.matchingNumber(" 12 "), 12)
        for query in ["13", "-1", "1.5", "extra", ""] { XCTAssertNil(options.matchingNumber(query)) }
        for total in [nil, 0, -1, 100_001] as [Int?] {
            XCTAssertNil(TrackerProgressOptions(total: total).numbers)
            XCTAssertNil(TrackerProgressOptions(total: total).matchingNumber("1"))
        }
    }

    func testCommonFilenameNumbersAndMetadataFallback() {
        for name in ["Manga v03.cbz", "Manga Vol. 03.cbz", "Volume 3", "Manga_volume_003.zip"] {
            XCTAssertEqual(resolve(name).mapping, TrackerManualItemProgress(volumeProgress: 3), name)
        }
        for name in ["Manga c027.cbz", "Manga Ch. 27", "Manga Chapter 027", "Chapter_27.zip", "Manga Ch27.0.cbz"] {
            XCTAssertEqual(resolve(name).mapping, TrackerManualItemProgress(chapterProgress: 27), name)
        }
        XCTAssertEqual(TrackerAutomaticMapping.resolve(book("1", number: 3, unit: .volume)).mapping,
                       TrackerManualItemProgress(volumeProgress: 3))
    }

    func testChapterWithinVolumeDoesNotDeclareWholeVolumeRead() {
        XCTAssertEqual(resolve("Manga v03 c027.cbz").mapping, TrackerManualItemProgress(chapterProgress: 27))
    }

    func testSpecialDecimalRangeAndAmbiguousNamesDoNotFallBackToProviderInteger() {
        for name in ["Manga Chapter 12.5.cbz", "Manga c001-010.cbz", "Manga c012a.cbz",
                     "Manga c01 c02.cbz", "Manga Extra c003.cbz", "Manga Volume 0.cbz",
                     "Manga c999999999999999999999999.cbz"] {
            XCTAssertNil(resolve(name).mapping, name)
        }
    }

    func testProviderSpecialFlagRequiresChoiceEvenWithIntegerFilename() {
        let item = TrackerBookProgress(bookID: "special", numberSort: 3, completed: true,
                                      fileName: "Manga c003.cbz", isSpecial: true)
        XCTAssertNil(TrackerAutomaticMapping.resolve(item).mapping)
        XCTAssertEqual(TrackerAutomaticMapping.resolve(item, overrides: ["special": .init(chapterProgress: 3)]).mapping,
                       .init(chapterProgress: 3))
    }

    func testUnnumberedFileDoesNotGuessFromYearOrSeriesDigits() {
        let item = TrackerBookProgress(bookID: "123", numberSort: -100000, completed: true,
                                      title: "Manga 2026", number: "Manga 2026", fileName: "Manga 2026.cbz")
        XCTAssertNil(TrackerAutomaticMapping.resolve(item).mapping)
    }

    func testMixedCatalogHasIndependentChapterAndVolumeProgress() {
        let result = evaluate([book("v1", number: 1, unit: .volume),
                               book("c6", number: 6), book("v2", number: 2, unit: .volume, completed: false)],
                              chapterTotal: 20, volumeTotal: 3)
        XCTAssertTrue(result.canPublish)
        XCTAssertEqual(result.desiredState?.chapterProgress, 6)
        XCTAssertEqual(result.desiredState?.volumeProgress, 1)
        XCTAssertEqual(result.desiredState?.status, .current)
    }

    func testReadFileNumberReflectsTrackerEvenWhenEarlierFileIsUnread() {
        let result = evaluate([book("c1", number: 1, completed: false), book("c27", number: 27)])
        XCTAssertEqual(result.desiredState?.chapterProgress, 27)
        XCTAssertEqual(result.desiredState?.status, .current)
    }

    func testVolumeOnlyOmitsChapterProgressAndUnreadResetsOnlyVolumes() {
        let result = evaluate([book("v1", number: 1, unit: .volume, completed: false)])
        XCTAssertNil(result.desiredState?.chapterProgress)
        XCTAssertEqual(result.desiredState?.volumeProgress, 0)
    }

    func testNewFilesAreAutomaticallyMappedWithoutExpandingStoredOverrides() {
        let exceptions = ["bonus": TrackerManualItemProgress()]
        let result = evaluate([book("c1", number: 1), book("c2", number: 2), book("bonus", number: 1.5)],
                              overrides: exceptions, chapterTotal: 2)
        XCTAssertEqual(result.desiredState?.chapterProgress, 2)
        XCTAssertEqual(result.desiredState?.status, .completed)
    }

    func testUnknownSpecialDoesNotBlockOrdinaryProgressButCompletionWaitsForChoice() {
        let items = [book("c1", number: 1), book("c2", number: 2), book("bonus", number: 1.5)]
        let result = evaluate(items, chapterTotal: 2)
        XCTAssertTrue(result.canPublish)
        XCTAssertEqual(result.desiredState?.chapterProgress, 2)
        XCTAssertEqual(result.desiredState?.status, .current)
        XCTAssertNotNil(result.notice)
        let excluded = evaluate(items, overrides: ["bonus": .init()], chapterTotal: 2)
        XCTAssertEqual(excluded.desiredState?.status, .completed)
    }

    func testExcludedUnreadExtraDoesNotBlockCompletion() {
        let result = evaluate([book("c1", number: 1), book("bonus", number: 1.5, completed: false)],
                              overrides: ["bonus": .init()], chapterTotal: 1)
        XCTAssertEqual(result.desiredState?.status, .completed)
    }

    func testManualExceptionCanMapBothDimensionsAndOverridesFilename() {
        let item = book("bonus", number: 1.5, name: "Manga c001.5.cbz")
        let result = evaluate([item], overrides: ["bonus": .init(chapterProgress: 6, volumeProgress: 1)],
                              chapterTotal: 6, volumeTotal: 1)
        XCTAssertEqual(result.desiredState?.chapterProgress, 6)
        XCTAssertEqual(result.desiredState?.volumeProgress, 1)
        XCTAssertEqual(result.desiredState?.status, .completed)
    }

    func testKnownTrackerTotalRejectsAutomaticExtraAndInvalidManualOverride() {
        let items = [book("c1", number: 1), book("extra", number: 2)]
        let automatic = evaluate(items, chapterTotal: 1)
        XCTAssertEqual(automatic.desiredState?.chapterProgress, 1)
        XCTAssertEqual(automatic.desiredState?.status, .current)
        XCTAssertTrue(automatic.canPublish)
        let explicit = evaluate(items, overrides: ["extra": .init(chapterProgress: 2)], chapterTotal: 1)
        XCTAssertFalse(explicit.canPublish)
        XCTAssertEqual(explicit.desiredState?.status, .current)
    }

    func testDuplicateFilesForOneChapterRequireAllPartsRead() {
        let result = evaluate([book("part1", number: 1), book("part2", number: 1, completed: false)])
        XCTAssertEqual(result.desiredState?.chapterProgress, 0)
        XCTAssertEqual(result.desiredState?.status, .current)
    }

    func testEmptyMappingAndAllExcludedDoNotPublishZeroes() {
        let result = evaluate([book("extra", number: 1.5)], overrides: ["extra": .init()])
        XCTAssertNil(result.desiredState)
        XCTAssertFalse(result.canPublish)
    }

    func testRemovedExceptionDoesNotControlAbsentDimension() {
        let result = evaluate([book("v1", number: 1, unit: .volume)],
                              overrides: ["gone": .init(chapterProgress: 99)])
        XCTAssertNil(result.desiredState?.chapterProgress)
        XCTAssertEqual(result.desiredState?.volumeProgress, 1)
    }

    func testAutomaticRulePersistsExclusionAndCustomValueWithStableFingerprint() throws {
        let rule = TrackerProgressRule.automatic(overrides: ["extra": .init(), "custom": .init(chapterProgress: 10)])
        let encoded = try JSONEncoder().encode(rule)
        XCTAssertEqual(try JSONDecoder().decode(TrackerProgressRule.self, from: encoded), rule)
        let old = Data(#"{"schemaVersion":2,"kind":"manualPerItem","mappings":{"a":{"volumeProgress":3}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(TrackerProgressRule.self, from: old),
                       .manualPerItem(["a": .init(volumeProgress: 3)]))
        let desired = TrackerDesiredState(chapterProgress: 10, volumeProgress: nil, status: .current)
        let automatic = TrackerProgressFingerprint(linkID: "link", service: .aniList, mediaID: 1,
                                                  update: desired, rule: .automatic(overrides: [:]))
        let excluded = TrackerProgressFingerprint(linkID: "link", service: .aniList, mediaID: 1,
                                                 update: desired, rule: .automatic(overrides: ["extra": .init()]))
        XCTAssertNotEqual(automatic, excluded)
    }

    func testKavitaFilenameAndSpecialFlagSurviveCacheAndLiveSnapshot() throws {
        let json = Data(#"{"id":12,"range":"12","minNumber":12,"sortOrder":12,"pages":100,"isSpecial":false,"title":"A title without a number","titleName":"","files":[{"id":1,"filePath":"/private/manga/Series v02 c012.cbz","pages":100,"bytes":1000,"format":1}],"pagesRead":100,"volumeId":2,"format":1}"#.utf8)
        let dto = try JSONDecoder().decode(KavitaChapterDTO.self, from: json)
        let original = dto.domain(serverID: ServerID(), seriesID: 1, libraryID: 1)
        XCTAssertEqual(original.trackerFileName, "Series v02 c012.cbz")
        XCTAssertEqual(original.trackerIsSpecial, false)
        let cached = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(original))
        let sequenced = cached.withSequence(.series(seriesID: "1", volumeID: "2"))
        XCTAssertEqual(sequenced.trackerFileName, original.trackerFileName)
        XCTAssertEqual(TrackerAutomaticMapping.resolve(TrackerBookProgress(book: sequenced)).mapping,
                       .init(chapterProgress: 12))
        let series = Series(key: original.seriesKey, libraryID: "1", title: "Fixture", summary: "",
            status: "ongoing", readingDirection: "LEFT_TO_RIGHT", genres: [], tags: [],
            booksCount: 1, booksReadCount: 1, booksInProgressCount: 0, lastModified: nil)
        let snapshot = try XCTUnwrap(TrackerSeriesSnapshot.live(series: series, books: [sequenced]))
        XCTAssertEqual(snapshot.books.first?.progress.fileName, original.trackerFileName)
        XCTAssertEqual(snapshot.books.first?.progress.isSpecial, false)
    }

    func testBuild99BookPayloadStillDecodesWithoutFilenameAndSpecialFields() throws {
        let json = Data(#"{"id":12,"range":"12","minNumber":12,"sortOrder":12,"pages":100,"isSpecial":false,"pagesRead":0,"volumeId":2,"format":1}"#.utf8)
        let dto = try JSONDecoder().decode(KavitaChapterDTO.self, from: json)
        let original = dto.domain(serverID: ServerID(), seriesID: 1, libraryID: 1)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        payload.removeValue(forKey: "trackerFileName")
        payload.removeValue(forKey: "trackerIsSpecial")
        let cached = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertNil(cached.trackerFileName)
        XCTAssertNil(cached.trackerIsSpecial)
        XCTAssertEqual(TrackerAutomaticMapping.resolve(TrackerBookProgress(book: cached)).mapping,
                       .init(chapterProgress: 12))
    }

    private func resolve(_ name: String) -> TrackerAutomaticMapping.Resolution {
        TrackerAutomaticMapping.resolve(book("file", number: 1, name: name))
    }

    private func book(_ id: String, number: Double, unit: TrackerProgressUnit = .chapter,
                      completed: Bool = true, name: String? = nil) -> TrackerBookProgress {
        TrackerBookProgress(bookID: id, numberSort: number, completed: completed, trackerProgressUnit: unit,
                            number: String(number), fileName: name)
    }

    private func evaluate(_ books: [TrackerBookProgress], overrides: [String: TrackerManualItemProgress] = [:],
                          chapterTotal: Int? = nil, volumeTotal: Int? = nil) -> TrackerProgressEvaluation {
        TrackerProgressCalculator.evaluate(rule: .automatic(overrides: overrides), books: books,
                                          trackerChapterTotal: chapterTotal, trackerVolumeTotal: volumeTotal)
    }
}
