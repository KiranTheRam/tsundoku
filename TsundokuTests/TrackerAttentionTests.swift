import Foundation
import Testing
@testable import Tsundoku

@MainActor
struct TrackerAttentionTests {
    @Test func groupsBothTrackersAndKeepsDistinctSeriesWithSameTitle() {
        let a = series("a"), b = series("b")
        let records = [match(a, .aniList, .ambiguous), match(a, .myAnimeList, .noMatch), match(b, .aniList, .noMatch)]
        let groups = groups(matches: records, series: [a, b])
        #expect(groups.count == 2)
        #expect(groups.first { $0.seriesID == "a" }?.services.count == 2)
        #expect(groups.first { $0.seriesID == "a" }?.tasks.count == 2)
    }

    @Test func ignoresOtherServersAndMissingActiveServer() {
        let other = series("a", server: ServerID())
        #expect(groups(matches: [match(other, .aniList, .noMatch)]).isEmpty)
        #expect(TrackerAttentionBuilder.groups(serverID: nil, matches: [], links: [], updates: [], series: [], books: []).isEmpty)
    }

    @Test func linkStateOverridesStaleScannerOutcomeAndResolvesAway() {
        let a = series("a")
        let record = match(a, .aniList, .matchFoundNeedsProgressReview)
        let link = link(a, state: .reviewRequired)
        var result = groups(matches: [record], links: [link], series: [a])
        #expect(result.count == 1)
        #expect(result[0].tasks.count == 1)
        guard case .progress(let id) = result[0].tasks[0].action else {
            Issue.record("Expected link-based conflict recovery")
            return
        }
        #expect(id == link.id)
        link.stateRaw = TrackerLinkState.active.rawValue
        result = groups(matches: [record], links: [link], series: [a])
        #expect(result.isEmpty)
    }

    @Test func manualLinkNeedsNoScanRecordAndUsesCachedSeriesTitle() {
        let a = series("a", title: "Local title")
        let saved = link(a, state: .needsRuleReview)
        let result = groups(links: [saved], series: [a])
        #expect(result.count == 1)
        #expect(result[0].title == "Local title")
        #expect(result[0].tasks[0].title == "Choose chapter or volume mapping")
    }

    @Test func activeAutomaticLinkExposesUnresolvedFilesAndExclusionsClearThem() throws {
        let a = series("a")
        let saved = link(a, state: .active)
        let books = [book(a, "1", "Chapter 1", 1), book(a, "extra", "Bonus chapter", 1.5)]
        var result = groups(links: [saved], books: books)
        #expect(result[0].tasks[0].title == "Resolve 1 file exception")
        saved.encodedRule = try JSONEncoder().encode(TrackerProgressRule.automatic(overrides: ["extra": .init()]))
        result = groups(links: [saved], books: books)
        #expect(result.isEmpty)
    }

    @Test func queuedUpdatesWaitWhileFailuresAndReconnectNeedAttention() {
        let a = series("a")
        let saved = link(a, state: .active)
        #expect(groups(links: [saved], updates: [update(a, canRetry: true)])[0].category == .waiting)
        #expect(groups(links: [saved], updates: [update(a, canRetry: false)])[0].category == .needsAttention)
        #expect(groups(links: [saved], updates: [update(a, canRetry: false, reconnect: true)])[0].tasks[0].title == "Reconnect to send update")
    }

    @Test func mixedTasksAppearInOnlyOneSectionAndIgnoredSeriesRemainRecoverable() {
        let a = series("a"), b = series("b")
        let result = groups(matches: [match(a, .aniList, .noMatch), match(b, .aniList, .ignored)],
                            updates: [update(a, canRetry: true)])
        #expect(result.count == 2)
        #expect(result[0].category == .needsAttention)
        #expect(result[0].tasks.count == 2)
        #expect(result[1].category == .ignored)
    }

    @Test func serviceFilterSelectsSeriesButRetainsOtherTrackerContext() {
        let a = series("a"), b = series("b")
        let result = TrackerAttentionBuilder.groups(serverID: Self.server.description, serviceFilter: .aniList,
            matches: [match(a, .aniList, .ambiguous), match(a, .myAnimeList, .noMatch), match(b, .myAnimeList, .noMatch)],
            links: [], updates: [], series: [a, b], books: [])
        #expect(result.count == 1)
        #expect(result[0].services.count == 2)
    }

    @Test func filteredQueueUsesSelectedTrackerCategoryAndRetainsOtherContext() {
        let a = series("a")
        let records = [match(a, .aniList, .ambiguous), match(a, .myAnimeList, .ignored)]
        let result = groups(matches: records, series: [a])
        #expect(result[0].category == .needsAttention)
        #expect(result[0].category(for: .aniList) == .needsAttention)
        #expect(result[0].category(for: .myAnimeList) == .ignored)
        #expect(result[0].services.count == 2)
    }

    @Test func missingCacheKeepsSavedSeriesAndTasksVisibleWithoutChangingRecords() {
        let a = series("a")
        let record = match(a, .aniList, .noMatch)
        #expect(groups(matches: [record])[0].series?.key == a.key)
        record.seriesPayload = Data()
        let result = groups(matches: [record])
        #expect(result[0].series == nil)
        #expect(result[0].title == a.title)
        #expect(record.outcome == .noMatch)
    }

    @Test func attentionCountsDeduplicateSeriesAndExcludeWaitingAndIgnored() {
        let a = series("a"), b = series("b"), c = series("c")
        let records = [match(a, .aniList, .noMatch), match(a, .myAnimeList, .ambiguous),
                       match(b, .myAnimeList, .noMatch), match(c, .aniList, .ignored)]
        let counts = TrackerAttentionCounts(groups: groups(matches: records, updates: [update(c, canRetry: true)]))
        #expect(counts.total == 2)
        #expect(counts.count(for: .aniList) == 1)
        #expect(counts.count(for: .myAnimeList) == 2)
        records[0].outcome = .ignored
        records[1].outcome = .ignored
        let updated = TrackerAttentionCounts(groups: groups(matches: records))
        #expect(updated.total == 1)
        #expect(updated.count(for: .aniList) == 0)
    }

    private static let server = ServerID(string: "10400000-0000-0000-0000-000000000001")!

    private func groups(matches: [TrackerMatchRecord] = [], links: [TrackerLinkRecord] = [],
                        updates: [TrackerPendingUpdateSummary] = [], series: [Series] = [], books: [Book] = []) -> [TrackerAttentionSeries] {
        TrackerAttentionBuilder.groups(serverID: Self.server.description, matches: matches, links: links,
                                       updates: updates, series: series, books: books)
    }

    private func series(_ id: String, title: String = "Same title", server: ServerID = Self.server) -> Series {
        Series(key: .init(serverID: server, remoteID: id), libraryID: "library", title: title,
               summary: "", status: "ongoing", readingDirection: "LEFT_TO_RIGHT", genres: [], tags: [],
               booksCount: 2, booksReadCount: 0, booksInProgressCount: 0, lastModified: nil, libraryContentType: .manga)
    }

    private func match(_ series: Series, _ service: TrackerService, _ outcome: TrackerMatchOutcome) -> TrackerMatchRecord {
        TrackerMatchRecord(series: series, service: service, identity: .init(series: series), outcome: outcome)
    }

    private func link(_ series: Series, state: TrackerLinkState) -> TrackerLinkRecord {
        TrackerLinkRecord(serverID: series.key.serverID, seriesID: series.key.remoteID, service: TrackerService.aniList.rawValue,
                          mediaID: 42, mediaTitle: "Tracker title", mediaChapterCount: 2,
                          rule: .automatic(overrides: [:]), state: state)
    }

    private func book(_ series: Series, _ id: String, _ title: String, _ number: Double) -> Book {
        Book(key: .init(serverID: series.key.serverID, remoteID: id), seriesKey: series.key,
             title: title, number: String(number), numberSort: number, sizeBytes: 0, fileHash: "fixture",
             mediaType: "image/jpeg", pageCount: 10, readPage: nil, completed: false,
             readProgressModifiedAt: nil, lastModified: nil, trackerProgressUnit: .chapter)
    }

    private func update(_ series: Series, canRetry: Bool, reconnect: Bool = false) -> TrackerPendingUpdateSummary {
        .init(id: "update", service: .aniList, title: series.title, detail: "Pending",
              serverID: series.key.serverID.description, seriesID: series.key.remoteID, canOpenSeries: true,
              canRetry: canRetry, needsReconnect: reconnect, diagnostics: "Redacted", series: series)
    }
}
