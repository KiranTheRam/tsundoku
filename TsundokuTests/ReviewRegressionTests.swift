import Foundation
import SwiftData
import Testing
import UIKit
@testable import Tsundoku

struct ReviewRegressionTests {
    @Test func paginationPreservesEveryPageAndProviderOrder() async throws {
        let values = try await CatalogPagination.loadAll { page in
            PageResult(content: Array((page * 200)..<min(451, (page + 1) * 200)),
                       page: page, totalPages: 3, totalElements: 451, isLast: page == 2)
        }
        #expect(values == Array(0..<451))
    }

    @Test func paginationRejectsRepeatedAndEmptyNonFinalPages() async {
        await #expect(throws: ServerClientError.self) {
            _ = try await CatalogPagination.loadAll { page in
                PageResult(content: [page], page: 0, totalPages: 2, totalElements: 2, isLast: false)
            }
        }
        await #expect(throws: ServerClientError.self) {
            _ = try await CatalogPagination.loadAll { page in
                PageResult<Int>(content: [], page: page, totalPages: 2, totalElements: 2, isLast: false)
            }
        }
    }

    @Test func paginationPropagatesFailuresAndCancellation() async {
        await #expect(throws: URLError.self) {
            _ = try await CatalogPagination.loadAll { page in
                if page == 1 { throw URLError(.notConnectedToInternet) }
                return PageResult(content: [1], page: page, totalPages: 2, totalElements: 2, isLast: false)
            }
        }
        let gate = ReviewGate<PageResult<Int>>()
        let task = Task { try await CatalogPagination.loadAll { _ in await gate.value() } }
        await gate.waitUntilRequested()
        task.cancel()
        await gate.resolve(PageResult(content: [1], page: 0, totalPages: 1, totalElements: 1, isLast: true))
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @MainActor @Test func trackerSwitchRejectsOldServiceResults() async {
        let state = TrackerSearchState()
        let oldGate = ReviewGate<[TrackerMedia]>()
        let newGate = ReviewGate<[TrackerMedia]>()
        let old = Task { await state.search(service: .aniList, title: "Old") { _, _ in await oldGate.value() } }
        await oldGate.waitUntilRequested()
        state.reset()
        let new = Task { await state.search(service: .myAnimeList, title: "New") { _, _ in await newGate.value() } }
        await newGate.waitUntilRequested()
        await oldGate.resolve([TrackerMedia(id: 1, title: "Wrong service", alternateTitle: nil, total: nil)])
        await old.value
        #expect(state.results.isEmpty)
        #expect(state.isSearching)
        await newGate.resolve([TrackerMedia(id: 2, title: "Correct service", alternateTitle: nil, total: nil)])
        await new.value
        #expect(state.results.map(\.id) == [2])
        #expect(!state.isSearching)
    }

    @MainActor @Test func trackerResetRejectsLateFailure() async {
        let state = TrackerSearchState()
        let gate = ReviewGate<Bool>()
        let task = Task {
            await state.search(service: .aniList, title: "Old") { _, _ in
                _ = await gate.value()
                throw URLError(.timedOut)
            }
        }
        await gate.waitUntilRequested()
        state.reset()
        await gate.resolve(true)
        await task.value
        #expect(state.errorMessage == nil)
        #expect(!state.isSearching)
    }

    @Test func downloadsRejectHTTPFailuresBeforeSavingFiles() throws {
        let url = URL(string: "https://example.com/page")!
        for status in [401, 403, 404, 429, 500, 503] {
            #expect(throws: ServerClientError.self) {
                try DownloadResponsePolicy.validate(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            }
        }
        #expect(throws: ServerClientError.self) { try DownloadResponsePolicy.validate(nil) }
        try DownloadResponsePolicy.validate(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
    }

    @Test func downloadIdentityIgnoresJSONKeyOrderAndAcceptsLegacyTasks() throws {
        let server = ServerID()
        let descriptor = DownloadTaskDescriptor(serverID: server, bookID: "book", spine: 4, contentRevision: "new")
        let encoded = try JSONEncoder().encode(descriptor)
        let object = try JSONSerialization.jsonObject(with: encoded)
        let reordered = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let decoded = try #require(DownloadTaskDescriptor.decode(reordered.base64EncodedString()))
        #expect(decoded.isSameResource(as: descriptor))
        let legacy = DownloadTaskDescriptor(serverID: server, bookID: "book", spine: 4)
        #expect(legacy.isSameResource(as: descriptor))
        #expect(!descriptor.isSameResource(as: DownloadTaskDescriptor(serverID: server, bookID: "book", spine: 4, contentRevision: "old")))
        #expect(!descriptor.isSameResource(as: DownloadTaskDescriptor(serverID: ServerID(), bookID: "book", spine: 4, contentRevision: "new")))
    }

    @MainActor @Test func lateDownloadCompletionPreservesPauseAndRejectsReplacedPackage() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let manager = DownloadManager(modelContainer: container, coordinator: BackgroundDownloadCoordinator())
        let book = reviewBook()
        let record = DownloadRecord(book: book, seriesTitle: "Review")
        record.state = .paused
        container.mainContext.insert(record)
        try container.mainContext.save()
        defer { try? FileManager.default.removeItem(at: DownloadPaths.book(book.key)) }

        let stale = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("old page".utf8).write(to: stale)
        manager.handle(.finished(DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, page: 0, contentRevision: "old"), stale))
        #expect(record.completedPages == 0)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(!FileManager.default.fileExists(atPath: DownloadPaths.page(PageKey(book: book.key, index: 0)).path))
        manager.handle(.failed(DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, page: 0, contentRevision: "old"), "Late failure"))
        #expect(record.lastError == nil)

        let current = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("current page".utf8).write(to: current)
        let descriptor = DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, page: 0, contentRevision: book.contentRevision)
        manager.handle(.finished(descriptor, current))
        #expect(record.completedPages == 1)
        #expect(record.state == .paused)
        #expect(manager.activeCount == 0)
        // A duplicate completion takes the reconciliation path, which must also preserve pause.
        let duplicate = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("duplicate".utf8).write(to: duplicate)
        manager.handle(.finished(descriptor, duplicate))
        #expect(record.completedPages == 1)
        #expect(record.state == .paused)
    }

    @Test func coverRefreshRejectsAllWaitersOnStaleArtwork() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = PosterCache(directory: root)
        let gate = ReviewGate<Data>()
        let old = Task { try await cache.data(for: "cover") { await gate.value() } }
        await gate.waitUntilRequested()
        await cache.removeAll()
        let new = try await cache.data(for: "cover") { Data("new".utf8) }
        await gate.resolve(Data("old".utf8))
        await #expect(throws: CancellationError.self) { try await old.value }
        let cached = try await cache.data(for: "cover") { throw URLError(.notConnectedToInternet) }
        #expect(cached == new)
    }

    @MainActor @Test func decodedCoversAreSharedAndSurviveOfflineReopening() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = PosterCache(directory: root)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90))
        let bytes = renderer.pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        }
        let first = try #require(await cache.image(for: "cover") { bytes })
        let second = try #require(await cache.image(for: "cover") { throw URLError(.notConnectedToInternet) })
        #expect(first === second)
        let reopened = PosterCache(directory: root)
        let offline = try #require(await reopened.image(for: "cover") { throw URLError(.notConnectedToInternet) })
        #expect(offline.size == first.size)
        await cache.removeAll()
        await #expect(throws: URLError.self) {
            _ = try await cache.image(for: "cover") { throw URLError(.notConnectedToInternet) }
        }
    }

    @Test func memoryWarningDoesNotReadmitInFlightEPUBResources() async throws {
        let cache = EPUBResourceCache()
        let key = EPUBResourceCache.Key(book: reviewBook().key, revision: "rev", url: URL(string: "https://example.com/font")!)
        let gate = ReviewGate<Data>()
        let task = Task { try await cache.data(for: key) { await gate.value() } }
        await gate.waitUntilRequested()
        await cache.removeAll()
        await gate.resolve(Data("old".utf8))
        #expect(try await task.value == Data("old".utf8))
        let replacement = try await cache.data(for: key) { Data("new".utf8) }
        #expect(replacement == Data("new".utf8))
    }
}

private func reviewBook() -> Book {
    let server = ServerID()
    return Book(key: BookKey(serverID: server, remoteID: UUID().uuidString),
                seriesKey: SeriesKey(serverID: server, remoteID: "series"),
                title: "Book", number: "1", numberSort: 1, sizeBytes: 10,
                fileHash: "new", mediaType: "application/zip", pageCount: 3,
                readPage: nil, completed: false, readProgressModifiedAt: nil, lastModified: nil)
}

private actor ReviewGate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    func value() async -> Value {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            for observer in observers { observer.resume() }
            observers.removeAll()
        }
    }

    func waitUntilRequested() async {
        if continuation != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }

    func resolve(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
