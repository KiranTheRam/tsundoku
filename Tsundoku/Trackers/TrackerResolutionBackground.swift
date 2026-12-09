import BackgroundTasks
import UIKit

@MainActor
protocol TrackerResolutionBackgroundExecuting: AnyObject {
    func begin(id: UUID, expiration: @escaping @MainActor () -> Void) async
    func update(id: UUID, activity: TrackerResolutionActivity)
    func finish(id: UUID, success: Bool)
}

/// Each user-started run gets its own exact registration. Continued-processing
/// handlers may be registered after launch; the plist permits this identifier family.
@MainActor
final class TrackerResolutionBackground: TrackerResolutionBackgroundExecuting {
    static let shared = TrackerResolutionBackground()
    static var identifierPrefix: String { (Bundle.main.bundleIdentifier ?? "com.kramji12.KomgaReader") + ".tracker-resolution." }

    enum ExecutionMode { case continuedProcessing, finiteBackgroundTime }
    private(set) var executionMode: ExecutionMode?
    private(set) var admissionFailure: String?
    private var runID: UUID?
    private var task: BGContinuedProcessingTask?
    private var fallback: UIBackgroundTaskIdentifier = .invalid
    private var ready: CheckedContinuation<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var expiration: (@MainActor () -> Void)?
    private var activity: TrackerResolutionActivity?

    func begin(id: UUID, expiration: @escaping @MainActor () -> Void) async {
        guard runID == nil else { return }
        runID = id
        admissionFailure = nil
        self.expiration = expiration
        await withCheckedContinuation { continuation in
            ready = continuation
            let identifier = Self.identifierPrefix + id.uuidString
            let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] delivered in
                Task { @MainActor in
                    guard let self, self.runID == id, let continued = delivered as? BGContinuedProcessingTask else {
                        delivered.setTaskCompleted(success: false)
                        return
                    }
                    self.deadline?.cancel()
                    self.deadline = nil
                    self.endFallback()
                    self.task = continued
                    continued.progress.totalUnitCount = 1
                    self.executionMode = .continuedProcessing
                    continued.expirationHandler = { [weak self] in
                        Task { @MainActor in self?.expire(id: id) }
                    }
                    if let activity = self.activity { self.update(id: id, activity: activity) }
                    self.resume()
                }
            }
            guard registered else { admissionFailure = "registration"; useFallback(id: id); return }
            Task { [weak self] in
                let failure = await Self.submit(identifier: identifier)
                guard let self, self.runID == id else {
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                    return
                }
                if let failure {
                    self.admissionFailure = failure
                    if self.ready != nil { self.useFallback(id: id) }
                } else if self.ready != nil {
                    self.deadline = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        guard let self, self.runID == id, self.ready != nil else { return }
                        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                        self.admissionFailure = "delivery timeout"
                        self.useFallback(id: id)
                    }
                }
            }
        }
    }

    private nonisolated static func submit(identifier: String) async -> String? {
        await Task.detached(priority: .utility) {
            let request = BGContinuedProcessingTaskRequest(identifier: identifier,
                title: "Resolving trackers", subtitle: "Preparing…")
            // Keep the operation responsive if continued processing is unavailable.
            request.strategy = .fail
            do {
                // The async API needs the iOS 27 SDK (Swift 6.4, Xcode 27). GitHub's
                // runners still build with Xcode 26, which uses the synchronous call.
                #if compiler(>=6.4)
                if #available(iOS 27.0, *) { try await BGTaskScheduler.shared.submitTaskRequest(request) }
                else { try BGTaskScheduler.shared.submit(request) }
                #else
                try BGTaskScheduler.shared.submit(request)
                #endif
                return nil
            } catch {
                let failure = error as NSError
                return "\(failure.domain):\(failure.code)"
            }
        }.value
    }

    func update(id: UUID, activity: TrackerResolutionActivity) {
        guard runID == id else { return }
        self.activity = activity
        guard let task else { return }
        task.progress.totalUnitCount = Int64(max(1, activity.total))
        task.progress.completedUnitCount = Int64(activity.processed)
        task.updateTitle("Resolving trackers", subtitle: activity.total == 0
            ? "Preparing…" : "\(activity.processed) of \(activity.total) series")
    }

    func finish(id: UUID, success: Bool) {
        guard runID == id else { return }
        deadline?.cancel()
        deadline = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifierPrefix + id.uuidString)
        task?.expirationHandler = nil
        if success, let task { task.progress.completedUnitCount = task.progress.totalUnitCount }
        task?.setTaskCompleted(success: success)
        task = nil
        endFallback()
        runID = nil
        executionMode = nil
        expiration = nil
        activity = nil
        resume()
    }

    private func useFallback(id: UUID) {
        guard runID == id else { return }
        executionMode = .finiteBackgroundTime
        fallback = UIApplication.shared.beginBackgroundTask(withName: "Resolve tracker tasks") { [weak self] in
            Task { @MainActor in self?.expire(id: id) }
        }
        resume()
    }

    private func expire(id: UUID) {
        guard runID == id else { return }
        let handler = expiration
        finish(id: id, success: false)
        handler?()
    }

    private func resume() { let continuation = ready; ready = nil; continuation?.resume() }
    private func endFallback() {
        if fallback != .invalid { UIApplication.shared.endBackgroundTask(fallback); fallback = .invalid }
    }
}
