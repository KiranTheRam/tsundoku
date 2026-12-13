import Foundation
import SwiftData
import XCTest
@testable import Tsundoku

@MainActor
final class DownloadQueueTests: XCTestCase {
    nonisolated(unsafe) private var previousLimit: Any?

    override func setUp() {
        super.setUp()
        previousLimit = UserDefaults.standard.object(forKey: DownloadQueuePolicy.preferenceKey)
    }

    override func tearDown() {
        UserDefaults.standard.set(previousLimit, forKey: DownloadQueuePolicy.preferenceKey)
        super.tearDown()
    }

    func testProgressDoesNotReorderAndActiveBooksStayAboveQueuedAndFinished() throws {
        let fixture = try Fixture()
        let records = fixture.books.map { DownloadRecord(book: $0, seriesTitle: "Queue") }
        for (index, record) in records.enumerated() {
            record.enqueuedAt = Date(timeIntervalSince1970: Double(index))
            record.state = index == 2 ? .complete : .downloading
        }
        let queued = DownloadRecord(book: fixture.book("4"), seriesTitle: "Queue")
        queued.state = .queued
        XCTAssertEqual(DownloadQueuePolicy.ordered([queued] + records).map(\.id), records.prefix(2).map(\.id) + [queued.id, records[2].id])
        records[1].completedPages = 1
        records[1].updatedAt = .distantFuture
        records[0].updatedAt = .distantPast
        XCTAssertEqual(DownloadQueuePolicy.ordered(records).map(\.id), records.map(\.id))
    }

    func testQueueIsImmediateAndSecondBookStartsBeforeSlowFirstPreparation() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(2)
        try fixture.enqueueAll()
        XCTAssertEqual(try fixture.records().map(\.state), [.queued, .queued, .queued])
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        XCTAssertFalse(fixture.coordinator.descriptors.contains { $0.bookID == "1" })
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "1" } }
        XCTAssertFalse(fixture.coordinator.descriptors.contains { $0.bookID == "3" })
        XCTAssertEqual(try fixture.records().filter { $0.state == .downloading }.count, 2)
        try await fixture.finishBook("2")
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "3" } }
        XCTAssertEqual(try fixture.records().filter { $0.state == .complete }.count, 1)
        await fixture.stop()
    }

    func testPauseFreesSlotAndResumeWaitsForCurrentBook() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.enqueueAll()
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "1" } }
        let first = try XCTUnwrap(fixture.records().first { $0.bookID == "1" })
        fixture.manager.pause(first)
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        fixture.manager.resume(first)
        try await eventually { first.state == .queued }
        XCTAssertEqual(try fixture.records().filter { $0.state == .downloading }.map(\.bookID), ["2"])
        try await fixture.finishBook("2")
        try await eventually { first.state == .downloading }
        await fixture.stop()
    }

    func testChangingLimitStartsAndQueuesBooksWithoutDeletingProgress() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.enqueueAll()
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "1" } }
        fixture.manager.setParallelDownloadLimit(3)
        try await eventually { Set(fixture.coordinator.descriptors.map(\.bookID)).count == 3 }
        fixture.manager.setParallelDownloadLimit(1)
        // The scheduler saves queue state before awaiting coordinator.tasks()
        // and suspending excess transfers. Wait for both effects.
        try await eventually {
            try fixture.records().filter { $0.state == .queued }.count == 2
                && Set(fixture.coordinator.running.map(\.bookID)) == ["1"]
        }
        fixture.manager.setParallelDownloadLimit(6)
        try await eventually { Set(fixture.coordinator.running.map(\.bookID)).count == 3 }
        await fixture.stop()
    }

    func testFailureAndRemovalFreeSlotsAndRetryReturnsToQueue() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.enqueueAll()
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "1" } }
        try await fixture.coordinator.finish(bookID: "1", error: "Temporary failure")
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        let first = try XCTUnwrap(fixture.records().first { $0.bookID == "1" })
        XCTAssertEqual(first.state, .failed)
        fixture.manager.resume(first)
        XCTAssertEqual(first.state, .queued)
        let second = try XCTUnwrap(fixture.records().first { $0.bookID == "2" })
        try fixture.manager.remove(second)
        try await eventually { first.state == .downloading }
        await fixture.stop()
    }

    func testQueuedCallbackPreservesQueueStateAndStableDate() async throws {
        let fixture = try Fixture()
        let record = DownloadRecord(book: fixture.books[0], seriesTitle: "Queue")
        fixture.container.mainContext.insert(record)
        let date = record.enqueuedAt
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1]).write(to: url)
        fixture.manager.handle(.finished(DownloadTaskDescriptor(serverID: fixture.server, bookID: "1", page: 0, contentRevision: fixture.books[0].contentRevision), url))
        XCTAssertEqual(record.state, .queued)
        XCTAssertEqual(record.enqueuedAt, date)
        XCTAssertEqual(record.completedPages, 1)
        await fixture.stop()
    }

    func testBackgroundPagesShareOneProgressWriteAndTheLastPageCompletesAtOnce() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.manager.enqueue(book: fixture.books[0], seriesTitle: "Queue", client: fixture.client)
        try await eventually { fixture.coordinator.descriptors.filter { $0.bookID == "1" }.count == 4 }
        let record = try XCTUnwrap(fixture.records().first { $0.bookID == "1" })
        let saves = SaveCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: fixture.container.mainContext, queue: nil
        ) { _ in MainActor.assumeIsolated { saves.count += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Two pages finishing together wait for one write.
        let first = Task { try await fixture.coordinator.finish(bookID: "1") }
        let second = Task { try await fixture.coordinator.finish(bookID: "1") }
        try await eventually {
            (0...1).allSatisfy { FileManager.default.fileExists(atPath: DownloadPaths.page(PageKey(book: fixture.books[0].key, index: $0)).path) }
        }
        XCTAssertEqual(record.completedPages, 0)
        try await first.value
        try await second.value
        XCTAssertEqual(record.completedPages, 2)
        XCTAssertEqual(record.state, .downloading)
        XCTAssertEqual(saves.count, 1)

        // The third of four pages reaches the reconcile boundary and writes
        // without waiting; the last completes the book.
        try await fixture.coordinator.finish(bookID: "1")
        XCTAssertEqual(record.completedPages, 3)
        try await fixture.finishBook("1")
        XCTAssertEqual(record.state, .complete)
        XCTAssertEqual(record.completedPages, 4)
        XCTAssertEqual(fixture.manager.activeCount, 0)
        await fixture.stop()
    }

    func testRelaunchRestoresQueueAndMigratesOldStableOrder() async throws {
        let fixture = try Fixture()
        let record = DownloadRecord(book: fixture.books[0], seriesTitle: "Queue")
        record.enqueuedAt = nil
        record.updatedAt = Date(timeIntervalSince1970: 100)
        fixture.container.mainContext.insert(record)
        try fixture.container.mainContext.save()
        let restored = DownloadManager(modelContainer: fixture.container, coordinator: fixture.coordinator)
        restored.setParallelDownloadLimit(1)
        XCTAssertEqual(record.enqueuedAt, Date(timeIntervalSince1970: 100))
        restored.register(fixture.client)
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "1" } }
        XCTAssertEqual(record.state, .downloading)
        XCTAssertEqual(record.enqueuedAt, Date(timeIntervalSince1970: 100))
        await restored.prepareForDeviceReset()
        await fixture.stop()
    }

    func testEPUBResourcesShareBookSlotsAndCompletionAdmitsNextBook() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        let epub = fixture.book("2", epub: true)
        let old = DownloadRecord(book: epub, seriesTitle: "Queue")
        old.fileHash = "previous revision"
        old.state = .complete
        fixture.container.mainContext.insert(old)
        try fixture.container.mainContext.save()
        try fixture.manager.enqueue(book: epub, seriesTitle: "Queue", client: fixture.client)
        try fixture.manager.enqueue(book: fixture.books[2], seriesTitle: "Queue", client: fixture.client)
        try await eventually { fixture.coordinator.descriptors.contains { $0.kind == .epubSpine } }
        XCTAssertFalse(fixture.coordinator.descriptors.contains { $0.bookID == "3" })
        try await fixture.finishBook("2")
        let record = try XCTUnwrap(fixture.records().first { $0.bookID == "2" })
        XCTAssertEqual(record.state, .complete)
        XCTAssertTrue(try XCTUnwrap(EPUBOfflinePackage.loadManifest(for: epub.key)).isComplete)
        XCTAssertEqual(record.completedPages, 3) // Two sections and one discovered image.
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "3" } }
        await fixture.stop()
    }

    func testPauseDuringPreparationDoesNotStartTransfers() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.enqueueAll()
        let first = try XCTUnwrap(fixture.records().first { $0.bookID == "1" })
        try await eventually { first.state == .downloading }
        fixture.manager.pause(first)
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(first.state, .paused)
        XCTAssertFalse(fixture.coordinator.descriptors.contains { $0.bookID == "1" })
        await fixture.stop()
    }

    func testRelaunchObtainsSavedServerClientWithoutAnActiveConnection() async throws {
        let fixture = try Fixture()
        let record = DownloadRecord(book: fixture.books[1], seriesTitle: "Queue")
        fixture.container.mainContext.insert(record)
        try fixture.container.mainContext.save()
        fixture.manager.setClientLoader { serverID in serverID == fixture.server.description ? fixture.client : nil }
        fixture.manager.reconnect()
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        XCTAssertEqual(record.state, .downloading)
        await fixture.stop()
    }

    func testRemoveDuringPreparationDoesNotResurrectDownload() async throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(1)
        try fixture.enqueueAll()
        let first = try XCTUnwrap(fixture.records().first { $0.bookID == "1" })
        try await eventually { first.state == .downloading }
        try fixture.manager.remove(first)
        try await eventually { fixture.coordinator.descriptors.contains { $0.bookID == "2" } }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(try fixture.records().contains { $0.bookID == "1" })
        XCTAssertFalse(fixture.coordinator.descriptors.contains { $0.bookID == "1" })
        await fixture.stop()
    }

    func testLimitsAreBoundedAndPersisted() throws {
        let fixture = try Fixture()
        fixture.manager.setParallelDownloadLimit(99)
        XCTAssertEqual(fixture.manager.parallelDownloadLimit, 6)
        let restored = DownloadManager(modelContainer: fixture.container, coordinator: QueueCoordinator())
        XCTAssertEqual(restored.parallelDownloadLimit, 6)
        restored.setParallelDownloadLimit(0)
        XCTAssertEqual(restored.parallelDownloadLimit, 1)
    }

    private func eventually(_ check: () throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if try check() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Download queue did not reach the expected state", file: file, line: line)
        throw CancellationError()
    }

    @MainActor private final class Fixture {
        let server = ServerID()
        let container: ModelContainer
        let coordinator = QueueCoordinator()
        let manager: DownloadManager
        let client: ServerClient
        var books: [Book] { [book("1"), book("2"), book("3")] }

        init() throws {
            container = try AppModelContainer.make(inMemory: true)
            manager = DownloadManager(modelContainer: container, coordinator: coordinator)
            let profile = ServerProfile(id: server, name: "Queue test", baseURL: URL(string: "https://queue.test")!, userID: "1", username: "test", isActive: true, kind: .kavita)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [QueueMetadataProtocol.self]
            client = ServerClient(kavita: KavitaClient(profile: profile, authKey: "fixture", deviceID: "fixture", session: URLSession(configuration: config)), profile: profile)
        }

        func book(_ id: String, epub: Bool = false) -> Book {
            Book(key: BookKey(serverID: server, remoteID: id), seriesKey: SeriesKey(serverID: server, remoteID: "series"), title: "Book " + id, number: id, numberSort: Double(id)!, sizeBytes: 0, fileHash: "revision", mediaType: epub ? "application/epub+zip" : "application/zip", pageCount: 4, readPage: nil, completed: false, readProgressModifiedAt: nil, lastModified: nil,
                 contentKind: epub ? .epub : .images, remoteContext: RemoteBookContext(seriesID: "3", volumeID: "4", libraryID: "2", chapterID: id))
        }

        func enqueueAll() throws {
            for book in books { try manager.enqueue(book: book, seriesTitle: "Queue", client: client) }
        }

        func records() throws -> [DownloadRecord] {
            try container.mainContext.fetch(FetchDescriptor<DownloadRecord>(sortBy: [SortDescriptor(\.bookID)]))
        }

        func finishBook(_ id: String) async throws {
            for _ in 0..<30 {
                if try records().first(where: { $0.bookID == id })?.state == .complete { return }
                if coordinator.descriptors.contains(where: { $0.bookID == id }) { try await coordinator.finish(bookID: id) }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTFail("Book did not complete")
        }

        func stop() async {
            await manager.prepareForDeviceReset()
            for book in books { try? FileManager.default.removeItem(at: DownloadPaths.book(book.key)) }
        }
    }
}

@MainActor private final class SaveCounter {
    var count = 0
}

private final class QueueMetadataProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let slow = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "chapterId" }?.value == "1"
        DispatchQueue.global().asyncAfter(deadline: .now() + (slow ? 0.3 : 0.01)) { [self] in
            let body: String
            if request.url!.path.hasSuffix("book-info") {
                body = #"{"volumeId":4,"seriesId":3,"seriesFormat":0,"libraryId":2,"pages":2}"#
            } else if request.url!.path.hasSuffix("chapters") { body = "[]" }
            else { body = #"{"volumeId":4,"seriesFormat":0,"seriesId":3,"libraryId":2,"libraryType":0,"pages":4}"# }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

private final class QueueTask: URLSessionTask, @unchecked Sendable {
    private var currentState: URLSessionTask.State = .suspended
    override var state: URLSessionTask.State { currentState }
    override func resume() { currentState = .running }
    override func suspend() { currentState = .suspended }
    override func cancel() { currentState = .canceling }
}

private final class QueueCoordinator: DownloadCoordinating, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [QueueTask] = []
    private var handler: (@Sendable (BackgroundDownloadEvent) async -> Void)?
    var descriptors: [DownloadTaskDescriptor] { lock.withLock { values.compactMap { DownloadTaskDescriptor.decode($0.taskDescription) } } }
    var running: [DownloadTaskDescriptor] { lock.withLock { values.filter { $0.state == .running }.compactMap { DownloadTaskDescriptor.decode($0.taskDescription) } } }
    func setHandler(_ handler: @escaping @Sendable (BackgroundDownloadEvent) async -> Void) { lock.withLock { self.handler = handler } }
    func reconnect() {}
    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor, startImmediately: Bool) {
        lock.withLock {
            let task = QueueTask()
            task.taskDescription = try! JSONEncoder().encode(descriptor).base64EncodedString()
            if startImmediately { task.resume() }
            values.append(task)
        }
    }
    func tasks() async -> [URLSessionTask] { lock.withLock { values } }
    func suspend(book: BookKey) async { lock.withLock { for task in values where DownloadTaskDescriptor.decode(task.taskDescription)?.belongs(to: book) == true { task.suspend() } } }
    func resume(book: BookKey) async { lock.withLock { for task in values where DownloadTaskDescriptor.decode(task.taskDescription)?.belongs(to: book) == true { task.resume() } } }
    func cancel(book: BookKey) async { lock.withLock { values.removeAll { DownloadTaskDescriptor.decode($0.taskDescription)?.belongs(to: book) == true } } }
    func cancelAll() async { lock.withLock { values.removeAll() } }
    func finish(bookID: String, error: String? = nil) async throws {
        let (descriptor, callback) = lock.withLock { () -> (DownloadTaskDescriptor?, (@Sendable (BackgroundDownloadEvent) async -> Void)?) in
            guard let index = values.firstIndex(where: { DownloadTaskDescriptor.decode($0.taskDescription)?.bookID == bookID }) else { return (nil, handler) }
            return (DownloadTaskDescriptor.decode(values.remove(at: index).taskDescription), handler)
        }
        let task = try XCTUnwrap(descriptor)
        if let error { await callback?(.failed(task, error)); return }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let content = task.kind == .epubSpine
            ? Data(#"<p>Fixture</p><img src="https://queue.test/api/Book/2/book-resources?file=image.png">"#.utf8)
            : Data([1, 2, 3])
        try content.write(to: url)
        await callback?(.finished(task, url))
    }
}
