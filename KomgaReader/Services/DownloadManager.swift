import Foundation
import Observation
import SwiftData

struct DownloadTaskDescriptor: Codable, Sendable {
    let serverID: ServerID
    let bookID: String
    let page: Int
}

enum BackgroundDownloadEvent: Sendable {
    case finished(DownloadTaskDescriptor, URL)
    case failed(DownloadTaskDescriptor, String)
}

final class BackgroundDownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.ram.KomgaReader.background-pages"
    static let shared = BackgroundDownloadCoordinator()

    private let lock = NSLock()
    private var backgroundContinuation: CheckedContinuation<Void, Never>?
    private var handler: (@Sendable (BackgroundDownloadEvent) async -> Void)?
    private var pendingHandlerEvents = 0
    private var sessionFinishedDeliveringEvents = false

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.allowsCellularAccess = !UserDefaults.standard.bool(forKey: "downloadsWiFiOnly")
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func setHandler(_ handler: @escaping @Sendable (BackgroundDownloadEvent) async -> Void) {
        lock.withLock { self.handler = handler }
    }

    /// Reconnects this process to tasks already owned by the system background
    /// session. Creating the session is intentionally deferred until either the
    /// app needs it or iOS invokes the URL-session background task.
    func reconnect() { _ = session }

    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor) {
        let task = session.downloadTask(with: request)
        task.taskDescription = (try? JSONEncoder().encode(descriptor).base64EncodedString())
        task.resume()
    }

    func tasks() async -> [URLSessionTask] { await session.allTasks }

    func suspend(bookID: String) async {
        for task in await session.allTasks where descriptor(from: task)?.bookID == bookID { task.suspend() }
    }

    func resume(bookID: String) async {
        for task in await session.allTasks where descriptor(from: task)?.bookID == bookID { task.resume() }
    }

    func cancel(bookID: String) async {
        for task in await session.allTasks where descriptor(from: task)?.bookID == bookID { task.cancel() }
    }

    func handleBackgroundEvents() async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                backgroundContinuation = continuation
                sessionFinishedDeliveringEvents = false
            }
            // A background URLSession must be recreated with the same identifier
            // before iOS can deliver the events that relaunched the app.
            reconnect()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let descriptor = descriptor(from: downloadTask) else { return }
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: temporary)
            dispatch(.finished(descriptor, temporary))
        } catch {
            dispatch(.failed(descriptor, error.localizedDescription))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let descriptor = descriptor(from: task) else { return }
        dispatch(.failed(descriptor, error.localizedDescription))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            sessionFinishedDeliveringEvents = true
            guard pendingHandlerEvents == 0 else { return nil }
            defer { backgroundContinuation = nil }
            return backgroundContinuation
        }
        continuation?.resume()
    }

    private func dispatch(_ event: BackgroundDownloadEvent) {
        let callback = lock.withLock { () -> (@Sendable (BackgroundDownloadEvent) async -> Void)? in
            guard let handler else { return nil }
            pendingHandlerEvents += 1
            return handler
        }
        guard let callback else { return }
        Task {
            await callback(event)
            handlerFinished()
        }
    }

    private func handlerFinished() {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            pendingHandlerEvents = max(0, pendingHandlerEvents - 1)
            guard pendingHandlerEvents == 0, sessionFinishedDeliveringEvents else { return nil }
            defer { backgroundContinuation = nil }
            return backgroundContinuation
        }
        continuation?.resume()
    }

    private func descriptor(from task: URLSessionTask) -> DownloadTaskDescriptor? {
        guard let description = task.taskDescription, let data = Data(base64Encoded: description) else { return nil }
        return try? JSONDecoder().decode(DownloadTaskDescriptor.self, from: data)
    }
}

@MainActor @Observable
final class DownloadManager {
    private let container: ModelContainer
    private let coordinator: BackgroundDownloadCoordinator
    private(set) var activeCount = 0

    init(modelContainer: ModelContainer, coordinator: BackgroundDownloadCoordinator = .shared) {
        container = modelContainer
        self.coordinator = coordinator
        coordinator.setHandler { [weak self] event in
            await self?.handle(event)
        }
        refreshCount()
    }

    func reconnect() {
        coordinator.reconnect()
        refreshCount()
    }

    func start(book: Book, pages: [BookPage], seriesTitle: String, client: KomgaClient) async throws {
        let context = container.mainContext
        let id = book.id
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        let record: DownloadRecord
        if let existing = try context.fetch(descriptor).first {
            record = existing
            record.fileHash = book.fileHash
            record.pageCount = pages.count
            record.state = .downloading
            record.lastError = nil
        } else {
            record = DownloadRecord(book: book, seriesTitle: seriesTitle)
            record.pageCount = pages.count
            record.state = .downloading
            context.insert(record)
        }
        let package = DownloadPaths.book(book.key)
        let manifest = try JSONEncoder().encode(pages)
        try manifest.write(to: package.appending(path: "manifest.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try context.save()

        for index in pages.indices {
            let pageKey = PageKey(book: book.key, index: index)
            guard !FileManager.default.fileExists(atPath: DownloadPaths.page(pageKey).path) else { continue }
            let request = try await client.authenticatedRequest(
                path: "api/v1/books/\(book.key.remoteID)/pages/\(index)",
                queryItems: [.init(name: "zero_based", value: "true")],
                accept: "image/*"
            )
            coordinator.enqueue(request, descriptor: DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, page: index))
        }
        refreshCount()
    }

    func remove(_ record: DownloadRecord) throws {
        let bookID = record.bookID
        let key = BookKey(serverID: ServerID(string: record.serverID) ?? ServerID(), remoteID: record.bookID)
        try? FileManager.default.removeItem(at: DownloadPaths.book(key))
        container.mainContext.delete(record)
        try container.mainContext.save()
        Task { await coordinator.cancel(bookID: bookID) }
        refreshCount()
    }

    func pause(_ record: DownloadRecord) {
        record.state = .paused
        record.updatedAt = .now
        try? container.mainContext.save()
        Task { await coordinator.suspend(bookID: record.bookID) }
        refreshCount()
    }

    func resume(_ record: DownloadRecord) {
        record.state = .downloading
        record.updatedAt = .now
        try? container.mainContext.save()
        Task { await coordinator.resume(bookID: record.bookID) }
        refreshCount()
    }

    func retryFailed(client: KomgaClient, books: [String: (Book, [BookPage], String)]) async {
        let failed = (try? container.mainContext.fetch(FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.stateRaw == "failed" }))) ?? []
        for item in failed {
            guard let value = books[item.bookID] else { continue }
            try? await start(book: value.0, pages: value.1, seriesTitle: value.2, client: client)
        }
    }

    private func handle(_ event: BackgroundDownloadEvent) {
        switch event {
        case .finished(let descriptor, let temporaryURL):
            let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
            var destination = DownloadPaths.page(PageKey(book: key, index: descriptor.page))
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.moveItem(at: temporaryURL, to: destination)
                try destination.setResourceValues({ var value = URLResourceValues(); value.isExcludedFromBackup = true; return value }())
                updateRecord(descriptor: descriptor, error: nil)
            } catch {
                updateRecord(descriptor: descriptor, error: error.localizedDescription)
            }
        case .failed(let descriptor, let message):
            updateRecord(descriptor: descriptor, error: message)
        }
    }

    private func updateRecord(descriptor: DownloadTaskDescriptor, error: String?) {
        let id = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID).id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first else { return }
        if let error {
            record.state = .failed
            record.lastError = error
        } else {
            let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
            let completed = (0..<record.pageCount).filter { FileManager.default.fileExists(atPath: DownloadPaths.page(PageKey(book: key, index: $0)).path) }.count
            record.completedPages = completed
            record.state = completed == record.pageCount ? .complete : .downloading
        }
        record.updatedAt = .now
        try? container.mainContext.save()
        refreshCount()
    }

    private func refreshCount() {
        let records = (try? container.mainContext.fetch(FetchDescriptor<DownloadRecord>())) ?? []
        activeCount = records.filter { $0.state == .queued || $0.state == .downloading }.count
    }
}

private extension NSLock {
    func withLock<T>(_ action: () -> T) -> T {
        lock(); defer { unlock() }
        return action()
    }
}
