import Foundation
import SwiftData
import XCTest
@testable import Tsundoku

final class TrackerMatchPolicyTests: XCTestCase {
    func testExactPrimaryAndAlternateTitlesAreAutomatic() {
        let primary = TrackerMatchPolicy.evaluate(
            identity: identity("Frieren"),
            candidates: [media(1, "Frieren")]
        )
        let alternate = TrackerMatchPolicy.evaluate(
            identity: identity("Sousou no Frieren", alternates: ["Frieren"]),
            candidates: [media(2, "Frieren: Beyond Journey's End", alternates: ["Frieren"])]
        )

        XCTAssertEqual(primary.automaticCandidate?.media.id, 1)
        XCTAssertEqual(alternate.automaticCandidate?.media.id, 2)
    }

    func testNormalizationHandlesPunctuationCaseDiacriticsAndLocalizedTitles() {
        let evaluation = TrackerMatchPolicy.evaluate(
            identity: identity("Komi-san wa, Komyushou desu!", alternates: ["Kómi Can't Communicate"]),
            candidates: [media(1, "KOMI CANT COMMUNICATE")]
        )

        XCTAssertEqual(evaluation.automaticCandidate?.media.id, 1)
        XCTAssertEqual(
            TrackerMatchPolicy.normalized("À Silent—Voice & Friends"),
            "a silent voice and friends"
        )
    }

    func testInsufficientMarginIsAmbiguousAndOrderingIsStable() {
        let candidates = [
            media(20, "Blue Lock"),
            media(10, "Blue Period")
        ]
        let forward = TrackerMatchPolicy.evaluate(identity: identity("Blue"), candidates: candidates)
        let reverse = TrackerMatchPolicy.evaluate(identity: identity("Blue"), candidates: candidates.reversed())

        XCTAssertEqual(forward.outcome, .ambiguous)
        XCTAssertNil(forward.automaticCandidate)
        XCTAssertEqual(forward.candidates.map(\.media.id), reverse.candidates.map(\.media.id))
    }

    func testContradictoryYearAndFormatPreventAutomaticLink() {
        let evaluation = TrackerMatchPolicy.evaluate(
            identity: TrackerSeriesIdentity(primaryTitle: "Orange", year: 2012, format: "MANGA"),
            candidates: [
                media(1, "Orange", year: 2022, format: "NOVEL")
            ]
        )

        XCTAssertEqual(evaluation.outcome, .noMatch)
        XCTAssertNil(evaluation.automaticCandidate)
        XCTAssertEqual(evaluation.candidates.first?.contradictions.count, 2)
    }

    private func identity(_ title: String, alternates: [String] = []) -> TrackerSeriesIdentity {
        TrackerSeriesIdentity(primaryTitle: title, alternateTitles: alternates)
    }

    private func media(
        _ id: Int,
        _ title: String,
        alternates: [String] = [],
        year: Int? = nil,
        format: String? = nil
    ) -> TrackerMedia {
        TrackerMedia(
            id: id,
            title: title,
            alternateTitle: alternates.first,
            total: nil,
            alternateTitles: alternates,
            year: year,
            format: format
        )
    }
}

@MainActor
final class TrackerLibraryScannerTests: XCTestCase {
    func testOnlyMangaScopeIsScannedAndServicesRemainIndependent() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let manga = series(serverID: serverID, id: "manga", libraryID: "1", title: "Frieren", type: .manga)
        let books = series(serverID: serverID, id: "books", libraryID: "2", title: "Novel", type: .other)
        container.mainContext.insert(CachedSeriesRecord(series: manga))
        container.mainContext.insert(CachedSeriesRecord(series: books))
        try container.mainContext.save()

        let probe = SearchProbe(response: [media(7, "Frieren")])
        let links = LinkProbe(outcome: .linked)
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe, linkProbe: links)
        let scope = TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])

        await scanner.scan(service: .aniList, scope: scope)
        await scanner.scan(service: .myAnimeList, scope: scope)

        let observedQueries = await probe.queries()
        let observedServices = await links.services()
        XCTAssertEqual(observedQueries, ["Frieren", "Frieren"])
        XCTAssertEqual(Set(observedServices), Set(TrackerService.allCases))
        let records = try container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records.allSatisfy { $0.seriesID == "manga" && $0.outcome == .linked })
    }

    func testConfidentIdentityAndProgressConflictRemainSeparateOutcomes() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let value = series(serverID: serverID, id: "conflict", libraryID: "1", title: "Frieren")
        container.mainContext.insert(CachedSeriesRecord(series: value))
        try container.mainContext.save()

        let probe = SearchProbe(response: [media(7, "Frieren")])
        let links = LinkProbe(outcome: .reviewRequired(TrackerLinkReconciliation(
            desiredChapterProgress: 1,
            desiredVolumeProgress: 1,
            desiredStatus: .current,
            remoteEntry: TrackerRemoteEntry(
                mediaID: 7,
                chapterProgress: 2,
                volumeProgress: 2,
                status: .current,
                updatedAt: nil
            ),
            decision: .reviewRequired,
            observedAt: .now
        )))
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe, linkProbe: links)

        await scanner.scan(
            service: .aniList,
            scope: TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        )

        let record = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>()).first)
        XCTAssertEqual(record.outcome, .matchFoundNeedsProgressReview)
        XCTAssertEqual(record.matchedMediaID, 7)
        let linkedServices = await links.services()
        XCTAssertEqual(linkedServices, [.aniList])
    }

    func testAlreadyLinkedIgnoredAndUnchangedNoMatchAreSkipped() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let linked = series(serverID: serverID, id: "linked", libraryID: "1", title: "Linked")
        let ignored = series(serverID: serverID, id: "ignored", libraryID: "1", title: "Ignored")
        let noMatch = series(serverID: serverID, id: "no-match", libraryID: "1", title: "No Match")
        [linked, ignored, noMatch].forEach { container.mainContext.insert(CachedSeriesRecord(series: $0)) }
        container.mainContext.insert(TrackerLinkRecord(
            serverID: serverID,
            seriesID: linked.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 1,
            mediaTitle: "Linked",
            rule: .chaptersFromBookNumber(offset: 0),
            state: .active
        ))
        let ignoredRecord = TrackerMatchRecord(
            series: ignored,
            service: .aniList,
            identity: TrackerSeriesIdentity(series: ignored),
            outcome: .ignored
        )
        ignoredRecord.userDecisionRaw = TrackerMatchUserDecision.noSuitableMatch.rawValue
        container.mainContext.insert(ignoredRecord)
        container.mainContext.insert(TrackerMatchRecord(
            series: noMatch,
            service: .aniList,
            identity: TrackerSeriesIdentity(series: noMatch),
            outcome: .noMatch
        ))
        try container.mainContext.save()

        let probe = SearchProbe(response: [])
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe)
        await scanner.scan(
            service: .aniList,
            scope: TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        )

        let observedQueries = await probe.queries()
        XCTAssertTrue(observedQueries.isEmpty)
        let records = try container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())
        XCTAssertEqual(records.first(where: { $0.seriesID == "ignored" })?.outcome, .ignored)
        XCTAssertEqual(records.first(where: { $0.seriesID == "no-match" })?.outcome, .noMatch)
        XCTAssertEqual(records.first(where: { $0.seriesID == "linked" })?.outcome, .linked)
    }

    func testNewAndChangedSeriesAreProcessedIncrementally() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let original = series(serverID: serverID, id: "one", libraryID: "1", title: "Original")
        let record = CachedSeriesRecord(series: original)
        container.mainContext.insert(record)
        try container.mainContext.save()

        let probe = SearchProbe(response: [])
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe)
        let scope = TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        await scanner.scan(service: .aniList, scope: scope)
        await scanner.scan(service: .aniList, scope: scope)
        let initialQueries = await probe.queries()
        XCTAssertEqual(initialQueries.count, 1)

        let changed = series(
            serverID: serverID,
            id: "one",
            libraryID: "1",
            title: "Original",
            alternates: ["New Alternate"],
            modifiedAt: Date(timeIntervalSince1970: 100)
        )
        record.payload = try JSONEncoder().encode(changed)
        record.cachedAt = .now
        try container.mainContext.save()
        await scanner.scan(service: .aniList, scope: scope)

        let changedQueries = await probe.queries()
        XCTAssertGreaterThanOrEqual(changedQueries.count, 2)
        XCTAssertTrue(changedQueries.contains("New Alternate"))
    }

    func testSearchesAreDeduplicatedBoundedAndOffMainThread() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let values = [
            series(serverID: serverID, id: "1", libraryID: "1", title: "Same Title"),
            series(serverID: serverID, id: "2", libraryID: "1", title: "same-title"),
            series(serverID: serverID, id: "3", libraryID: "1", title: "Third"),
            series(serverID: serverID, id: "4", libraryID: "1", title: "Fourth")
        ]
        values.forEach { container.mainContext.insert(CachedSeriesRecord(series: $0)) }
        try container.mainContext.save()

        let probe = SearchProbe(response: [], delay: .milliseconds(40))
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe)
        await scanner.scan(
            service: .aniList,
            scope: TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        )

        let observedQueries = await probe.queries()
        let maximumConcurrency = await probe.maximumConcurrency()
        let observedMainThread = await probe.observedMainThread()
        XCTAssertEqual(Set(observedQueries).count, 3)
        XCTAssertLessThanOrEqual(maximumConcurrency, 2)
        XCTAssertFalse(observedMainThread)
    }

    func testRateLimitAlsoBlocksForcedScanUntilCooldownExpires() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let value = series(serverID: serverID, id: "one", libraryID: "1", title: "Rate Limited")
        container.mainContext.insert(CachedSeriesRecord(series: value))
        try container.mainContext.save()

        let retryAt = Date().addingTimeInterval(3_600)
        let probe = SearchProbe(response: [], errors: [.rateLimited(retryAt), nil])
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe)
        let scope = TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        await scanner.scan(service: .aniList, scope: scope)
        await scanner.scan(service: .aniList, scope: scope)
        let pausedQueries = await probe.queries()
        XCTAssertEqual(pausedQueries.count, 1)

        let failed = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>()).first)
        XCTAssertEqual(failed.outcome, .temporarilyFailed)
        XCTAssertEqual(failed.nextRetryAt, retryAt)

        await scanner.scan(service: .aniList, scope: scope, force: true)
        let retriedQueries = await probe.queries()
        XCTAssertEqual(retriedQueries.count, 1)
        let resumed = TrackerLibraryScanner(modelContainer: container, now: { retryAt.addingTimeInterval(1) })
        await configure(resumed, searchProbe: probe)
        await resumed.scan(service: .aniList, scope: scope)
        let resumedQueries = await probe.queries()
        XCTAssertEqual(resumedQueries.count, 2)
    }

    func testInterruptedMatchingWithoutRetryDateHasARealRetryPath() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let value = series(serverID: ServerID(), id: "interrupted", libraryID: "1", title: "Interrupted")
        container.mainContext.insert(CachedSeriesRecord(series: value))
        container.mainContext.insert(TrackerMatchRecord(series: value, service: .aniList,
            identity: .init(series: value), outcome: .temporarilyFailed))
        try container.mainContext.save()
        let probe = SearchProbe(response: [])
        let scanner = TrackerLibraryScanner(modelContainer: container)
        await configure(scanner, searchProbe: probe)
        await scanner.scan(service: .aniList, scope: .init(serverID: value.key.serverID.description, mangaLibraryIDs: ["1"]))
        let queries = await probe.queries()
        XCTAssertEqual(queries, ["Interrupted"])
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TrackerMatchRecord>()).first?.outcome, .noMatch)
    }

    func testCancellationPersistsCompletedCheckpointAndRelaunchResumesRemainingWork() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let first = series(serverID: serverID, id: "a", libraryID: "1", title: "Alpha")
        let second = series(serverID: serverID, id: "b", libraryID: "1", title: "Beta")
        container.mainContext.insert(CachedSeriesRecord(series: first))
        container.mainContext.insert(CachedSeriesRecord(series: second))
        try container.mainContext.save()

        let gate = SearchGate()
        let firstScanner = TrackerLibraryScanner(modelContainer: container)
        await firstScanner.configure(
            search: { _, title in
                if title == "Alpha" { return [] }
                await gate.wait()
                return []
            },
            automaticLink: { _, _, _ in .linked },
            status: { _, _ in }
        )
        let scope = TrackerLibraryScanScope(serverID: serverID.description, mangaLibraryIDs: ["1"])
        let task = Task.detached { await firstScanner.scan(service: .aniList, scope: scope) }
        await gate.waitUntilStarted()
        await firstScanner.cancel(service: .aniList)
        await gate.open()
        await task.value

        let persisted = try container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())
        XCTAssertEqual(persisted.map(\.seriesID), ["a"])

        let resumedProbe = SearchProbe(response: [])
        let relaunched = TrackerLibraryScanner(modelContainer: container)
        await configure(relaunched, searchProbe: resumedProbe)
        await relaunched.scan(service: .aniList, scope: scope)
        let resumedQueries = await resumedProbe.queries()
        XCTAssertEqual(resumedQueries, ["Beta"])
    }

    func testDismissalDoesNotIgnoreButExplicitIgnoreDoes() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let value = series(serverID: ServerID(), id: "one", libraryID: "1", title: "Ambiguous")
        let record = TrackerMatchRecord(
            series: value,
            service: .aniList,
            identity: TrackerSeriesIdentity(series: value),
            outcome: .ambiguous
        )
        container.mainContext.insert(record)
        try container.mainContext.save()

        // Navigating away makes no persistence call and must keep the review item.
        XCTAssertEqual(record.outcome, .ambiguous)
        let engine = TrackerSyncEngine(
            modelContainer: container,
            credentials: InMemoryTrackerCredentialStore(),
            performsStartupTasks: false
        )
        try engine.ignoreMatch(recordID: record.id)

        XCTAssertEqual(record.outcome, .ignored)
        XCTAssertEqual(record.userDecisionRaw, TrackerMatchUserDecision.noSuitableMatch.rawValue)
    }

    func testLegacySeriesPayloadAndStoreRemainReadable() throws {
        let serverID = ServerID()
        let legacy = """
        {
          "key":{"serverID":{"rawValue":"\(serverID.description)"},"remoteID":"legacy"},
          "libraryID":"1","title":"Legacy","summary":"","status":"",
          "readingDirection":"RIGHT_TO_LEFT","genres":[],"tags":[],
          "booksCount":1,"booksReadCount":0,"booksInProgressCount":0,
          "libraryContentType":"manga"
        }
        """
        let decoded = try JSONDecoder().decode(Series.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.alternateTitles, [])
        XCTAssertNil(decoded.publicationYear)
        XCTAssertEqual(decoded.creators, [])
        XCTAssertFalse(decoded.isHidden)

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "matching.store")
        let legacyTypes = AppModelContainer.cloudTypes + Array(AppModelContainer.localTypes.dropLast())
        let legacySchema = Schema(legacyTypes)
        do {
            let configuration = ModelConfiguration(
                schema: legacySchema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let container = try ModelContainer(for: legacySchema, configurations: configuration)
            container.mainContext.insert(CachedSeriesRecord(series: decoded))
            try container.mainContext.save()
        }
        let currentSchema = Schema(AppModelContainer.cloudTypes + AppModelContainer.localTypes)
        let currentConfiguration = ModelConfiguration(
            schema: currentSchema,
            url: storeURL,
            cloudKitDatabase: .none
        )
        let reopened = try ModelContainer(for: currentSchema, configurations: currentConfiguration)
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<CachedSeriesRecord>()), 1)
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<TrackerMatchRecord>()), 0)
    }

    private func configure(
        _ scanner: TrackerLibraryScanner,
        searchProbe: SearchProbe,
        linkProbe: LinkProbe = LinkProbe(outcome: .linked)
    ) async {
        await scanner.configure(
            search: { service, title in try await searchProbe.search(service: service, title: title) },
            automaticLink: { series, service, media in
                await linkProbe.link(series: series, service: service, media: media)
            },
            status: { _, _ in }
        )
    }

    private func series(
        serverID: ServerID,
        id: String,
        libraryID: String,
        title: String,
        type: LibraryContentType = .manga,
        alternates: [String] = [],
        modifiedAt: Date? = nil
    ) -> Series {
        Series(
            key: SeriesKey(serverID: serverID, remoteID: id),
            libraryID: libraryID,
            title: title,
            summary: "",
            status: "ONGOING",
            readingDirection: "RIGHT_TO_LEFT",
            genres: [],
            tags: [],
            booksCount: 2,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: modifiedAt,
            libraryContentType: type,
            alternateTitles: alternates
        )
    }

    private func media(_ id: Int, _ title: String) -> TrackerMedia {
        TrackerMedia(id: id, title: title, alternateTitle: nil, total: 2, format: "MANGA")
    }
}

private actor SearchProbe {
    private let response: [TrackerMedia]
    private let delay: Duration?
    private var errors: [TrackerClientError?]
    private var seenQueries: [String] = []
    private var active = 0
    private var maximumActive = 0
    private var wasOnMainThread = false

    init(
        response: [TrackerMedia],
        delay: Duration? = nil,
        errors: [TrackerClientError?] = []
    ) {
        self.response = response
        self.delay = delay
        self.errors = errors
    }

    func search(service: TrackerService, title: String) async throws -> [TrackerMedia] {
        seenQueries.append(title)
        active += 1
        maximumActive = max(maximumActive, active)
        wasOnMainThread = wasOnMainThread || Thread.isMainThread
        defer { active -= 1 }
        if let delay { try await Task.sleep(for: delay) }
        if !errors.isEmpty, let error = errors.removeFirst() { throw error }
        return response
    }

    func queries() -> [String] { seenQueries }
    func maximumConcurrency() -> Int { maximumActive }
    func observedMainThread() -> Bool { wasOnMainThread }
}

private actor LinkProbe {
    private let outcome: TrackerLinkOutcome
    private var linkedServices: [TrackerService] = []

    init(outcome: TrackerLinkOutcome) { self.outcome = outcome }

    func link(series: Series, service: TrackerService, media: TrackerMedia) -> TrackerLinkOutcome {
        linkedServices.append(service)
        return outcome
    }

    func services() -> [TrackerService] { linkedServices }
}

private actor SearchGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var started = false
    private var isOpen = false

    func wait() async {
        started = true
        startedContinuation?.resume()
        startedContinuation = nil
        guard !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startedContinuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
