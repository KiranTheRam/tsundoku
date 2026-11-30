import Foundation
import SwiftData
import XCTest
@testable import Tsundoku

@MainActor
final class DownloadPresentationTests: XCTestCase {
    func testDecimalMegabitsAndCombinedRateUseElapsedTime() {
        let snapshot = DownloadSpeedSnapshot(receivedBytes: ["a": 2_000_000, "b": 500_000], elapsed: 2, downloadingIDs: ["a", "b"])
        XCTAssertEqual(snapshot.megabitsPerSecond(for: "a"), 8)
        XCTAssertEqual(snapshot.megabitsPerSecond(for: "b"), 2)
        XCTAssertEqual(snapshot.totalMegabitsPerSecond, 10)
    }

    func testIdlePausedRemovedAndInvalidSamplesCannotLeaveStaleSpeeds() {
        let speeds = DownloadTransferSpeeds()
        speeds.update(receivedBytes: ["active": 1_000_000, "paused": 2_000_000, "removed": 3_000_000, "negative": -1], elapsed: 1, downloadingIDs: ["active", "negative"])
        XCTAssertEqual(speeds.snapshot.totalMegabitsPerSecond, 8)
        speeds.update(receivedBytes: [:], elapsed: 1, downloadingIDs: ["active"])
        XCTAssertEqual(speeds.snapshot.totalMegabitsPerSecond, 0)
        for elapsed in [0, -1, Double.infinity, Double.nan] {
            XCTAssertEqual(DownloadSpeedSnapshot(receivedBytes: ["a": 1_000_000], elapsed: elapsed, downloadingIDs: ["a"]), .empty)
        }
        speeds.reset()
        XCTAssertEqual(speeds.snapshot, .empty)
        XCTAssertEqual(DownloadSpeedSnapshot.formatted(8), "8.0 Mbps")
    }

    func testDelegateCountsParallelPagesAndResourcesWithoutUsingOldCumulativeTotals() throws {
        let coordinator = BackgroundDownloadCoordinator()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let server = ServerID()
        let otherServer = ServerID()
        let descriptors = [
            DownloadTaskDescriptor(serverID: server, bookID: "1", page: 0),
            DownloadTaskDescriptor(serverID: server, bookID: "1", page: 1),
            DownloadTaskDescriptor(serverID: server, bookID: "1", resourceURL: "https://fixture.invalid/image.png"),
            DownloadTaskDescriptor(serverID: otherServer, bookID: "1", page: 0)
        ]
        for descriptor in descriptors {
            let task = session.downloadTask(with: URL(string: "https://fixture.invalid")!)
            task.taskDescription = try JSONEncoder().encode(descriptor).base64EncodedString()
            coordinator.urlSession(session, downloadTask: task, didWriteData: 125_000,
                                   totalBytesWritten: 50_000_000, totalBytesExpectedToWrite: -1)
        }
        let bytes = coordinator.takeReceivedBytes()
        XCTAssertEqual(bytes[BookKey(serverID: server, remoteID: "1").id], 375_000)
        XCTAssertEqual(bytes[BookKey(serverID: otherServer, remoteID: "1").id], 125_000)
        XCTAssertTrue(coordinator.takeReceivedBytes().isEmpty)
    }

    func testOnlyCompletedBooksAreGroupedAndVolumesUseReadingOrder() {
        let server = ServerID()
        let books = [record(server: server, series: "s", title: "We Never Learn", volume: 10),
                     record(server: server, series: "s", title: "We Never Learn", volume: 2),
                     record(server: server, series: "s", title: "We Never Learn", volume: 3, state: .queued),
                     record(server: server, series: "s", title: "We Never Learn", volume: 4, state: .downloading)]
        let groups = DownloadedSeriesGroup.make(books)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].records.map(\.bookTitle), ["Volume 2", "Volume 10"])
        XCTAssertEqual(groups[0].sizeBytes, 2_048)
        XCTAssertEqual(groups[0].title, "We Never Learn")
    }

    func testSameNamedSeriesStaySeparateAcrossServersAndProviderIdentities() {
        let server = ServerID()
        let records = [record(server: server, series: "s1", title: "Shared title", volume: 1),
                       record(server: server, series: "s2", title: "Shared title", volume: 2),
                       record(server: ServerID(), series: "s1", title: "Shared title", volume: 3)]
        let groups = DownloadedSeriesGroup.make(records)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(Set(groups.map(\.id)).count, 3)
        XCTAssertTrue(groups.allSatisfy { $0.records.count == 1 })
        XCTAssertEqual(groups.map(\.id), DownloadedSeriesGroup.make(records.reversed()).map(\.id))
    }

    func testCompletionMovesOnlyThatBookIntoAnExistingSeriesGroup() {
        let server = ServerID()
        let first = record(server: server, series: "s", title: "Series", volume: 1)
        let next = record(server: server, series: "s", title: "Series", volume: 2, state: .downloading)
        let initialID = DownloadedSeriesGroup.make([first, next])[0].id
        next.state = .complete
        let groups = DownloadedSeriesGroup.make([next, first])
        XCTAssertEqual(groups[0].id, initialID)
        XCTAssertEqual(groups[0].records.map(\.bookTitle), ["Volume 1", "Volume 2"])
    }

    func testLegacyMetadataStillGroupsByServerAndTitleInNaturalOrder() {
        let server = ServerID()
        let tenth = record(server: server, series: "s", title: "Legacy", volume: 10)
        let second = record(server: server, series: "s", title: "Legacy", volume: 2)
        tenth.bookPayload = Data()
        second.bookPayload = Data()
        let groups = DownloadedSeriesGroup.make([tenth, second])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].records.map(\.bookTitle), ["Volume 2", "Volume 10"])
    }

    func testVisibleSamplingDiscardsBacklogAndClearsOnCancellation() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = SpeedTestCoordinator()
        let manager = DownloadManager(modelContainer: container, coordinator: coordinator)
        let active = record(server: ServerID(), series: "s", title: "Active", volume: 1, state: .downloading)
        container.mainContext.insert(active)
        try container.mainContext.save()
        coordinator.add(bytes: 100_000_000, id: active.id) // Received while the screen was hidden.
        let monitoring = Task { await manager.monitorTransferSpeeds() }
        await Task.yield()
        XCTAssertEqual(manager.transferSpeeds.snapshot.totalMegabitsPerSecond, 0)
        coordinator.add(bytes: 1_000_000, id: active.id)
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(manager.transferSpeeds.snapshot.megabitsPerSecond(for: active.id), 8, accuracy: 1.5)
        monitoring.cancel()
        await monitoring.value
        XCTAssertEqual(manager.transferSpeeds.snapshot, .empty)
    }

    func testBulkSelectionDeletesWholeSeriesAndChosenUnfinishedBooks() {
        let server = ServerID()
        let done1 = record(server: server, series: "a", title: "Alpha", volume: 1)
        let done2 = record(server: server, series: "a", title: "Alpha", volume: 2)
        let other = record(server: server, series: "b", title: "Beta", volume: 3)
        let active = record(server: server, series: "c", title: "Gamma", volume: 4, state: .downloading)
        let paused = record(server: server, series: "c", title: "Gamma", volume: 5, state: .paused)
        let groups = DownloadedSeriesGroup.make([done1, done2, other, active, paused])
        let queue = DownloadQueuePolicy.ordered([active, paused])
        let alpha = try! XCTUnwrap(groups.first { $0.title == "Alpha" })

        let selected = DownloadSelectionPolicy.records(
            for: [.series(alpha.id), .book(paused.id)], queue: queue, groups: groups
        )
        XCTAssertEqual(Set(selected.map(\.id)), [done1.id, done2.id, paused.id])
        XCTAssertEqual(DownloadSelectionPolicy.allIDs(queue: queue, groups: groups).count, 4)

        // A finished download leaves the queue, so its stale selection drops.
        let pruned = DownloadSelectionPolicy.pruned(
            [.book(active.id), .series(alpha.id), .series("gone")], queue: [paused], groups: groups
        )
        XCTAssertEqual(pruned, [.series(alpha.id)])
    }

    func testSelectionCopyAndDownloadedSeriesCover() {
        XCTAssertEqual(DownloadSelectionPolicy.title(selectedCount: 0), "Select Downloads")
        XCTAssertEqual(DownloadSelectionPolicy.title(selectedCount: 3), "3 Selected")
        XCTAssertEqual(DownloadSelectionPolicy.bookTitle(selectedCount: 0), "Select Books")
        XCTAssertEqual(DownloadSelectionPolicy.deleteTitle(bookCount: 1), "Delete 1 downloaded book?")
        XCTAssertEqual(DownloadSelectionPolicy.deleteTitle(bookCount: 12), "Delete 12 downloaded books?")

        let server = ServerID()
        let group = try! XCTUnwrap(DownloadedSeriesGroup.make([record(server: server, series: "s", title: "Series", volume: 1)]).first)
        XCTAssertEqual(group.posterSeries?.key, SeriesKey(serverID: server, remoteID: "s"))
        XCTAssertEqual(group.posterSeries?.id, SeriesKey(serverID: server, remoteID: "s").id)
        XCTAssertTrue(DownloadedSeriesGroup.summary(bookCount: 1, sizeBytes: 1_024).hasPrefix("1 book · "))
    }

    func testHomeMarksTheResumedBookAsDownloadedAndFallsBackToTheSeries() throws {
        let server = ServerID()
        let index = HomeDownloadIndex(records: [
            record(server: server, series: "s", title: "Series", volume: 1),
            record(server: server, series: "s", title: "Series", volume: 2, state: .downloading)
        ])
        let series = try XCTUnwrap(index.standInSeries(serverID: server).first)
        XCTAssertTrue(index.isDownloaded(series, resumeBookID: "1"))
        XCTAssertFalse(index.isDownloaded(series, resumeBookID: "2"), "Still downloading")
        XCTAssertFalse(index.isDownloaded(series, resumeBookID: "3"), "Resuming a book that is not on the device")
        XCTAssertTrue(index.isDownloaded(series, resumeBookID: nil), "Unknown resume book: any download counts")

        let other = try XCTUnwrap(HomeDownloadIndex(records: [record(server: server, series: "t", title: "Other", volume: 9)])
            .standInSeries(serverID: server).first)
        XCTAssertFalse(index.isDownloaded(other, resumeBookID: nil))
        let elsewhere = try XCTUnwrap(HomeDownloadIndex(records: [record(server: ServerID(), series: "s", title: "Series", volume: 1)])
            .groups.first?.posterSeries)
        XCTAssertFalse(index.isDownloaded(elsewhere, resumeBookID: "1"), "Same IDs on another server")
    }

    func testHomeDownloadsListNewestFirstAndStandInsStayOnTheirServer() {
        let server = ServerID()
        let older = record(server: server, series: "a", title: "Alpha", volume: 1)
        older.updatedAt = Date(timeIntervalSince1970: 1_000)
        let newer = record(server: server, series: "b", title: "Beta", volume: 2)
        newer.updatedAt = Date(timeIntervalSince1970: 2_000)
        let index = HomeDownloadIndex(records: [older, newer])
        XCTAssertEqual(index.groups.map(\.title), ["Beta", "Alpha"])
        XCTAssertEqual(Set(index.standInSeries(serverID: server).map(\.key.remoteID)), ["a", "b"])
        XCTAssertTrue(index.standInSeries(serverID: ServerID()).isEmpty)
        // Book counts are unknown offline, so a stand-in shows no unread badge.
        XCTAssertFalse(index.standInSeries(serverID: server).contains(where: \.showsUnreadBadge))
    }

    func testDownloadedSeriesSortLikeTheLibraryAndIndexByLetter() {
        let server = ServerID()
        let groups = DownloadedSeriesGroup.make([
            record(server: server, series: "c", title: "Chainsaw Man", volume: 1),
            record(server: server, series: "b", title: "The Beginning After the End", volume: 2),
            record(server: server, series: "a", title: "Akira", volume: 3),
            record(server: server, series: "n", title: "86", volume: 4),
        ])
        // A leading article is ignored, as in the Library.
        XCTAssertEqual(groups.map(\.title), ["86", "Akira", "The Beginning After the End", "Chainsaw Man"])
        let targets = DownloadedSeriesGroup.alphabetTargets(groups)
        XCTAssertEqual(Set(targets.keys), ["#", "A", "B", "C"])
        XCTAssertEqual(targets["B"], groups[2].id)
        // An empty letter jumps to the next series, or the last one at the end.
        XCTAssertEqual(LibraryAlphabet.target(for: "D", in: targets), targets["C"])
    }

    func testDownloadedGroupsReuseDecodedBooksUntilThePayloadChanges() {
        let server = ServerID()
        let item = record(server: server, series: "a", title: "Alpha", volume: 1)
        XCTAssertEqual(DownloadedSeriesGroup.make([item]).first?.seriesKey?.remoteID, "a")
        XCTAssertEqual(DownloadedSeriesGroup.make([item]).first?.seriesKey?.remoteID, "a")
        // The same book moved to another series on the server.
        item.bookPayload = record(server: server, series: "b", title: "Alpha", volume: 1).bookPayload
        XCTAssertEqual(DownloadedSeriesGroup.make([item]).first?.seriesKey?.remoteID, "b")
    }

    func testLibrarySelectionShowsThatLibrarysDownloadsOnTheActiveServer() {
        let server = ServerID()
        let manga = record(server: server, series: "a", title: "Akira", volume: 1, library: "manga")
        let comics = record(server: server, series: "b", title: "Batman", volume: 2, library: "comics")
        // Stored before books carried a library (older Komga downloads).
        let legacy = record(server: server, series: "c", title: "Claymore", volume: 3)
        let elsewhere = record(server: ServerID(), series: "d", title: "Dune", volume: 4, library: "manga")
        let all = [manga, comics, legacy, elsewhere]
        let serverID = server.description

        let missing = DownloadLibraryFilter.seriesWithoutLibrary(all, serverID: serverID)
        XCTAssertEqual(missing, [SeriesKey(serverID: server, remoteID: "c").id])
        let cache = [SeriesKey(serverID: server, remoteID: "c").id: "manga"]

        let shown = DownloadLibraryFilter.records(all, serverID: serverID, libraryID: "manga", seriesLibraries: cache)
        XCTAssertEqual(shown.map(\.bookID), ["1", "3"], "Same library on another server stays out")
        XCTAssertEqual(DownloadLibraryFilter.records(all, serverID: serverID, libraryID: "comics", seriesLibraries: cache).map(\.bookID), ["2"])
        // Without a cached series library, a legacy download only appears under All Libraries.
        XCTAssertEqual(DownloadLibraryFilter.records(all, serverID: serverID, libraryID: "manga", seriesLibraries: [:]).map(\.bookID), ["1"])
    }

    private func record(server: ServerID, series: String, title: String, volume: Int, state: DownloadState = .complete, library: String? = nil) -> DownloadRecord {
        let book = Book(key: BookKey(serverID: server, remoteID: String(volume)), seriesKey: SeriesKey(serverID: server, remoteID: series), title: "Volume \(volume)", number: String(volume), numberSort: Double(volume), sizeBytes: 1_024, fileHash: "fixture", mediaType: "image/jpeg", pageCount: 100, readPage: nil, completed: false, readProgressModifiedAt: nil, lastModified: nil,
            remoteContext: RemoteBookContext(seriesID: series, libraryID: library, chapterID: String(volume)))
        let record = DownloadRecord(book: book, seriesTitle: title)
        record.state = state
        record.sizeBytes = 1_024
        return record
    }
}

private final class SpeedTestCoordinator: DownloadCoordinating, @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [String: Int64] = [:]
    func add(bytes: Int64, id: String) { lock.withLock { self.bytes[id, default: 0] += bytes } }
    func takeReceivedBytes() -> [String: Int64] {
        lock.withLock { defer { bytes.removeAll() }; return bytes }
    }
    func setHandler(_ handler: @escaping @Sendable (BackgroundDownloadEvent) async -> Void) {}
    func reconnect() {}
    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor, startImmediately: Bool) {}
    func tasks() async -> [URLSessionTask] { [] }
    func suspend(book: BookKey) async {}
    func resume(book: BookKey) async {}
    func cancel(book: BookKey) async {}
    func cancelAll() async {}
}
