import ActivityKit
import Foundation
import Observation
import SwiftData

enum DownloadTaskKind: String, Codable, Hashable, Sendable {
    case imagePage
    case epubSpine
    case epubResource
}

struct DownloadTaskDescriptor: Codable, Hashable, Sendable {
    let serverID: ServerID
    let bookID: String
    let page: Int
    let kind: DownloadTaskKind
    let resourceURL: String?
    let contentRevision: String?

    init(serverID: ServerID, bookID: String, page: Int, contentRevision: String? = nil) {
        self.serverID = serverID
        self.contentRevision = contentRevision
        self.bookID = bookID
        self.page = page
        kind = .imagePage
        resourceURL = nil
    }

    init(serverID: ServerID, bookID: String, spine: Int, contentRevision: String? = nil) {
        self.serverID = serverID
        self.contentRevision = contentRevision
        self.bookID = bookID
        page = spine
        kind = .epubSpine
        resourceURL = nil
    }

    init(serverID: ServerID, bookID: String, resourceURL: String, contentRevision: String? = nil) {
        self.serverID = serverID
        self.contentRevision = contentRevision
        self.bookID = bookID
        page = -1
        kind = .epubResource
        self.resourceURL = resourceURL
    }

    private enum CodingKeys: String, CodingKey { case serverID, bookID, page, kind, resourceURL, contentRevision }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        serverID = try values.decode(ServerID.self, forKey: .serverID)
        bookID = try values.decode(String.self, forKey: .bookID)
        page = try values.decodeIfPresent(Int.self, forKey: .page) ?? -1
        kind = try values.decodeIfPresent(DownloadTaskKind.self, forKey: .kind) ?? .imagePage
        resourceURL = try values.decodeIfPresent(String.self, forKey: .resourceURL)
        contentRevision = try values.decodeIfPresent(String.self, forKey: .contentRevision)
    }

    func isSameResource(as other: Self) -> Bool {
        serverID == other.serverID && bookID == other.bookID && page == other.page
            && kind == other.kind && resourceURL == other.resourceURL
            && (contentRevision == nil || other.contentRevision == nil || contentRevision == other.contentRevision)
    }

    static func decode(_ description: String?) -> Self? {
        guard let description, let data = Data(base64Encoded: description) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func belongs(to book: BookKey) -> Bool {
        serverID == book.serverID && bookID == book.remoteID
    }
}

enum DownloadPackagePolicy {
    static func requiresReplacement(
        existingRevision: String,
        newRevision: String,
        existingPageCount: Int,
        newPageCount: Int
    ) -> Bool {
        existingRevision != newRevision || existingPageCount != newPageCount
    }
}

enum DownloadThroughputPolicy {
    /// Six concurrent transfers keeps Kavita downloads moving without
    /// overwhelming the server or allowing one book to monopolize the device.
    static let maximumConnectionsPerHost = 6

    /// Image downloads account for the file that just arrived instead of
    /// rescanning every page and recursively walking the package after each
    /// completion. This keeps completion work constant as books get larger.
    static func completedPageCount(current: Int, adding pages: Int = 1, pageCount: Int) -> Int {
        min(max(0, pageCount), max(0, current) + max(0, pages))
    }

    static func packageSize(current: Int64, addingFileBytes bytes: Int64) -> Int64 {
        max(0, current) + max(0, bytes)
    }

    static func packageSize(current: Int64, replacingFileBytes oldBytes: Int64, with newBytes: Int64) -> Int64 {
        max(0, max(0, current) - max(0, oldBytes)) + max(0, newBytes)
    }
}

enum DownloadProgressPolicy {
    /// Finished pages wait this long before their progress is written. Every
    /// write redraws each screen that lists downloads, so a burst of pages
    /// becomes one write instead of one per page.
    static let flushInterval: Duration = .milliseconds(500)

    /// Image packages are reconciled against the files on disk when they reach
    /// their last page, so progress that gets there is written immediately.
    static func reachesPackageBoundary(completed: Int, pending: Int, pageCount: Int) -> Bool {
        completed + pending >= max(0, pageCount - 1)
    }
}

/// Progress from finished transfers that has not been written yet.
struct PendingDownloadProgress {
    let key: BookKey
    var inventoryID: UUID?
    var addedPages = 0
    var sizeDelta: Int64 = 0
    /// The newest EPUB manifest, whose counts replace the record's.
    var manifest: EPUBPackageManifest?
}

enum DownloadQueuePolicy {
    static let preferenceKey = "parallelBookDownloads"
    static let defaultLimit = 3
    static let limits = 1...6

    static func limit(_ value: Int) -> Int { min(6, max(1, value)) }

    static func ordered(_ records: [DownloadRecord]) -> [DownloadRecord] {
        records.sorted {
            let left = rank($0.state), right = rank($1.state)
            if left != right { return left < right }
            let a = $0.enqueuedAt ?? $0.updatedAt, b = $1.enqueuedAt ?? $1.updatedAt
            return a == b ? $0.id < $1.id : a < b
        }
    }

    private static func rank(_ state: DownloadState) -> Int {
        switch state {
        case .downloading: 0
        case .queued: 1
        case .paused, .failed: 2
        case .complete: 3
        }
    }
}

enum DownloadLiveActivityPolicy {
    static func isVisible(for state: DownloadState) -> Bool {
        state == .queued || state == .downloading || state == .paused
    }
}

private struct DownloadActivitySnapshot: Sendable {
    let id: String
    let seriesTitle: String
    let bookTitle: String
    let completedPages: Int
    let pageCount: Int
    let state: DownloadState

    init(_ record: DownloadRecord) {
        id = record.id
        seriesTitle = record.seriesTitle
        bookTitle = record.bookTitle
        completedPages = record.completedPages
        pageCount = record.pageCount
        state = record.state
    }

    var contentState: DownloadLiveActivityAttributes.ContentState {
        DownloadLiveActivityAttributes.ContentState(
            completedUnitCount: completedPages,
            totalUnitCount: pageCount,
            status: state == .paused ? "Paused" : state == .queued ? "Queued" : "Downloading"
        )
    }
}

private actor DownloadLiveActivityCoordinator {
    static let shared = DownloadLiveActivityCoordinator()

    func sync(_ snapshots: [DownloadActivitySnapshot]) async {
        let visible = snapshots.filter { DownloadLiveActivityPolicy.isVisible(for: $0.state) }
        let visibleIDs = Set(visible.map(\.id))

        for activity in Activity<DownloadLiveActivityAttributes>.activities
            where !visibleIDs.contains(activity.attributes.downloadID) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        for snapshot in visible {
            let content = ActivityContent(state: snapshot.contentState, staleDate: nil)
            if let activity = Activity<DownloadLiveActivityAttributes>.activities.first(where: {
                $0.attributes.downloadID == snapshot.id
            }) {
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                let attributes = DownloadLiveActivityAttributes(
                    downloadID: snapshot.id,
                    seriesTitle: snapshot.seriesTitle,
                    bookTitle: snapshot.bookTitle
                )
                _ = try? Activity.request(attributes: attributes, content: content)
            }
        }
    }

    func endAll() async {
        for activity in Activity<DownloadLiveActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

enum BackgroundDownloadEvent: Sendable {
    case finished(DownloadTaskDescriptor, URL)
    case failed(DownloadTaskDescriptor, String)
}

protocol DownloadCoordinating: Sendable {
    func setHandler(_ handler: @escaping @Sendable (BackgroundDownloadEvent) async -> Void)
    func reconnect()
    func takeReceivedBytes() -> [String: Int64]
    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor, startImmediately: Bool)
    func tasks() async -> [URLSessionTask]
    func suspend(book: BookKey) async
    func resume(book: BookKey) async
    func cancel(book: BookKey) async
    func cancelAll() async
}

extension DownloadCoordinating {
    func takeReceivedBytes() -> [String: Int64] { [:] }
    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor) {
        enqueue(request, descriptor: descriptor, startImmediately: true)
    }
}

final class BackgroundDownloadCoordinator: NSObject, URLSessionDownloadDelegate, DownloadCoordinating, @unchecked Sendable {
    static let sessionIdentifier = "com.ram.KomgaReader.background-pages"
    static let shared = BackgroundDownloadCoordinator()

    private let lock = NSLock()
    private var backgroundContinuation: CheckedContinuation<Void, Never>?
    private var handler: (@Sendable (BackgroundDownloadEvent) async -> Void)?
    private var deliveredTaskIDs: Set<Int> = []
    private var pendingReceivedBytes: [String: Int64] = [:]
    private var pendingHandlerEvents = 0
    private var sessionFinishedDeliveringEvents = false
    /// Creating a background-session task waits on the session's own queue,
    /// which is busy while transfers finish. Tasks are created here instead of
    /// on the caller (the main actor); every other task operation waits for
    /// this queue first, so it always sees the tasks enqueued before it.
    private let taskCreationQueue = DispatchQueue(label: "com.ram.KomgaReader.download-task-creation")

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        configuration.httpMaximumConnectionsPerHost = DownloadThroughputPolicy.maximumConnectionsPerHost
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

    /// Drained once per visible-page sampling interval; delegate callbacks do
    /// no SwiftData work and never dispatch a main-actor task for each packet.
    func takeReceivedBytes() -> [String: Int64] {
        lock.withLock {
            defer { pendingReceivedBytes.removeAll(keepingCapacity: true) }
            return pendingReceivedBytes
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard bytesWritten > 0, let descriptor = descriptor(from: downloadTask) else { return }
        let id = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID).id
        lock.withLock { pendingReceivedBytes[id, default: 0] += bytesWritten }
    }

    func enqueue(_ request: URLRequest, descriptor: DownloadTaskDescriptor, startImmediately: Bool = true) {
        // Resolve the lazy session on the caller so it is never created twice.
        let session = session
        let description = try? JSONEncoder().encode(descriptor).base64EncodedString()
        taskCreationQueue.async {
            let task = session.downloadTask(with: request)
            task.taskDescription = description
            if startImmediately { task.resume() }
        }
    }

    private func finishPendingTaskCreation() async {
        await withCheckedContinuation { continuation in
            taskCreationQueue.async { continuation.resume() }
        }
    }

    private func allTasks() async -> [URLSessionTask] {
        let session = session
        await finishPendingTaskCreation()
        return await session.allTasks
    }

    func tasks() async -> [URLSessionTask] {
        let tasks = await allTasks()
        return lock.withLock {
            deliveredTaskIDs.formIntersection(Set(tasks.map(\.taskIdentifier)))
            return tasks.filter { !deliveredTaskIDs.contains($0.taskIdentifier) && $0.state != .canceling && $0.state != .completed }
        }
    }

    func suspend(book: BookKey) async {
        for task in await allTasks() where descriptor(from: task)?.belongs(to: book) == true {
            task.suspend()
        }
    }

    func resume(book: BookKey) async {
        for task in await allTasks() where descriptor(from: task)?.belongs(to: book) == true {
            task.resume()
        }
    }

    func cancel(book: BookKey) async {
        for task in await allTasks() where descriptor(from: task)?.belongs(to: book) == true {
            task.cancel()
        }
    }

    func cancelAll() async {
        for task in await allTasks() { task.cancel() }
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
        _ = lock.withLock { deliveredTaskIDs.insert(downloadTask.taskIdentifier) }
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try DownloadResponsePolicy.validate(downloadTask.response)
            try FileManager.default.moveItem(at: location, to: temporary)
            dispatch(.finished(descriptor, temporary))
        } catch {
            dispatch(.failed(descriptor, error.localizedDescription))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as? URLError)?.code != .cancelled,
              let descriptor = descriptor(from: task) else { return }
        _ = lock.withLock { deliveredTaskIDs.insert(task.taskIdentifier) }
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
        DownloadTaskDescriptor.decode(task.taskDescription)
    }
}

@MainActor @Observable
final class DownloadManager {
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let coordinator: any DownloadCoordinating
    @ObservationIgnored private var startingBooks: Set<String> = []
    @ObservationIgnored private var schedulingTask: Task<Void, Never>?
    @ObservationIgnored private var scheduleAgain = false
    @ObservationIgnored private var preparationTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var refillAfterPreparation: Set<String> = []
    @ObservationIgnored private var preparedBooks: Set<String> = []
    @ObservationIgnored private var imageCursors: [String: Int] = [:]
    @ObservationIgnored private var isResetting = false
    @ObservationIgnored private var enqueueingEPUBBooks: Set<String> = []
    @ObservationIgnored private var retiredServerIDs: Set<String> = []
    @ObservationIgnored private var clients: [String: ServerClient] = [:]
    @ObservationIgnored private var clientLoader: ((String) async -> ServerClient?)?
    @ObservationIgnored private var pendingActivitySnapshots: [DownloadActivitySnapshot]?
    @ObservationIgnored private var liveActivityUpdateTask: Task<Void, Never>?
    @ObservationIgnored private var pendingProgress: [String: PendingDownloadProgress] = [:]
    @ObservationIgnored private var progressFlushTask: Task<Void, Never>?
    @ObservationIgnored private var packagePreparations: [UUID: Task<Void, Never>] = [:]
    let transferSpeeds = DownloadTransferSpeeds()
    private(set) var activeCountByServer: [String: Int] = [:]
    var activeCount: Int { activeCountByServer.values.reduce(0, +) }
    /// Bumped only when a record transitions into `.complete`; drives
    /// completion feedback in the UI without exposing record internals.
    private(set) var completedDownloadEventCount = 0

    init(modelContainer: ModelContainer, coordinator: any DownloadCoordinating = BackgroundDownloadCoordinator.shared, defaults: UserDefaults = .standard) {
        container = modelContainer
        self.defaults = defaults
        parallelDownloadLimit = DownloadQueuePolicy.limit((defaults.object(forKey: DownloadQueuePolicy.preferenceKey) as? Int) ?? DownloadQueuePolicy.defaultLimit)
        self.coordinator = coordinator
        let records = (try? modelContainer.mainContext.fetch(FetchDescriptor<DownloadRecord>())) ?? []
        for record in records where record.enqueuedAt == nil { record.enqueuedAt = record.updatedAt }
        try? modelContainer.mainContext.save()
        for record in records where record.contentKind != .epub {
            guard let serverID = ServerID(string: record.serverID) else { continue }
            try? DownloadPaths.migrateImageRevision(record.fileHash, for: BookKey(serverID: serverID, remoteID: record.bookID))
        }
        coordinator.setHandler { [weak self] event in
            await self?.handleBackgroundEvent(event)
        }
        refreshCount()
    }

    func reconnect() {
        coordinator.reconnect()
        refreshCount()
        schedule()
    }

    /// Sampling belongs to the visible, active Downloads screen. Discard bytes
    /// received while hidden/backgrounded so returning never produces a spike.
    func monitorTransferSpeeds() async {
        _ = coordinator.takeReceivedBytes()
        transferSpeeds.reset()
        var previousTime = ProcessInfo.processInfo.systemUptime
        defer { transferSpeeds.reset() }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            let now = ProcessInfo.processInfo.systemUptime
            let received = coordinator.takeReceivedBytes()
            let downloading = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.stateRaw == "downloading" })
            let ids = Set(((try? container.mainContext.fetch(downloading)) ?? []).map(\.id))
            transferSpeeds.update(receivedBytes: received, elapsed: now - previousTime, downloadingIDs: ids)
            previousTime = now
        }
    }

    func setClientLoader(_ loader: @escaping (String) async -> ServerClient?) {
        clientLoader = loader
    }

    func setRetiredServerIDs(_ ids: Set<String>) {
        retiredServerIDs = ids
        refreshCount()
        schedule()
    }

    func register(_ client: ServerClient) {
        clients[client.profile.id.description] = client
        schedule()
    }

    func prepareForDeviceReset() async {
        transferSpeeds.reset()
        _ = coordinator.takeReceivedBytes()
        isResetting = true
        for task in Array(packagePreparations.values) { await task.value }
        let preparations = Array(preparationTasks.values)
        preparations.forEach { $0.cancel() }
        let scheduling = schedulingTask
        scheduling?.cancel()
        await scheduling?.value
        for task in preparations { await task.value }
        schedulingTask = nil
        await coordinator.cancelAll()
        liveActivityUpdateTask?.cancel()
        liveActivityUpdateTask = nil
        pendingActivitySnapshots = nil
        progressFlushTask?.cancel()
        progressFlushTask = nil
        pendingProgress.removeAll()
        await DownloadLiveActivityCoordinator.shared.endAll()
        clients.removeAll()
        preparedBooks.removeAll()
        imageCursors.removeAll()
        activeCountByServer = [:]
        isResetting = false
    }

    private(set) var parallelDownloadLimit: Int

    func setParallelDownloadLimit(_ value: Int) {
        parallelDownloadLimit = DownloadQueuePolicy.limit(value)
        defaults.set(parallelDownloadLimit, forKey: DownloadQueuePolicy.preferenceKey)
        schedule()
    }

    /// Persist before doing any provider work so bulk selections appear immediately.
    func enqueue(book: Book, seriesTitle: String, seriesReadingDirection: String = "RIGHT_TO_LEFT",
                 seriesTags: [String] = [], client: ServerClient) throws {
        clients[client.profile.id.description] = client
        let id = book.id
        let existing = try container.mainContext.fetch(FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.state == .queued || existing.state == .downloading
            || (existing.state == .complete && existing.fileHash == book.contentRevision) { return }
        let record = existing ?? DownloadRecord(book: book, seriesTitle: seriesTitle,
            seriesReadingDirection: seriesReadingDirection, seriesTags: seriesTags)
        if existing == nil { container.mainContext.insert(record) }
        updateMetadata(record, book: book, seriesTitle: seriesTitle,
                       seriesReadingDirection: seriesReadingDirection, seriesTags: seriesTags)
        record.state = .queued
        record.lastError = nil
        record.enqueuedAt = .now
        preparedBooks.remove(id)
        imageCursors.removeValue(forKey: id)
        pendingProgress.removeValue(forKey: id)
        try container.mainContext.save()
        refreshCount()
        schedule()
    }

    private func schedule() {
        guard !isResetting else { return }
        scheduleAgain = true
        guard schedulingTask == nil else { return }
        schedulingTask = Task { [weak self] in
            guard let self else { return }
            while scheduleAgain && !Task.isCancelled {
                scheduleAgain = false
                await scheduleQueue()
            }
            schedulingTask = nil
        }
    }

    private func scheduleQueue() async {
        let records = ((try? container.mainContext.fetch(FetchDescriptor<DownloadRecord>())) ?? [])
            .filter { !retiredServerIDs.contains($0.serverID) }
        if let clientLoader {
            let servers = Set(records.filter { $0.state == .queued || $0.state == .downloading }.map(\.serverID))
            for server in servers where clients[server] == nil {
                if let client = await clientLoader(server) { clients[server] = client }
            }
        }
        guard !isResetting, !Task.isCancelled else { return }
        for record in records where record.state == .downloading && clients[record.serverID] == nil {
            record.state = .queued
        }
        let active = records.filter { $0.state == .downloading }
        let waiting = DownloadQueuePolicy.ordered(records.filter { $0.state == .queued })
        // Keep already admitted books, then fill every vacant slot in FIFO order.
        let admitted = Array((DownloadQueuePolicy.ordered(active) + waiting.filter { clients[$0.serverID] != nil }).prefix(parallelDownloadLimit))
        let ids = Set(admitted.map(\.id))
        for record in active where !ids.contains(record.id) { record.state = .queued }
        for record in admitted { record.state = .downloading }
        try? container.mainContext.save()
        let tasks = await coordinator.tasks()
        for task in tasks {
            guard let descriptor = DownloadTaskDescriptor.decode(task.taskDescription) else { continue }
            let id = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID).id
            if retiredServerIDs.contains(descriptor.serverID.description) {
                task.cancel()
            } else if task.state == .running && !ids.contains(id) {
                task.suspend()
            }
        }
        refreshCount()
        for record in admitted where record.state == .downloading {
            guard let client = clients[record.serverID], let book = record.book else { continue }
            startPreparation(record: record, book: book, client: client)
        }
    }

    /// Prepares a book's package once, then keeps its share of transfers
    /// running. A request while one is already running runs again after it.
    private func startPreparation(record: DownloadRecord, book: Book, client: ServerClient) {
        guard startingBooks.insert(record.id).inserted else {
            refillAfterPreparation.insert(record.id)
            return
        }
        preparationTasks[book.id] = Task { [weak self] in
            guard let self else { return }
            defer {
                preparationTasks.removeValue(forKey: book.id)
                startingBooks.remove(book.id)
                let wantsRefill = refillAfterPreparation.remove(book.id) != nil
                if record.state == .complete || record.state == .failed { schedule() }
                else if wantsRefill { refill(book.id) }
            }
            do {
                if !preparedBooks.contains(book.id) {
                    let pages = book.contentKind == .epub ? [] : try await client.pages(book: book)
                    guard record.modelContext != nil, record.state == .downloading, record.book?.contentRevision == book.contentRevision else { return }
                    try await start(book: book, pages: pages, seriesTitle: record.seriesTitle,
                        seriesReadingDirection: record.seriesReadingDirection, seriesTags: record.seriesTags, client: client)
                    if canEnqueue(book: book) { preparedBooks.insert(book.id) }
                } else if book.contentKind == .epub, let manifest = EPUBOfflinePackage.loadManifest(for: book.key) {
                    try await enqueueMissingEPUBTasks(book: book, manifest: manifest, client: client)
                } else {
                    try await enqueueMissingImageTasks(book: book, pageCount: record.pageCount, client: client)
                }
            } catch {
                guard !isResetting, record.modelContext != nil, record.state == .downloading,
                      record.book?.contentRevision == book.contentRevision else { return }
                record.state = .failed
                record.lastError = error.localizedDescription
                try? container.mainContext.save()
                refreshCount()
                schedule()
            }
        }
    }

    /// A finished transfer frees one of its book's slots. Refilling only that
    /// book avoids a full pass over the queue for every page; anything that
    /// is not a prepared, downloading book takes the full pass instead.
    private func refill(_ id: String) {
        guard !isResetting else { return }
        if startingBooks.contains(id) {
            refillAfterPreparation.insert(id)
            return
        }
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard preparedBooks.contains(id),
              let record = try? container.mainContext.fetch(fetch).first,
              record.state == .downloading,
              let client = clients[record.serverID],
              let book = record.book else {
            schedule()
            return
        }
        startPreparation(record: record, book: book, client: client)
    }

    private func start(
        book: Book,
        pages: [BookPage],
        seriesTitle: String,
        seriesReadingDirection: String = "RIGHT_TO_LEFT",
        seriesTags: [String] = [],
        client: ServerClient
    ) async throws {
        if book.contentKind == .epub {
            try await startEPUB(
                book: book,
                seriesTitle: seriesTitle,
                seriesReadingDirection: seriesReadingDirection,
                seriesTags: seriesTags,
                client: client
            )
            return
        }
        try await startImagePackage(
            book: book,
            pages: pages,
            seriesTitle: seriesTitle,
            seriesReadingDirection: seriesReadingDirection,
            seriesTags: seriesTags,
            client: client
        )
    }

    private func startImagePackage(
        book: Book,
        pages: [BookPage],
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String],
        client: ServerClient
    ) async throws {
        let context = container.mainContext
        let id = book.id
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        let record: DownloadRecord
        let replacesExistingPackage: Bool
        if let existing = try context.fetch(descriptor).first {
            record = existing
            replacesExistingPackage = DownloadPackagePolicy.requiresReplacement(
                existingRevision: existing.fileHash,
                newRevision: book.contentRevision,
                existingPageCount: existing.pageCount,
                newPageCount: pages.count
            )
            record.fileHash = book.contentRevision
            record.contentKind = book.contentKind
            record.pageCount = pages.count
            record.lastError = nil
            updateMetadata(
                record,
                book: book,
                seriesTitle: seriesTitle,
                seriesReadingDirection: seriesReadingDirection,
                seriesTags: seriesTags
            )
        } else {
            record = DownloadRecord(
                book: book,
                seriesTitle: seriesTitle,
                seriesReadingDirection: seriesReadingDirection,
                seriesTags: seriesTags
            )
            record.pageCount = pages.count
            replacesExistingPackage = false
            context.insert(record)
        }
        if replacesExistingPackage {
            await coordinator.cancel(book: book.key)
            try? FileManager.default.removeItem(at: DownloadPaths.book(book.key))
        }
        guard record.state == .downloading else { return }
        let package = DownloadPaths.book(book.key)
        try DownloadPaths.saveImageRevision(book.contentRevision, for: book.key)
        let manifest = try JSONEncoder().encode(pages)
        try manifest.write(to: package.appending(path: "manifest.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Counting the files on disk includes pages still pending.
        pendingProgress.removeValue(forKey: id)
        let inventory = DownloadPaths.inventory(in: package, pageCount: pages.count)
        let completedPages = inventory.pages
        record.completedPages = completedPages
        record.sizeBytes = inventory.bytes
        record.state = !pages.isEmpty && completedPages == pages.count ? .complete : DownloadCompletionPolicy.incompleteState(current: record.state)
        try context.save()

        guard !pages.isEmpty else { throw ServerClientError.unsupported("This book has no downloadable pages.") }
        try await enqueueMissingImageTasks(book: book, pageCount: pages.count, client: client)
        refreshCount()
    }

    private func enqueueMissingImageTasks(book: Book, pageCount: Int, client: ServerClient) async throws {
        let tasks = await coordinator.tasks()
        guard canEnqueue(book: book) else { return }
        let existing = tasks.filter { DownloadTaskDescriptor.decode($0.taskDescription)?.belongs(to: book.key) == true }.sorted { $0.taskIdentifier < $1.taskIdentifier }
        let budget = max(1, DownloadThroughputPolicy.maximumConnectionsPerHost / parallelDownloadLimit)
        for task in existing.prefix(budget) where task.state == .suspended { task.resume() }
        for task in existing.dropFirst(budget) where task.state == .running { task.suspend() }
        guard existing.count < budget else { return }
        var slots = budget - existing.count
        var index = imageCursors[book.id] ?? 0
        let descriptors = existing.compactMap { DownloadTaskDescriptor.decode($0.taskDescription) }
        while index < pageCount && slots > 0 {
            let current = index
            index += 1
            if FileManager.default.fileExists(atPath: DownloadPaths.page(PageKey(book: book.key, index: current)).path)
                || descriptors.contains(where: { $0.page == current }) { continue }
            let request = try await client.pageRequest(book: book, zeroBasedPage: current)
            guard canEnqueue(book: book) else { return }
            coordinator.enqueue(request, descriptor: DownloadTaskDescriptor(serverID: book.key.serverID,
                bookID: book.key.remoteID, page: current, contentRevision: book.contentRevision))
            slots -= 1
        }
        imageCursors[book.id] = index
    }

    private func startEPUB(
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String],
        client: ServerClient
    ) async throws {
        clients[client.profile.id.description] = client
        async let infoTask = client.epubInfo(book: book)
        async let tocTask = client.epubTableOfContents(book: book)
        let (info, toc) = try await (infoTask, tocTask)
        guard canPrepare(book: book) else { return }
        let spineCount = max(1, info.pages)
        let context = container.mainContext
        let id = book.id
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        let record: DownloadRecord
        if let existing = try context.fetch(descriptor).first {
            record = existing
            record.fileHash = book.contentRevision
            record.contentKind = .epub
            record.pageCount = spineCount
            record.state = .downloading
            record.lastError = nil
            updateMetadata(
                record,
                book: book,
                seriesTitle: seriesTitle,
                seriesReadingDirection: seriesReadingDirection,
                seriesTags: seriesTags
            )
        } else {
            record = DownloadRecord(
                book: book,
                seriesTitle: seriesTitle,
                seriesReadingDirection: seriesReadingDirection,
                seriesTags: seriesTags
            )
            record.fileHash = book.contentRevision
            record.contentKind = .epub
            record.pageCount = spineCount
            record.state = .downloading
            context.insert(record)
        }

        let existing = EPUBOfflinePackage.loadManifest(for: book.key)
        let manifest: EPUBPackageManifest
        if let existing, existing.contentRevision == book.contentRevision, existing.spineCount == spineCount {
            manifest = existing
        } else {
            await coordinator.cancel(book: book.key)
            try? FileManager.default.removeItem(at: DownloadPaths.book(book.key))
            _ = DownloadPaths.book(book.key)
            manifest = EPUBPackageManifest(
                bookID: book.key.remoteID,
                contentRevision: book.contentRevision,
                spineCount: spineCount,
                tableOfContents: toc,
                resourceFiles: [:],
                completedSpineIndexes: [],
                completedResourceURLs: []
            )
        }
        guard canEnqueue(book: book) else { return }
        try EPUBOfflinePackage.saveManifest(manifest, for: book.key)
        try context.save()
        try await enqueueMissingEPUBTasks(book: book, manifest: manifest, client: client)
        if let current = EPUBOfflinePackage.loadManifest(for: book.key) {
            updateEPUBRecord(key: book.key, manifest: current)
        }
        refreshCount()
    }

    private func updateMetadata(
        _ record: DownloadRecord,
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String]
    ) {
        record.seriesTitle = seriesTitle
        record.bookTitle = book.displayTitle
        record.bookPayload = (try? JSONEncoder().encode(book)) ?? record.bookPayload
        record.seriesReadingDirection = seriesReadingDirection
        record.seriesTagsPayload = (try? JSONEncoder().encode(seriesTags)) ?? record.seriesTagsPayload
    }

    func remove(_ record: DownloadRecord) throws {
        guard let serverID = ServerID(string: record.serverID) else {
            throw ServerClientError.unsupported("This download has an invalid server identifier.")
        }
        let key = BookKey(serverID: serverID, remoteID: record.bookID)
        try? FileManager.default.removeItem(at: DownloadPaths.book(key))
        container.mainContext.delete(record)
        try container.mainContext.save()
        preparedBooks.remove(record.id)
        imageCursors.removeValue(forKey: record.id)
        pendingProgress.removeValue(forKey: record.id)
        Task { await coordinator.cancel(book: key); schedule() }
        refreshCount()
    }

    func pause(_ record: DownloadRecord) {
        record.state = .paused
        record.updatedAt = .now
        try? container.mainContext.save()
        guard let serverID = ServerID(string: record.serverID) else { return }
        let key = BookKey(serverID: serverID, remoteID: record.bookID)
        Task { await coordinator.suspend(book: key); schedule() }
        refreshCount()
    }

    func resume(_ record: DownloadRecord) {
        record.state = .queued
        record.lastError = nil
        record.updatedAt = .now
        imageCursors.removeValue(forKey: record.id)
        try? container.mainContext.save()
        schedule()
        refreshCount()
    }

    func retryFailed(client: ServerClient, books: [String: (Book, [BookPage], String)]) async {
        let serverID = client.profile.id.description
        let failed = (try? container.mainContext.fetch(
            FetchDescriptor<DownloadRecord>(predicate: #Predicate {
                $0.serverID == serverID && $0.stateRaw == "failed"
            })
        )) ?? []
        for item in failed {
            guard let value = books[item.bookID] else { continue }
            try? enqueue(book: value.0, seriesTitle: value.2, client: client)
        }
    }

    private func handleBackgroundEvent(_ event: BackgroundDownloadEvent) async {
        handle(event, coalescingProgress: true)
        // Keep the URLSession event alive until its progress is written and
        // replacement transfers have been submitted, including independent
        // package preparation for newly freed slots.
        repeat {
            for task in Array(packagePreparations.values) { await task.value }
            await progressFlushTask?.value
            await schedulingTask?.value
            for task in Array(preparationTasks.values) { await task.value }
        } while !packagePreparations.isEmpty || progressFlushTask != nil
            || schedulingTask != nil || !preparationTasks.isEmpty
    }

    /// Applies one finished or failed transfer. Background callbacks coalesce
    /// their progress into one write per `DownloadProgressPolicy.flushInterval`;
    /// direct callers see it written immediately.
    func handle(_ event: BackgroundDownloadEvent, coalescingProgress: Bool = false) {
        let descriptor: DownloadTaskDescriptor
        switch event {
        case .finished(let task, _), .failed(let task, _): descriptor = task
        }
        let id = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID).id
        switch event {
        case .finished(let descriptor, let temporaryURL):
            guard let record = matchingRecord(descriptor) else {
                try? FileManager.default.removeItem(at: temporaryURL)
                refill(id)
                return
            }
            switch descriptor.kind {
            case .imagePage:
                finishImagePage(record: record, descriptor: descriptor, temporaryURL: temporaryURL, coalescing: coalescingProgress)
            case .epubSpine:
                finishEPUBSpine(descriptor: descriptor, temporaryURL: temporaryURL, coalescing: coalescingProgress)
            case .epubResource:
                finishEPUBResource(descriptor: descriptor, temporaryURL: temporaryURL, coalescing: coalescingProgress)
            }
            // A slot is free either way; a state change has already queued a
            // full pass, and otherwise only this book needs another transfer.
            refill(id)
        case .failed(let descriptor, let message):
            guard matchingRecord(descriptor) != nil else {
                refill(id)
                return
            }
            updateRecord(descriptor: descriptor, error: message)
            schedule()
        }
    }

    private func matchingRecord(_ task: DownloadTaskDescriptor) -> DownloadRecord? {
        guard !retiredServerIDs.contains(task.serverID.description) else { return nil }
        let id = BookKey(serverID: task.serverID, remoteID: task.bookID).id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first,
              DownloadCompletionPolicy.matches(taskRevision: task.contentRevision, packageRevision: record.fileHash)
        else { return nil }
        return record
    }

    private func finishImagePage(record: DownloadRecord, descriptor: DownloadTaskDescriptor, temporaryURL: URL, coalescing: Bool) {
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
        var destination = DownloadPaths.page(PageKey(book: key, index: descriptor.page))
        // A duplicate background callback must not double-count or replace a
        // page that is already safely stored in the current package.
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            // Rare duplicate callbacks also provide a recovery point if the
            // process exited after moving a page but before saving its count.
            updateRecord(descriptor: descriptor, error: nil)
            return
        }
        do {
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            try destination.setResourceValues({ var value = URLResourceValues(); value.isExcludedFromBackup = true; return value }())
            let bytes = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let pending = (pendingProgress[record.id]?.addedPages ?? 0) + 1
            let boundary = DownloadProgressPolicy.reachesPackageBoundary(
                completed: record.completedPages, pending: pending, pageCount: record.pageCount
            )
            recordProgress(key: key, addedPages: 1, sizeDelta: max(0, bytes), writeNow: !coalescing || boundary,
                           scanPages: coalescing && boundary ? record.pageCount : nil)
        } catch {
            updateRecord(descriptor: descriptor, error: error.localizedDescription)
        }
    }

    /// Sanitizing a section is the slow part of an EPUB download, so it runs
    /// off the main actor. Writing the section and updating the manifest stay
    /// here, after checking the package was not replaced meanwhile.
    private func finishEPUBSpine(descriptor: DownloadTaskDescriptor, temporaryURL: URL, coalescing: Bool) {
        let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
        guard EPUBOfflinePackage.loadManifest(for: key) != nil,
              let client = clients[descriptor.serverID.description] else {
            try? FileManager.default.removeItem(at: temporaryURL)
            updateRecord(descriptor: descriptor, error: "Reconnect this server to continue the EPUB download.")
            return
        }
        let baseURL = client.profile.baseURL
        let id = UUID()
        packagePreparations[id] = Task { [weak self] in
            let prepared = await Task.detached(priority: .utility) {
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                return Result {
                    try EPUBDocumentBuilder.prepare(
                        fragment: EPUBDocumentBuilder.unwrapServerPage(Data(contentsOf: temporaryURL)),
                        preferences: EPUBReaderPreferences(),
                        baseURL: baseURL
                    )
                }
            }.value
            guard let self else { return }
            packagePreparations.removeValue(forKey: id)
            storeEPUBSpine(prepared, descriptor: descriptor, key: key, coalescing: coalescing)
        }
    }

    private func storeEPUBSpine(
        _ prepared: Result<EPUBPreparedDocument, Error>,
        descriptor: DownloadTaskDescriptor,
        key: BookKey,
        coalescing: Bool
    ) {
        guard !isResetting, matchingRecord(descriptor) != nil else { return }
        do {
            let document = try prepared.get()
            guard var manifest = EPUBOfflinePackage.loadManifest(for: key) else {
                updateRecord(descriptor: descriptor, error: "The EPUB manifest is missing.")
                return
            }
            let destination = EPUBOfflinePackage.spineURL(for: key, index: descriptor.page)
            let previousBytes = fileSize(at: destination)
            try document.fragment.data(using: .utf8)?.write(
                to: destination,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            manifest.completedSpineIndexes.insert(descriptor.page)
            for remoteValue in document.resources.values {
                guard let remoteURL = URL(string: remoteValue) else { continue }
                manifest.resourceFiles[remoteValue] = EPUBDocumentBuilder.resourceFileName(for: remoteURL)
            }
            try EPUBOfflinePackage.saveManifest(manifest, for: key)
            recordProgress(
                key: key,
                sizeDelta: fileSize(at: destination) - previousBytes,
                manifest: manifest,
                writeNow: !coalescing || manifest.isComplete,
                scanPages: coalescing && manifest.isComplete ? 0 : nil
            )
        } catch {
            updateRecord(descriptor: descriptor, error: error.localizedDescription)
        }
        // Newly discovered resources can be queued now.
        refill(key.id)
    }

    private func finishEPUBResource(descriptor: DownloadTaskDescriptor, temporaryURL: URL, coalescing: Bool) {
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
        guard let remoteValue = descriptor.resourceURL,
              let remoteURL = URL(string: remoteValue),
              var manifest = EPUBOfflinePackage.loadManifest(for: key) else {
            updateRecord(descriptor: descriptor, error: "The EPUB resource manifest is missing.")
            return
        }
        var destination = EPUBOfflinePackage.resourceURL(for: key, remoteURL: remoteURL)
        do {
            let previousBytes = fileSize(at: destination)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            try destination.setResourceValues({ var value = URLResourceValues(); value.isExcludedFromBackup = true; return value }())
            manifest.completedResourceURLs.insert(remoteValue)
            try EPUBOfflinePackage.saveManifest(manifest, for: key)
            recordProgress(
                key: key,
                sizeDelta: fileSize(at: destination) - previousBytes,
                manifest: manifest,
                writeNow: !coalescing || manifest.isComplete,
                scanPages: coalescing && manifest.isComplete ? 0 : nil
            )
        } catch {
            updateRecord(descriptor: descriptor, error: error.localizedDescription)
        }
    }

    private func enqueueMissingEPUBTasks(book: Book, manifest: EPUBPackageManifest, client: ServerClient) async throws {
        guard enqueueingEPUBBooks.insert(book.id).inserted else { return }
        defer { enqueueingEPUBBooks.remove(book.id) }
        let activeTasks = await coordinator.tasks()
        guard canEnqueue(book: book) else { return }
        let activeDescriptors = activeTasks.filter { $0.state != .canceling && $0.state != .completed }
            .compactMap { DownloadTaskDescriptor.decode($0.taskDescription) }
        let existing = activeTasks.filter { DownloadTaskDescriptor.decode($0.taskDescription)?.belongs(to: book.key) == true }.sorted { $0.taskIdentifier < $1.taskIdentifier }
        let budget = max(1, DownloadThroughputPolicy.maximumConnectionsPerHost / parallelDownloadLimit)
        for task in existing.prefix(budget) where task.state == .suspended { task.resume() }
        for task in existing.dropFirst(budget) where task.state == .running { task.suspend() }
        var slots = budget - existing.count
        guard slots > 0 else { return }
        for index in 0..<manifest.spineCount where !manifest.completedSpineIndexes.contains(index) {
            let descriptor = DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, spine: index, contentRevision: book.contentRevision)
            if activeDescriptors.contains(where: { $0.isSameResource(as: descriptor) }) { continue }
            do {
                let request = try await client.epubPageRequest(book: book, index: index)
                guard canEnqueue(book: book) else { return }
                coordinator.enqueue(request, descriptor: descriptor)
                slots -= 1
                if slots == 0 { return }
            }
        }
        for remoteValue in manifest.resourceFiles.keys where !manifest.completedResourceURLs.contains(remoteValue) {
            let descriptor = DownloadTaskDescriptor(serverID: book.key.serverID, bookID: book.key.remoteID, resourceURL: remoteValue, contentRevision: book.contentRevision)
            if activeDescriptors.contains(where: { $0.isSameResource(as: descriptor) }) { continue }
            do {
                let request = try await client.epubResourceRequest(book: book, reference: remoteValue)
                guard canEnqueue(book: book) else { return }
                coordinator.enqueue(request, descriptor: descriptor)
                slots -= 1
                if slots == 0 { return }
            }
        }
    }

    private func canPrepare(book: Book) -> Bool {
        guard !isResetting else { return false }
        let id = book.id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first else { return false }
        return record.state == .downloading && record.book?.contentRevision == book.contentRevision
    }

    private func canEnqueue(book: Book) -> Bool {
        guard !isResetting else { return false }
        let id = book.id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first else { return false }
        return record.fileHash == book.contentRevision && record.state == .downloading
    }

    private func cachedBook(key: BookKey) -> Book? {
        let id = key.id
        let download = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        if let book = (try? container.mainContext.fetch(download).first)?.book { return book }
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(Book.self, from: record.payload)
    }

    /// Reconciles an EPUB record with its manifest and the files on disk,
    /// used when a package starts or resumes.
    private func updateEPUBRecord(key: BookKey, manifest: EPUBPackageManifest) {
        let id = key.id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first else { return }
        // The manifest and disk already include anything still pending.
        pendingProgress.removeValue(forKey: id)
        let wasComplete = record.state == .complete
        applyEPUBProgress(record, key: key, manifest: manifest, sizeDelta: 0, reconcilePackageSize: true)
        if !wasComplete && record.state == .complete { completedDownloadEventCount &+= 1 }
        record.updatedAt = .now
        try? container.mainContext.save()
        refreshCount()
    }

    private func fileSize(at url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func updateRecord(descriptor: DownloadTaskDescriptor, error: String?) {
        let id = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID).id
        let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(fetch).first else { return }
        if let error {
            record.state = .failed
            record.lastError = error
        } else {
            // Counting the files on disk includes pages still pending.
            pendingProgress.removeValue(forKey: id)
            let key = BookKey(serverID: descriptor.serverID, remoteID: descriptor.bookID)
            let completed = DownloadPaths.storedPageCount(for: key, pageCount: record.pageCount)
            record.completedPages = completed
            record.sizeBytes = DownloadPaths.packageSize(for: key)
            let wasComplete = record.state == .complete
            if completed == record.pageCount {
                record.state = .complete
                record.lastError = nil
            } else if record.lastError != nil {
                record.state = .failed
            } else {
                record.state = DownloadCompletionPolicy.incompleteState(current: record.state)
            }
            if !wasComplete && record.state == .complete { completedDownloadEventCount &+= 1 }
        }
        record.updatedAt = .now
        try? container.mainContext.save()
        refreshCount()
    }

    // MARK: Coalesced progress

    /// Holds a finished transfer's progress. Each write to a record redraws
    /// every screen that lists downloads, so background callbacks wait for
    /// one write per interval; completion and direct callers write at once.
    private func recordProgress(
        key: BookKey,
        addedPages: Int = 0,
        sizeDelta: Int64,
        manifest: EPUBPackageManifest? = nil,
        writeNow: Bool,
        scanPages: Int? = nil
    ) {
        var entry = pendingProgress[key.id] ?? PendingDownloadProgress(key: key)
        entry.addedPages += addedPages
        entry.sizeDelta += sizeDelta
        if let manifest { entry.manifest = manifest }
        let scanID = scanPages.map { _ in UUID() }
        entry.inventoryID = scanID
        pendingProgress[key.id] = entry
        if let scanPages, let scanID {
            // A newer callback supersedes this inventory. Keep the pending
            // deltas until the latest scan finishes and the session can exit.
            let directory = DownloadPaths.book(key)
            packagePreparations[scanID] = Task { [weak self] in
                let inventory = await Task.detached(priority: .utility) {
                    DownloadPaths.inventory(in: directory, pageCount: scanPages)
                }.value
                guard let self else { return }
                packagePreparations[scanID] = nil
                guard pendingProgress[key.id]?.inventoryID == scanID, !isResetting else { return }
                applyPendingProgress(scanID: scanID, inventory: inventory)
            }
        } else if writeNow {
            flushProgressNow()
        } else if progressFlushTask == nil {
            progressFlushTask = Task { [weak self] in
                try? await Task.sleep(for: DownloadProgressPolicy.flushInterval)
                guard let self, !Task.isCancelled else { return }
                progressFlushTask = nil
                applyPendingProgress()
            }
        }
    }

    private func flushProgressNow() {
        progressFlushTask?.cancel()
        progressFlushTask = nil
        applyPendingProgress()
    }

    private func applyPendingProgress(scanID: UUID? = nil, inventory: (pages: Int, bytes: Int64)? = nil) {
        guard !pendingProgress.isEmpty, !isResetting else { return }
        let entries = pendingProgress.filter { $0.value.inventoryID == scanID }
        guard !entries.isEmpty else { return }
        for id in entries.keys { pendingProgress[id] = nil }
        var stateChanged = false
        for (id, entry) in entries {
            let fetch = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
            guard let record = try? container.mainContext.fetch(fetch).first else { continue }
            let previous = record.state
            if let manifest = entry.manifest {
                applyEPUBProgress(record, key: entry.key, manifest: manifest, sizeDelta: entry.sizeDelta, measuredSize: inventory?.bytes)
            } else {
                applyImageProgress(record, key: entry.key, addedPages: entry.addedPages, addedBytes: entry.sizeDelta, inventory: inventory)
            }
            record.updatedAt = .now
            if record.state != previous { stateChanged = true }
            if previous != .complete && record.state == .complete { completedDownloadEventCount &+= 1 }
        }
        try? container.mainContext.save()
        refreshCount()
        // A finished or failed book frees a slot for the next one in line.
        if stateChanged { schedule() }
    }

    private func applyImageProgress(_ record: DownloadRecord, key: BookKey, addedPages: Int, addedBytes: Int64,
                                    inventory: (pages: Int, bytes: Int64)?) {
        record.completedPages = DownloadThroughputPolicy.completedPageCount(
            current: record.completedPages,
            adding: addedPages,
            pageCount: record.pageCount
        )
        record.sizeBytes = DownloadThroughputPolicy.packageSize(
            current: record.sizeBytes,
            addingFileBytes: addedBytes
        )
        if record.completedPages >= max(0, record.pageCount - 1) {
            // Reconcile only at the package boundary. This preserves crash
            // recovery without bringing back a full scan after every page.
            let measured = inventory ?? DownloadPaths.inventory(in: DownloadPaths.book(key), pageCount: record.pageCount)
            record.completedPages = measured.pages
            record.sizeBytes = measured.bytes
        }
        if record.completedPages == record.pageCount {
            record.state = .complete
            record.lastError = nil
        } else if record.lastError != nil {
            record.state = .failed
        } else {
            record.state = DownloadCompletionPolicy.incompleteState(current: record.state)
        }
    }

    private func applyEPUBProgress(
        _ record: DownloadRecord,
        key: BookKey,
        manifest: EPUBPackageManifest,
        sizeDelta: Int64,
        measuredSize: Int64? = nil,
        reconcilePackageSize: Bool = false
    ) {
        record.pageCount = manifest.spineCount + manifest.resourceFiles.count
        record.completedPages = manifest.completedSpineIndexes.count + manifest.completedResourceURLs.count
        if reconcilePackageSize || manifest.isComplete {
            // Reconcile once when resuming and once at the package boundary so
            // manifest growth and crash recovery remain exact.
            record.sizeBytes = measuredSize ?? DownloadPaths.packageSize(for: key)
        } else {
            record.sizeBytes = max(0, record.sizeBytes + sizeDelta)
        }
        if manifest.isComplete {
            record.lastError = nil
            record.state = .complete
        } else if record.lastError != nil {
            record.state = .failed
        } else {
            record.state = DownloadCompletionPolicy.incompleteState(current: record.state)
        }
    }

    /// Counts active downloads for the tab badge and refreshes Live Activities
    /// from unfinished records only; completed downloads have no activity.
    private func refreshCount() {
        let unfinished = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.stateRaw != "complete" })
        let records = ((try? container.mainContext.fetch(unfinished)) ?? [])
            .filter { !retiredServerIDs.contains($0.serverID) }
        let counts = records.reduce(into: [String: Int]()) { counts, record in
            if record.state == .queued || record.state == .downloading {
                counts[record.serverID, default: 0] += 1
            }
        }
        if activeCountByServer != counts { activeCountByServer = counts }
        pendingActivitySnapshots = records.map(DownloadActivitySnapshot.init)
        guard liveActivityUpdateTask == nil else { return }
        liveActivityUpdateTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, let snapshots = pendingActivitySnapshots {
                pendingActivitySnapshots = nil
                await DownloadLiveActivityCoordinator.shared.sync(snapshots)
                do {
                    // ActivityKit does not need a separate update for every
                    // page. Coalescing to one current snapshot per second
                    // avoids competing with file moves and SwiftData saves.
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    break
                }
            }
            liveActivityUpdateTask = nil
        }
    }
}

private extension NSLock {
    func withLock<T>(_ action: () -> T) -> T {
        lock(); defer { unlock() }
        return action()
    }
}

enum DownloadResponsePolicy {
    static func validate(_ response: URLResponse?) throws {
        guard let response = response as? HTTPURLResponse else {
            throw ServerClientError.unsupported("The download server returned an invalid response.")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ServerClientError.unsupported(
                "Download failed (\(response.statusCode)): \(HTTPURLResponse.localizedString(forStatusCode: response.statusCode))"
            )
        }
    }
}

enum DownloadCompletionPolicy {
    static func incompleteState(current: DownloadState) -> DownloadState {
        current == .paused || current == .queued || current == .failed ? current : .downloading
    }

    static func matches(taskRevision: String?, packageRevision: String) -> Bool {
        // Tasks created before revision tagging remain resumable after update.
        taskRevision == nil || taskRevision == packageRevision
    }
}
