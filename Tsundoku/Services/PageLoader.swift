import Foundation
import os
import UIKit

enum PageLoadPriority: Sendable {
    case visible
    case prefetch

    var taskPriority: TaskPriority { self == .visible ? .userInitiated : .utility }
    var urlSessionPriority: Float { self == .visible ? URLSessionTask.highPriority : URLSessionTask.lowPriority }
    var requestTimeout: TimeInterval { self == .visible ? 45 : 90 }
    var maximumAttempts: Int { self == .visible ? 3 : 1 }
    var attemptTimeout: Duration { self == .visible ? .seconds(30) : .seconds(90) }
}

/// A visible cell may join a transfer that started as a prefetch. Keep
/// the bytes already received and promote both the task and retry policy.
final class PageTransferPriority: @unchecked Sendable {
    private let lock = NSLock()
    private var current: PageLoadPriority
    private weak var task: URLSessionTask?
    private let promotion = AsyncStream<Void>.makeStream()

    init(_ priority: PageLoadPriority) { current = priority }
    var value: PageLoadPriority { lock.withLock { current } }

    func attach(_ task: URLSessionTask) {
        lock.withLock {
            self.task = task
            task.priority = current.urlSessionPriority
        }
    }

    func promote() {
        lock.withLock {
            current = .visible
            task?.priority = PageLoadPriority.visible.urlSessionPriority
        }
        promotion.continuation.finish()
    }

    func waitForPromotion() async {
        for await _ in promotion.stream {}
    }
}

enum PageLoadRetryPolicy {
    static func shouldRetry(_ error: Error, attempt: Int, priority: PageLoadPriority) -> Bool {
        guard attempt < priority.maximumAttempts, let error = error as? URLError else { return false }
        return [
            .timedOut,
            .networkConnectionLost,
            .cannotFindHost,
            .cannotConnectToHost,
            .dnsLookupFailed,
            .notConnectedToInternet,
            .resourceUnavailable
        ].contains(error.code)
    }
}

enum PageMemoryCachePolicy {
    // Color manga pages are commonly 14-29 MB once decoded. Keep enough
    // display-ready pages for a fast vertical fling while still letting
    // NSCache discard them immediately when the system applies memory pressure.
    static let compressedByteLimit = 192 * 1024 * 1024
    static let decodedByteLimit = 256 * 1024 * 1024
    static let decodedCountLimit = 24
}

enum PageThumbnailPolicy {
    /// Slightly larger than the servers' 300-320 px thumbnails so on-device
    /// downsampling of already-cached pages stays sharp in a three-column grid.
    static let maxPixelSize = 360
    static let memoryCountLimit = 400
    static let memoryByteLimit = 48 * 1024 * 1024
}

/// NSCache synchronizes lookups and eviction. Only prepared, immutable
/// images cross actors. A hit never waits behind file I/O or starts a task.
final class PreparedImageCache: @unchecked Sendable {
    private let storage = NSCache<NSString, UIImage>()

    init(count: Int, bytes: Int) {
        storage.countLimit = count
        storage.totalCostLimit = bytes
    }

    func image(for key: String) -> UIImage? { storage.object(forKey: key as NSString) }

    func insert(_ image: UIImage, for key: String) {
        guard let bitmap = image.cgImage else { return }
        storage.setObject(image, forKey: key as NSString, cost: bitmap.bytesPerRow * bitmap.height)
    }

    func remove(_ key: String) { storage.removeObject(forKey: key as NSString) }
    func removeAll() { storage.removeAllObjects() }
}

/// NSCache can discard any equal-cost image on overflow, including the
/// next page. Make room before inserting, keeping the closest display units
/// first. Only keys and costs are tracked here, never a second image copy.
struct PageImageBudget {
    private var costs: [String: Int] = [:]
    private var order: [String] = []
    private var priorities: [String: Int] = [:]
    let byteLimit: Int
    let countLimit: Int

    init(byteLimit: Int = PageMemoryCachePolicy.decodedByteLimit,
         countLimit: Int = PageMemoryCachePolicy.decodedCountLimit) {
        self.byteLimit = byteLimit
        self.countLimit = countLimit
    }

    mutating func prioritize(_ keys: [String]) {
        priorities = Dictionary(keys.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    }

    mutating func admit(_ key: String, cost: Int, isResident: (String) -> Bool) -> [String] {
        guard cost <= byteLimit else { return [key] }
        // NSCache may have dropped images independently under system pressure.
        order.removeAll { id in
            guard id == key || !isResident(id) else { return false }
            costs[id] = nil
            return true
        }
        costs[key] = cost
        order.append(key)
        var total = costs.values.reduce(0, +)
        var evicted: [String] = []
        while total > byteLimit || order.count > countLimit {
            // max returns the first equal candidate, so pages outside the
            // active window fall back to oldest insertion first.
            guard let victim = order.max(by: {
                priorities[$0, default: .max] < priorities[$1, default: .max]
            }) else { break }
            order.removeAll { $0 == victim }
            total -= costs.removeValue(forKey: victim) ?? 0
            evicted.append(victim)
        }
        return evicted
    }
}

actor PageLoader {
    typealias ProgressHandler = @Sendable (Double?) -> Void

    private struct Flight {
        let id: UUID
        let task: Task<Data, Error>
        let priority: PageTransferPriority
        let progress: PageProgressBroadcaster
        var waiters: Set<UUID>
    }

    private struct ImageFlight {
        let id: UUID
        let task: Task<UIImage?, Never>
    }

    private let memory = NSCache<NSString, NSData>()
    private let images = PreparedImageCache(
        count: PageMemoryCachePolicy.decodedCountLimit, bytes: PageMemoryCachePolicy.decodedByteLimit
    )
    private let thumbnails = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let root: URL
    private let thumbnailRoot: URL
    private var thumbnailWarmups: [String: Task<Data?, Never>] = [:]
    private var warmedThumbnailBooks: Set<String> = []
    private let transfer = PageTransferSession()
    private var inFlight: [String: Flight] = [:]
    private var imageInFlight: [String: ImageFlight] = [:]
    private var memoryGeneration = 0
    private var imageBudget = PageImageBudget()

    init() {
        memory.totalCostLimit = PageMemoryCachePolicy.compressedByteLimit
        thumbnails.countLimit = PageThumbnailPolicy.memoryCountLimit
        thumbnails.totalCostLimit = PageThumbnailPolicy.memoryByteLimit
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        root = caches.appending(path: "PageCache", directoryHint: .isDirectory)
        thumbnailRoot = caches.appending(path: "PageThumbnails", directoryHint: .isDirectory)
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: thumbnailRoot, withIntermediateDirectories: true)
    }

    func data(
        for book: Book,
        zeroBasedPage: Int,
        client: ServerClient?,
        priority: PageLoadPriority = .visible,
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> Data {
        let key = PageKey(book: book.key, index: zeroBasedPage)
        let resourceID = resourceID(for: book, page: key)
        let cacheKey = resourceID as NSString
        if let cached = memory.object(forKey: cacheKey) {
            progress(1)
            return cached as Data
        }
        let downloaded = DownloadPaths.page(key)
        if DownloadPaths.imagePackageMatches(book), fileManager.fileExists(atPath: downloaded.path) {
            let data = try Data(contentsOf: downloaded, options: .mappedIfSafe)
            memory.setObject(data as NSData, forKey: cacheKey, cost: data.count)
            progress(1)
            return data
        }
        let disk = cacheURL(for: resourceID)
        if fileManager.fileExists(atPath: disk.path) {
            let data = try Data(contentsOf: disk, options: .mappedIfSafe)
            memory.setObject(data as NSData, forKey: cacheKey, cost: data.count)
            progress(1)
            return data
        }
        guard let client else {
            throw ServerClientError.unsupported("This page is not available in the downloaded package.")
        }
        let waiterID = UUID()
        if var flight = inFlight[resourceID] {
            if priority == .visible { flight.priority.promote() }
            flight.waiters.insert(waiterID)
            inFlight[resourceID] = flight
            flight.progress.add(waiterID, handler: progress)
            return try await wait(for: flight, resourceID: resourceID, waiterID: waiterID)
        }

        let flightID = UUID()
        let sharedPriority = PageTransferPriority(priority)
        let broadcaster = PageProgressBroadcaster()
        broadcaster.add(waiterID, handler: progress)
        let task = Task(priority: priority.taskPriority) { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.fetchAndCache(
                book: book,
                zeroBasedPage: zeroBasedPage,
                client: client,
                priority: sharedPriority,
                resourceID: resourceID,
                broadcaster: broadcaster
            )
        }
        let flight = Flight(id: flightID, task: task, priority: sharedPriority, progress: broadcaster, waiters: [waiterID])
        inFlight[resourceID] = flight
        return try await wait(for: flight, resourceID: resourceID, waiterID: waiterID)
    }

    func prioritize(_ segments: [PageSegment], book: Book, cropPolicy: CropPolicy) {
        imageBudget.prioritize(segments.map { imageKey(book, $0, cropPolicy) })
    }

    nonisolated func preparedImage(for book: Book, segment: PageSegment, cropPolicy: CropPolicy) -> UIImage? {
        images.image(for: imageKey(book, segment, cropPolicy))
    }

    private nonisolated func imageKey(_ book: Book, _ segment: PageSegment, _ cropPolicy: CropPolicy) -> String {
        let page = PageKey(book: book.key, index: segment.pageIndex)
        let rect = segment.normalizedCrop
        return "\(resourceID(for: book, page: page)):\(rect.minX):\(rect.minY):\(rect.width):\(rect.height):\(cropPolicy.rawValue)"
    }

    func image(
        for book: Book,
        segment: PageSegment,
        cropPolicy: CropPolicy,
        client: ServerClient?,
        priority: PageLoadPriority = .visible,
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> UIImage? {
        let imageID = imageKey(book, segment, cropPolicy)
        if let cached = images.image(for: imageID) {
            progress(1)
            return cached
        }
        let requestGeneration = memoryGeneration
        let bytes = try await data(
            for: book,
            zeroBasedPage: segment.pageIndex,
            client: client,
            priority: priority,
            progress: progress
        )

        try Task.checkCancellation()
        // `data` is actor-reentrant. A visible cell and its prefetch can both
        // arrive here after awaiting the same transfer, so check the cache
        // again and share one expensive full-resolution decode when necessary.
        if let cached = images.image(for: imageID) {
            progress(1)
            return cached
        }
        if let flight = imageInFlight[imageID] {
            let image = await flight.task.value
            progress(1)
            return image
        }

        let flightID = UUID()
        let task = Task.detached(priority: priority.taskPriority) {
            ImageProcessor.image(from: bytes, segment: segment, cropPolicy: cropPolicy)
        }
        imageInFlight[imageID] = ImageFlight(id: flightID, task: task)
        let image = await task.value
        if imageInFlight[imageID]?.id == flightID {
            imageInFlight[imageID] = nil
        }
        if requestGeneration == memoryGeneration, let image, let bitmap = image.cgImage {
            let evicted = imageBudget.admit(imageID, cost: bitmap.bytesPerRow * bitmap.height) { [images] in
                images.image(for: $0) != nil
            }
            for key in evicted { images.remove(key) }
            if !evicted.contains(imageID) { images.insert(image, for: imageID) }
        }
        return image
    }

    /// A small page preview for navigation. Bytes already on the device are
    /// downsampled locally; otherwise the provider's page-thumbnail route is
    /// used so browsing a grid never downloads full-resolution pages.
    func thumbnail(for book: Book, zeroBasedPage: Int, client: ServerClient?) async -> UIImage? {
        let page = PageKey(book: book.key, index: zeroBasedPage)
        let resourceID = resourceID(for: book, page: page)
        let cacheKey = "thumbnail:\(resourceID)" as NSString
        if let cached = thumbnails.object(forKey: cacheKey) { return cached }

        let requestGeneration = memoryGeneration
        let thumbnailFile = thumbnailCacheURL(for: resourceID)
        let source: Data?
        if let local = localPageData(for: book, page: page, resourceID: resourceID) {
            source = local
        } else if let stored = try? Data(contentsOf: thumbnailFile) {
            source = stored
        } else if let client {
            source = await remoteThumbnailData(
                for: book,
                zeroBasedPage: zeroBasedPage,
                client: client,
                destination: thumbnailFile
            )
        } else {
            source = nil
        }
        guard let source, !Task.isCancelled else { return nil }
        let image = await Task.detached(priority: .utility) {
            ImageProcessor.thumbnail(from: source, maxPixelSize: PageThumbnailPolicy.maxPixelSize)
        }.value
        if requestGeneration == memoryGeneration, let image, let cgImage = image.cgImage {
            thumbnails.setObject(image, forKey: cacheKey, cost: cgImage.bytesPerRow * cgImage.height)
        }
        return image
    }

    func purgeMemory() {
        memoryGeneration &+= 1
        memory.removeAllObjects()
        imageBudget = PageImageBudget()
        images.removeAll()
        thumbnails.removeAllObjects()
    }

    /// Full-resolution bytes that are already present on this device. Unlike
    /// `data(for:)`, this never promotes them into the reading memory cache.
    private func localPageData(for book: Book, page: PageKey, resourceID: String) -> Data? {
        if let cached = memory.object(forKey: resourceID as NSString) { return cached as Data }
        let downloaded = DownloadPaths.page(page)
        if DownloadPaths.imagePackageMatches(book), fileManager.fileExists(atPath: downloaded.path) {
            return try? Data(contentsOf: downloaded, options: .mappedIfSafe)
        }
        let disk = cacheURL(for: resourceID)
        guard fileManager.fileExists(atPath: disk.path) else { return nil }
        return try? Data(contentsOf: disk, options: .mappedIfSafe)
    }

    private func remoteThumbnailData(
        for book: Book,
        zeroBasedPage: Int,
        client: ServerClient,
        destination: URL
    ) async -> Data? {
        let bookResource = "\(book.key.id):\(book.contentRevision)"
        if !warmedThumbnailBooks.contains(bookResource) {
            if let warmup = thumbnailWarmups[bookResource] {
                _ = await warmup.value
            } else {
                // The first request makes the server render the complete set;
                // concurrent first requests would each start that render.
                let warmup = Task { [weak self] () -> Data? in
                    await self?.fetchThumbnailData(
                        for: book,
                        zeroBasedPage: zeroBasedPage,
                        client: client,
                        destination: destination
                    )
                }
                thumbnailWarmups[bookResource] = warmup
                let data = await warmup.value
                thumbnailWarmups[bookResource] = nil
                if data != nil { warmedThumbnailBooks.insert(bookResource) }
                return data
            }
        }
        guard !Task.isCancelled else { return nil }
        return await fetchThumbnailData(
            for: book,
            zeroBasedPage: zeroBasedPage,
            client: client,
            destination: destination
        )
    }

    private func fetchThumbnailData(
        for book: Book,
        zeroBasedPage: Int,
        client: ServerClient,
        destination: URL
    ) async -> Data? {
        guard var request = try? await client.pageThumbnailRequest(book: book, zeroBasedPage: zeroBasedPage) else {
            return nil
        }
        request.timeoutInterval = PageLoadPriority.prefetch.requestTimeout
        guard let data = try? await transferData(
            for: request,
            priority: PageTransferPriority(.prefetch),
            progress: { _ in }
        ), !data.isEmpty else { return nil }
        try? data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return data
    }

    private func fetchAndCache(
        book: Book,
        zeroBasedPage: Int,
        client: ServerClient,
        priority: PageTransferPriority,
        resourceID: String,
        broadcaster: PageProgressBroadcaster
    ) async throws -> Data {
        let requestGeneration = memoryGeneration
        var request = try await client.pageRequest(book: book, zeroBasedPage: zeroBasedPage)
        var attempt = 1
        while true {
            do {
                request.timeoutInterval = priority.value.requestTimeout
                let data = try await transferData(
                    for: request,
                    priority: priority,
                    progress: { broadcaster.report($0) }
                )
                let disk = cacheURL(for: resourceID)
                try? data.write(to: disk, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                if requestGeneration == memoryGeneration {
                    memory.setObject(data as NSData, forKey: resourceID as NSString, cost: data.count)
                }
                broadcaster.report(1)
                return data
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                guard PageLoadRetryPolicy.shouldRetry(error, attempt: attempt, priority: priority.value) else { throw error }
                attempt += 1
                broadcaster.report(0)
                try await Task.sleep(for: .milliseconds(250 * attempt))
            }
        }
    }

    private func transferData(
        for request: URLRequest,
        priority: PageTransferPriority,
        progress: @escaping PageTransferSession.ProgressHandler
    ) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { [transfer] in
                try await transfer.data(
                    for: request,
                    priority: priority.value.urlSessionPriority,
                    sharedPriority: priority,
                    progress: progress
                )
            }
            let initial = priority.value
            if initial == .prefetch {
                group.addTask {
                    await priority.waitForPromotion()
                    try await Task.sleep(for: PageLoadPriority.visible.attemptTimeout)
                    throw URLError(.timedOut)
                }
            }
            group.addTask {
                try await Task.sleep(for: initial.attemptTimeout)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    private func wait(for flight: Flight, resourceID: String, waiterID: UUID) async throws -> Data {
        try await withTaskCancellationHandler {
            do {
                let data = try await flight.task.value
                finishWaiter(resourceID: resourceID, flightID: flight.id, waiterID: waiterID)
                return data
            } catch {
                finishWaiter(resourceID: resourceID, flightID: flight.id, waiterID: waiterID)
                throw error
            }
        } onCancel: {
            Task { await self.cancelWaiter(resourceID: resourceID, flightID: flight.id, waiterID: waiterID) }
        }
    }

    private func finishWaiter(resourceID: String, flightID: UUID, waiterID: UUID) {
        guard var flight = inFlight[resourceID], flight.id == flightID else { return }
        flight.progress.remove(waiterID)
        flight.waiters.remove(waiterID)
        inFlight[resourceID] = flight.waiters.isEmpty ? nil : flight
    }

    private func cancelWaiter(resourceID: String, flightID: UUID, waiterID: UUID) {
        guard var flight = inFlight[resourceID], flight.id == flightID else { return }
        flight.progress.remove(waiterID)
        flight.waiters.remove(waiterID)
        if flight.waiters.isEmpty {
            flight.task.cancel()
            inFlight[resourceID] = nil
        } else {
            inFlight[resourceID] = flight
        }
    }

    private nonisolated func resourceID(for book: Book, page: PageKey) -> String {
        "\(page.id):\(book.contentRevision)"
    }

    private func cacheURL(for resourceID: String) -> URL {
        root.appending(path: Self.safeFileName(resourceID) + ".page")
    }

    private func thumbnailCacheURL(for resourceID: String) -> URL {
        thumbnailRoot.appending(path: Self.safeFileName(resourceID) + ".thumb")
    }

    private static func safeFileName(_ resourceID: String) -> String {
        String(resourceID.map { character in
            character.isLetter || character.isNumber || character == "-" ? character : "_"
        })
    }
}

private final class PageProgressBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [UUID: PageLoader.ProgressHandler] = [:]
    private var latest: Double? = 0
    private var lastBroadcast: Double? = 0

    func add(_ id: UUID, handler: @escaping PageLoader.ProgressHandler) {
        let value = lock.withLock {
            handlers[id] = handler
            return latest
        }
        handler(value)
    }

    func remove(_ id: UUID) {
        lock.withLock { handlers[id] = nil }
    }

    func report(_ value: Double?) {
        let callbacks: [PageLoader.ProgressHandler] = lock.withLock {
            latest = value
            guard PageLoadingProgress.shouldEmit(previous: lastBroadcast, next: value) else { return [] }
            lastBroadcast = value
            return Array(handlers.values)
        }
        callbacks.forEach { $0(value) }
    }
}

enum PageLoadingProgress {
    static func fraction(totalBytesWritten: Int64, expectedBytes: Int64) -> Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1, max(0, Double(totalBytesWritten) / Double(expectedBytes)))
    }

    /// Download delegates can report hundreds of tiny increments for a large
    /// color page. Each visible-page update ultimately animates UIKit progress
    /// on the main actor, so emit meaningful steps instead of one animation per
    /// network chunk. Unknown progress, completion, and retries remain prompt.
    static func shouldEmit(previous: Double?, next: Double?, minimumStep: Double = 0.05) -> Bool {
        guard previous != next else { return false }
        guard let previous, let next else { return true }
        if next >= 1 || next < previous { return true }
        return next - previous >= minimumStep - 1e-9
    }
}

final class PageTransferSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias ProgressHandler = @Sendable (Double?) -> Void

    private struct Job {
        let continuation: CheckedContinuation<Data, Error>
        let progress: ProgressHandler
    }

    private final class CancellationToken: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var cancelled = false

        /// Starts the task while holding the same lock used by cancellation.
        /// Once this returns `true`, cancellation can only observe a resumed
        /// task, for which URLSession will deliver the delegate completion.
        func start(_ task: URLSessionDownloadTask) -> Bool {
            lock.withLock {
                self.task = task
                guard !cancelled else { return false }
                task.resume()
                return true
            }
        }

        func cancel() {
            let task = lock.withLock {
                cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 180
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func data(for request: URLRequest, priority: Float, sharedPriority: PageTransferPriority? = nil, progress: @escaping ProgressHandler) async throws -> Data {
        let cancellationToken = CancellationToken()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: request)
                task.priority = priority
                sharedPriority?.attach(task)
                // Register the continuation before cancellation can reach the
                // URLSession delegate. Otherwise an immediate cancel may finish
                // before the job exists and leave the caller suspended forever.
                lock.withLock {
                    jobs[task.taskIdentifier] = Job(continuation: continuation, progress: progress)
                }
                progress(0)
                guard cancellationToken.start(task) else {
                    // A task cancelled before URLSession starts does not
                    // reliably receive a delegate completion. Finish its job
                    // here so the checked continuation cannot remain suspended.
                    task.cancel()
                    removeJob(for: task.taskIdentifier)?.continuation.resume(throwing: CancellationError())
                    return
                }
            }
        } onCancel: {
            cancellationToken.cancel()
        }
    }

#if DEBUG
    /// Reserves an unstarted task identifier for deterministic coverage of the
    /// session's single identifier namespace. The task owns no continuation.
    func taskIdentifierForTesting(request: URLRequest) -> Int {
        let task = session.downloadTask(with: request)
        let identifier = task.taskIdentifier
        task.cancel()
        return identifier
    }
#endif

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let callback = lock.withLock { jobs[downloadTask.taskIdentifier]?.progress }
        callback?(PageLoadingProgress.fraction(totalBytesWritten: totalBytesWritten, expectedBytes: totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let job = removeJob(for: downloadTask.taskIdentifier) else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse else {
                throw ServerClientError.unsupported("The page server returned an invalid response.")
            }
            guard (200..<300).contains(response.statusCode) else {
                let message = HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
                throw ServerClientError.unsupported("Page request failed (\(response.statusCode)): \(message)")
            }
            // The system removes this temporary file after the delegate returns,
            // so the page must own its bytes rather than memory-map the URL.
            let data = try Data(contentsOf: location)
            job.progress(1)
            job.continuation.resume(returning: data)
        } catch {
            job.continuation.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let job = removeJob(for: task.taskIdentifier) else { return }
        job.continuation.resume(throwing: error)
    }

    private func removeJob(for taskIdentifier: Int) -> Job? {
        lock.withLock { jobs.removeValue(forKey: taskIdentifier) }
    }
}

private extension NSLock {
    func withLock<T>(_ action: () -> T) -> T {
        lock(); defer { unlock() }
        return action()
    }
}

enum DownloadPaths {
    private static let baseRoot: URL =
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Downloads", directoryHint: .isDirectory)
    /// Every page path passes through `root`, including per-page loops while
    /// downloading and reading, so the folder is prepared once per process.
    private static let rootPrepared = OSAllocatedUnfairLock(initialState: false)

    static var root: URL {
        let url = baseRoot
        rootPrepared.withLock { prepared in
            guard !prepared else { return }
            var directory = url
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            prepared = FileManager.default.fileExists(atPath: directory.path)
        }
        return url
    }

    static func book(_ key: BookKey) -> URL {
        let url = root.appending(path: key.serverID.description).appending(path: key.remoteID, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func page(_ key: PageKey) -> URL { page(key.index, in: book(key.book)) }

    /// How many of a book's pages are on disk, resolving its folder once.
    static func storedPageCount(for key: BookKey, pageCount: Int) -> Int {
        let directory = book(key)
        return (0..<max(0, pageCount)).filter {
            FileManager.default.fileExists(atPath: page($0, in: directory).path)
        }.count
    }

    private static func page(_ index: Int, in directory: URL) -> URL {
        directory.appending(path: String(format: "%06d.page", index))
    }

    static func imagePackageMatches(_ value: Book) -> Bool {
        let url = book(value.key).appending(path: "image-revision.json")
        guard let data = try? Data(contentsOf: url),
              let revision = try? JSONDecoder().decode(String.self, from: data) else { return false }
        return revision == value.contentRevision
    }

    static func saveImageRevision(_ revision: String, for key: BookKey) throws {
        try JSONEncoder().encode(revision).write(
            to: book(key).appending(path: "image-revision.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    /// Upgrade old manifests only using the revision owned by their download record.
    static func migrateImageRevision(_ revision: String, for key: BookKey) throws {
        let package = book(key)
        guard FileManager.default.fileExists(atPath: package.appending(path: "manifest.json").path),
              !FileManager.default.fileExists(atPath: package.appending(path: "image-revision.json").path) else { return }
        try saveImageRevision(revision, for: key)
    }

    static func imageManifest(for value: Book) -> [BookPage]? {
        guard imagePackageMatches(value) else { return nil }
        let url = book(value.key).appending(path: "manifest.json")
        guard let data = try? Data(contentsOf: url),
              let pages = try? JSONDecoder().decode([BookPage].self, from: data),
              !pages.isEmpty else { return nil }
        return pages
    }

    static func packageSize(for key: BookKey) -> Int64 {
        inventory(in: book(key), pageCount: 0).bytes
    }

    /// Count only canonical image page files in this package. EPUB resources,
    /// manifests and stale page numbers still contribute to disk usage.
    static func inventory(in directory: URL, pageCount: Int) -> (pages: Int, bytes: Int64) {
        let properties: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: properties,
            options: [.skipsHiddenFiles]
        ) else { return (0, 0) }
        var total: Int64 = 0
        var pages = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(properties)),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
            if pageCount > 0, enumerator.level == 1, url.pathExtension == "page",
               let index = Int(url.deletingPathExtension().lastPathComponent),
               (0..<pageCount).contains(index), url.lastPathComponent == String(format: "%06d.page", index) {
                pages += 1
            }
        }
        return (pages, total)
    }

    static func removeAll() throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: baseRoot.path) {
            try fileManager.removeItem(at: baseRoot)
        }
        rootPrepared.withLock { $0 = false }
    }
}
