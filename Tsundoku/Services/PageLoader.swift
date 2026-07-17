import Foundation

actor PageLoader {
    typealias ProgressHandler = @Sendable (Double?) -> Void

    private let memory = NSCache<NSString, NSData>()
    private let fileManager = FileManager.default
    private let root: URL
    private let transfer = PageTransferSession()

    init() {
        memory.totalCostLimit = 96 * 1024 * 1024
        root = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "PageCache", directoryHint: .isDirectory)
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func data(
        for book: Book,
        zeroBasedPage: Int,
        client: ServerClient,
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> Data {
        let key = PageKey(book: book.key, index: zeroBasedPage)
        let cacheKey = key.id as NSString
        if let cached = memory.object(forKey: cacheKey) {
            progress(1)
            return cached as Data
        }
        let downloaded = DownloadPaths.page(key)
        if fileManager.fileExists(atPath: downloaded.path) {
            let data = try Data(contentsOf: downloaded, options: .mappedIfSafe)
            memory.setObject(data as NSData, forKey: cacheKey, cost: data.count)
            progress(1)
            return data
        }
        let disk = cacheURL(for: key)
        if fileManager.fileExists(atPath: disk.path) {
            let data = try Data(contentsOf: disk, options: .mappedIfSafe)
            memory.setObject(data as NSData, forKey: cacheKey, cost: data.count)
            progress(1)
            return data
        }
        var request = try await client.pageRequest(book: book, zeroBasedPage: zeroBasedPage)
        request.timeoutInterval = 90
        let data = try await transfer.data(for: request, progress: progress)
        try? data.write(to: disk, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        memory.setObject(data as NSData, forKey: cacheKey, cost: data.count)
        progress(1)
        return data
    }

    func purgeMemory() { memory.removeAllObjects() }

    private func cacheURL(for key: PageKey) -> URL {
        root.appending(path: key.id.replacingOccurrences(of: ":", with: "_") + ".page")
    }
}

enum PageLoadingProgress {
    static func fraction(totalBytesWritten: Int64, expectedBytes: Int64) -> Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1, max(0, Double(totalBytesWritten) / Double(expectedBytes)))
    }
}

private final class PageTransferSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias ProgressHandler = @Sendable (Double?) -> Void

    private struct Job {
        let continuation: CheckedContinuation<Data, Error>
        let progress: ProgressHandler
    }

    private final class CancellationToken: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var cancelled = false

        func setTask(_ task: URLSessionDownloadTask) {
            let shouldCancel = lock.withLock {
                self.task = task
                return cancelled
            }
            if shouldCancel { task.cancel() }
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
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 180
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func data(for request: URLRequest, progress: @escaping ProgressHandler) async throws -> Data {
        let cancellationToken = CancellationToken()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: request)
                cancellationToken.setTask(task)
                lock.withLock {
                    jobs[task.taskIdentifier] = Job(continuation: continuation, progress: progress)
                }
                progress(0)
                task.resume()
            }
        } onCancel: {
            cancellationToken.cancel()
        }
    }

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
    private static var baseRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Downloads", directoryHint: .isDirectory)
    }

    static var root: URL {
        var url = baseRoot
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    static func book(_ key: BookKey) -> URL {
        let url = root.appending(path: key.serverID.description).appending(path: key.remoteID, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func page(_ key: PageKey) -> URL { book(key.book).appending(path: String(format: "%06d.page", key.index)) }

    static func removeAll() throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: baseRoot.path) {
            try fileManager.removeItem(at: baseRoot)
        }
    }
}
