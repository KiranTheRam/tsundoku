import Foundation
import Observation
import SwiftData
import UIKit

struct ProgressSyncNotice: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case syncing
        case succeeded
        case failed(String)
    }

    enum Operation: Equatable, Sendable {
        case progress(page: Int)
        case markRead(title: String)
        case markUnread(title: String)
    }

    let id = UUID()
    let state: State
    let operation: Operation
    let providerName: String

    init(state: State, page: Int, providerName: String) {
        self.state = state
        operation = .progress(page: page)
        self.providerName = providerName
    }

    init(state: State, operation: Operation, providerName: String) {
        self.state = state
        self.operation = operation
        self.providerName = providerName
    }

    static func bulkSubject(bookCount: Int) -> String {
        bookCount == 1 ? "1 book" : "\(bookCount) books"
    }
}

struct BulkReadStatusResult: Sendable {
    let succeeded: Bool
    let appliedBooks: [Book]
}

enum ProgressNoticePolicy: Equatable, Sendable {
    case silent
    case afterReaderExit
}

struct ManualProgressRetryActivity: Equatable {
    let serverID: ServerID
    let providerName: String
    let processed: Int
    let total: Int
}

struct ManualProgressRetryResult: Equatable {
    let serverID: ServerID
    let cleared: Int
    let remaining: Int
    let pausedUntil: Date?
}

@MainActor @Observable
final class ProgressCoordinator {
    private let container: ModelContainer
    private let mergePolicy = ProgressMergePolicy()
    @ObservationIgnored private var debounceTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var retryTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var noticeDismissTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundFlushTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var noticeCheckpoints: [String: ReadingCheckpoint] = [:]
    @ObservationIgnored private var suspendedBulkBookIDs: Set<String> = []
    @ObservationIgnored var onAcknowledged: ((ReadingCheckpoint) async -> Void)?
    @ObservationIgnored private var flushingBookIDs: Set<String> = []
    @ObservationIgnored private var manualRetryGeneration = UUID()
    private let manualRetryPause: @Sendable () async throws -> Void
    private(set) var manualRetryActivity: ManualProgressRetryActivity?
    private(set) var manualRetryResult: ManualProgressRetryResult?
    private(set) var syncProblemCount = 0
    private(set) var syncNotice: ProgressSyncNotice?

    init(modelContainer: ModelContainer,
         manualRetryPause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }) {
        container = modelContainer
        self.manualRetryPause = manualRetryPause
        refreshProblemCount()
    }

    func record(
        _ checkpoint: ReadingCheckpoint,
        client: ServerClient,
        immediate: Bool = false,
        noticePolicy: ProgressNoticePolicy = .silent
    ) {
        persist(checkpoint)
        if noticePolicy == .afterReaderExit {
            noticeCheckpoints[checkpoint.book.id] = checkpoint
        }
        retryTasks[checkpoint.book.id]?.cancel()
        retryTasks[checkpoint.book.id] = nil
        debounceTasks[checkpoint.book.id]?.cancel()
        debounceTasks[checkpoint.book.id] = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled else { return }
            await self?.flush(checkpoint, client: client)
        }
    }

    /// Persists a checkpoint while its content server is unavailable. The
    /// normal activation path retries this durable mutation after reconnecting.
    func recordOffline(_ checkpoint: ReadingCheckpoint) {
        persist(checkpoint)
        retryTasks[checkpoint.book.id]?.cancel()
        retryTasks[checkpoint.book.id] = nil
        debounceTasks[checkpoint.book.id]?.cancel()
        debounceTasks[checkpoint.book.id] = nil
    }

    func retryAll(client: ServerClient) async {
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
        for record in records {
            guard let checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload), checkpoint.book.serverID == client.profile.id else { continue }
            retryTasks[checkpoint.book.id]?.cancel()
            retryTasks[checkpoint.book.id] = nil
            await flush(checkpoint, client: client)
        }
    }

    /// Explicit Settings action: one batch at a time, one checkpoint at a
    /// time, with a pause between checkpoints. Reader-exit flushes stay immediate.
    func retryAllManually(client: ServerClient) async {
        guard manualRetryActivity == nil else { return }
        let generation = manualRetryGeneration
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>(
            sortBy: [SortDescriptor(\.nextAttemptAt), SortDescriptor(\.id)]))) ?? []
        let checkpoints = records.filter { $0.serverID == client.profile.id.description }
            .compactMap { try? JSONDecoder().decode(ReadingCheckpoint.self, from: $0.payload) }
        let ids = Set(checkpoints.map { $0.book.id })
        manualRetryResult = nil
        manualRetryActivity = .init(serverID: client.profile.id, providerName: client.providerName,
                                    processed: 0, total: checkpoints.count)
        defer {
            if generation == manualRetryGeneration {
                let remaining = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
                let scoped = remaining.filter { $0.serverID == client.profile.id.description }
                manualRetryResult = .init(serverID: client.profile.id,
                    cleared: ids.count - scoped.filter { ids.contains($0.id) }.count,
                    remaining: scoped.count, pausedUntil: rateLimitUntil(for: client.profile.id))
                manualRetryActivity = nil
                // Restore only the batch's remaining timers. Other servers and new
                // reading checkpoints retain their independently owned retries.
                for (index, record) in scoped.filter({ ids.contains($0.id) }).enumerated() {
                    if let checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload) {
                        scheduleRetry(checkpoint, client: client,
                            at: max(record.nextAttemptAt, Date().addingTimeInterval(Double(index + 1))))
                    }
                }
            }
        }
        guard rateLimitUntil(for: client.profile.id) == nil else { return }
        for checkpoint in checkpoints {
            retryTasks[checkpoint.book.id]?.cancel()
            retryTasks[checkpoint.book.id] = nil
        }
        for (index, captured) in checkpoints.enumerated() {
            guard generation == manualRetryGeneration, !Task.isCancelled, rateLimitUntil(for: client.profile.id) == nil else { break }
            if index > 0 {
                do { try await manualRetryPause() } catch { break }
            }
            guard generation == manualRetryGeneration, !Task.isCancelled, rateLimitUntil(for: client.profile.id) == nil else { break }
            if let current = pendingCheckpoint(for: captured.book) {
                await flush(current, client: client)
            }
            guard generation == manualRetryGeneration else { break }
            manualRetryActivity = .init(serverID: client.profile.id, providerName: client.providerName,
                                        processed: index + 1, total: checkpoints.count)
        }
    }

    func rateLimitUntil(for serverID: ServerID, now: Date = .now) -> Date? {
        let id = serverID.description
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>(predicate: #Predicate {
            $0.serverID == id
        }))) ?? []
        return records.compactMap(\.rateLimitedUntil).filter { $0 > now }.max()
    }

    /// Restores durable retry timers without bypassing the persisted backoff.
    /// Reader-exit flushes use `retryAll(client:)` for immediate attempts.
    /// Settings retries are paced by `retryAllManually(client:)`. Both respect
    /// a persisted content-server cooldown.
    func retryPending(client: ServerClient, now: Date = .now) async {
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
        for record in records {
            guard let checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload),
                  checkpoint.book.serverID == client.profile.id else { continue }
            if record.nextAttemptAt <= now {
                await flush(checkpoint, client: client)
            } else {
                scheduleRetry(checkpoint, client: client, at: record.nextAttemptAt)
            }
        }
    }

    func intentionalRewind(book: Book, toOneBasedPage page: Int, client: ServerClient) {
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: max(0, page - 1), intentionalRegression: true)
        record(checkpoint, client: client, immediate: true)
    }

    @discardableResult
    func setReadStatus(book: Book, read: Bool, client: ServerClient) async -> Bool {
        let operation: ProgressSyncNotice.Operation = read
            ? .markRead(title: book.displayTitle)
            : .markUnread(title: book.displayTitle)
        cancelPendingProgress(for: book.key)
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        do {
            if read {
                try await client.markRead(book: book)
                let checkpoint = ReadingCheckpoint(
                    book: book,
                    zeroBasedPage: max(0, book.pageCount - 1),
                    completed: true
                )
                saveResumeCheckpoint(checkpoint, replacing: true)
                try? container.mainContext.save()
                await onAcknowledged?(checkpoint)
            } else {
                try await client.markUnread(book: book)
                rememberRemoteProgress(RemoteProgress(position: nil, completed: false, modifiedAt: .now, epubLocator: nil), for: book)
            }
            showNotice(.init(state: .succeeded, operation: operation, providerName: client.providerName), dismissAfter: .seconds(3.5))
            return true
        } catch {
            guard ProgressSyncFailurePolicy.shouldReport(error) else { return false }
            showNotice(.init(state: .failed(error.localizedDescription), operation: operation, providerName: client.providerName), dismissAfter: .seconds(6))
            return false
        }
    }

    /// Marks several books with one toast. Each provider-confirmed subset is
    /// saved before the next request; untouched pending checkpoints remain
    /// durable if a later request fails. The caller reloads the series to
    /// synchronize linked trackers from the provider's complete state.
    @discardableResult
    func setReadStatus(books: [Book], read: Bool, client: ServerClient) async -> BulkReadStatusResult {
        guard !books.isEmpty else { return BulkReadStatusResult(succeeded: true, appliedBooks: []) }
        let subject = ProgressSyncNotice.bulkSubject(bookCount: books.count)
        let operation: ProgressSyncNotice.Operation = read
            ? .markRead(title: subject)
            : .markUnread(title: subject)
        let selectedIDs = Set(books.map(\.id))
        for book in books {
            suspendedBulkBookIDs.insert(book.id)
            suspendPendingProgress(for: book.key)
        }
        defer {
            suspendedBulkBookIDs.subtract(selectedIDs)
            for book in books { resumePendingProgress(for: book.key, client: client) }
        }
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        var appliedBooks: [Book] = []
        do {
            try await client.setReadStatus(books: books, read: read) { confirmed in
                for book in confirmed {
                    self.cancelPendingProgress(for: book.key)
                    if read {
                        self.saveResumeCheckpoint(
                            ReadingCheckpoint(book: book, zeroBasedPage: max(0, book.pageCount - 1), completed: true),
                            replacing: true
                        )
                    } else {
                        self.rememberRemoteProgress(
                            RemoteProgress(position: nil, completed: false, modifiedAt: .now, epubLocator: nil),
                            for: book
                        )
                    }
                    appliedBooks.append(book)
                }
                try? self.container.mainContext.save()
            }
            showNotice(.init(state: .succeeded, operation: operation, providerName: client.providerName), dismissAfter: .seconds(3.5))
            return BulkReadStatusResult(succeeded: true, appliedBooks: appliedBooks)
        } catch {
            guard ProgressSyncFailurePolicy.shouldReport(error) else {
                return BulkReadStatusResult(succeeded: false, appliedBooks: appliedBooks)
            }
            let message = appliedBooks.isEmpty
                ? error.localizedDescription
                : "\(appliedBooks.count) of \(books.count) books updated. \(error.localizedDescription)"
            showNotice(
                .init(state: .failed(message), operation: operation, providerName: client.providerName),
                dismissAfter: .seconds(6)
            )
            return BulkReadStatusResult(succeeded: false, appliedBooks: appliedBooks)
        }
    }

    @discardableResult
    func setReadStatus(series: Series, read: Bool, client: ServerClient) async -> Bool {
        let operation: ProgressSyncNotice.Operation = read
            ? .markRead(title: series.title)
            : .markUnread(title: series.title)
        cancelPendingProgress(for: series.key)
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        do {
            try await client.setReadStatus(series: series, read: read)
            rememberSeriesStatus(series, read: read)
            showNotice(
                .init(state: .succeeded, operation: operation, providerName: client.providerName),
                dismissAfter: .seconds(3.5)
            )
            return true
        } catch {
            guard ProgressSyncFailurePolicy.shouldReport(error) else { return false }
            showNotice(
                .init(
                    state: .failed(error.localizedDescription),
                    operation: operation,
                    providerName: client.providerName
                ),
                dismissAfter: .seconds(6)
            )
            return false
        }
    }

    func pendingCheckpoint(for book: BookKey) -> ReadingCheckpoint? {
        let id = book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload)
    }

    func savedCheckpoint(for book: BookKey) -> ReadingCheckpoint? {
        let id = book.id
        let descriptor = FetchDescriptor<ResumeCheckpointRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload)
    }

    /// A live unread response is authoritative too; nil position is not a failed fetch.
    func resumeLocation(book: Book, remote: RemoteProgress?, history: HistoryRecord?) -> ReaderResumeLocation {
        let pending = pendingCheckpoint(for: book.key)
        if let remote { rememberRemoteProgress(remote, for: book) }
        return ReaderResumeLocation.resolve(
            remote: remote, pending: pending, saved: savedCheckpoint(for: book.key),
            historyPage: history?.page, historyDate: history?.readAt
        )
    }

    func rememberRemoteProgress(_ remote: RemoteProgress, for book: Book) {
        if let pending = pendingCheckpoint(for: book.key),
           ReaderResumeLocation.pendingWins(pending, over: remote) { return }
        var checkpoint = ReadingCheckpoint(
            book: book, zeroBasedPage: max(0, (remote.position ?? 1) - 1),
            observedAt: .now, epubLocator: remote.position == nil ? nil : remote.epubLocator
        )
        checkpoint.completed = remote.completed
        saveResumeCheckpoint(checkpoint, replacing: true)
        try? container.mainContext.save()
    }

    private func saveResumeCheckpoint(_ checkpoint: ReadingCheckpoint, replacing: Bool = false) {
        let id = checkpoint.book.id
        let descriptor = FetchDescriptor<ResumeCheckpointRecord>(predicate: #Predicate { $0.id == id })
        if let record = try? container.mainContext.fetch(descriptor).first {
            if !replacing, let prior = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload),
               prior.observedAt > checkpoint.observedAt { return }
            record.payload = (try? JSONEncoder().encode(checkpoint)) ?? record.payload
            record.seriesID = checkpoint.remoteContext?.seriesID ?? record.seriesID
        } else {
            container.mainContext.insert(ResumeCheckpointRecord(checkpoint: checkpoint))
        }
    }

    private func rememberSeriesStatus(_ series: Series, read: Bool) {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let records = (try? container.mainContext.fetch(FetchDescriptor<ResumeCheckpointRecord>(
            predicate: #Predicate { $0.serverID == serverID && $0.seriesID == seriesID }
        ))) ?? []
        for record in records {
            guard var checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload) else { continue }
            checkpoint.page = read ? max(1, checkpoint.pageCount) : 1
            checkpoint.completed = read
            checkpoint.epubLocator = nil
            checkpoint.observedAt = .now
            saveResumeCheckpoint(checkpoint, replacing: true)
        }
        try? container.mainContext.save()
    }

    func localResumeLocation(book: Book, history: HistoryRecord?) -> ReaderResumeLocation? {
        let pending = pendingCheckpoint(for: book.key)
        let saved = savedCheckpoint(for: book.key)
        guard pending != nil || saved != nil || history != nil else { return nil }
        return ReaderResumeLocation.resolve(
            remote: nil,
            pending: pending,
            saved: saved,
            historyPage: history?.page,
            historyDate: history?.readAt
        )
    }

    /// Accepts the provider's checkpoint as authoritative and prevents an
    /// older device-local mutation from overwriting the user's choice later.
    func acceptProviderProgress(_ remote: RemoteProgress?, for book: Book) {
        cancelPendingProgress(for: book.key)
        if let remote { rememberRemoteProgress(remote, for: book) }
        try? container.mainContext.save()
    }

    /// Persists an explicit choice from the progress comparison. The force-write
    /// marker bypasses timestamp arbitration, while the merge policy still
    /// chooses the correct forward, regression, or completion provider call.
    func recordExplicitSelection(
        book: Book,
        oneBasedPage: Int,
        pageCount: Int,
        client: ServerClient?
    ) {
        cancelPendingProgress(for: book.key)
        let checkpoint = ReadingCheckpoint(
            book: book,
            zeroBasedPage: max(0, oneBasedPage - 1),
            pageCount: pageCount,
            forceWrite: true
        )
        if let client {
            record(checkpoint, client: client, immediate: true, noticePolicy: .silent)
        } else {
            recordOffline(checkpoint)
        }
    }

    /// Gives the final checkpoint a finite iOS background-execution window.
    /// The pending SwiftData record remains durable if the request cannot finish.
    func beginBackgroundFlush(client: ServerClient) {
        guard backgroundFlushTask == nil else { return }
        backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(withName: "Tsundoku read progress") { [weak self] in
            Task { @MainActor in self?.finishBackgroundFlush(cancel: true) }
        }
        backgroundFlushTask = Task { [weak self] in
            guard let self else { return }
            await self.flushAllImmediately(client: client)
            self.finishBackgroundFlush(cancel: false)
        }
    }

    func flushAllImmediately(client: ServerClient) async {
        debounceTasks.values.forEach { $0.cancel() }
        debounceTasks.removeAll()
        await retryAll(client: client)
    }

    func prepareForDeviceReset() {
        manualRetryGeneration = UUID()
        debounceTasks.values.forEach { $0.cancel() }
        retryTasks.values.forEach { $0.cancel() }
        debounceTasks.removeAll()
        retryTasks.removeAll()
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        noticeCheckpoints.removeAll()
        syncNotice = nil
        finishBackgroundFlush(cancel: true)
        syncProblemCount = 0
        manualRetryActivity = nil
        manualRetryResult = nil
    }

    private func persist(_ checkpoint: ReadingCheckpoint) {
        let context = container.mainContext
        let id = checkpoint.book.id
        let cooldown = rateLimitUntil(for: checkpoint.book.serverID)
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try? context.fetch(descriptor).first {
            if let prior = try? JSONDecoder().decode(ReadingCheckpoint.self, from: existing.payload), prior.observedAt > checkpoint.observedAt {
                return
            }
            existing.payload = (try? JSONEncoder().encode(checkpoint)) ?? existing.payload
            existing.attempts = 0
            existing.nextAttemptAt = cooldown ?? .now
            existing.rateLimitedUntil = cooldown
            existing.lastError = nil
        } else {
            let record = PendingProgressRecord(checkpoint: checkpoint)
            record.rateLimitedUntil = cooldown
            record.nextAttemptAt = cooldown ?? .now
            context.insert(record)
        }
        saveResumeCheckpoint(checkpoint)
        try? context.save()
        refreshProblemCount()
    }

    private func suspendPendingProgress(for book: BookKey) {
        debounceTasks[book.id]?.cancel()
        debounceTasks[book.id] = nil
        retryTasks[book.id]?.cancel()
        retryTasks[book.id] = nil
        noticeCheckpoints[book.id] = nil
    }

    private func resumePendingProgress(for book: BookKey, client: ServerClient) {
        let id = book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first,
              let checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload) else { return }
        // Give the failed manual operation time to finish presenting its result
        // before retrying the older durable reading checkpoint.
        scheduleRetry(checkpoint, client: client, at: max(record.nextAttemptAt, .now.addingTimeInterval(5)))
    }

    private func cancelPendingProgress(for book: BookKey) {
        suspendPendingProgress(for: book)
        let context = container.mainContext
        let id = book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        if let record = try? context.fetch(descriptor).first {
            context.delete(record)
            try? context.save()
        }
        refreshProblemCount()
    }

    private func cancelPendingProgress(for series: SeriesKey) {
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
        let checkpoints = records.compactMap {
            try? JSONDecoder().decode(ReadingCheckpoint.self, from: $0.payload)
        }
        for checkpoint in checkpoints where
            checkpoint.book.serverID == series.serverID &&
            checkpoint.remoteContext?.seriesID == series.remoteID {
            cancelPendingProgress(for: checkpoint.book)
        }
    }

    private func flush(_ checkpoint: ReadingCheckpoint, client: ServerClient) async {
        guard !flushingBookIDs.contains(checkpoint.book.id) else {
            scheduleRetry(checkpoint, client: client, at: Date().addingTimeInterval(1))
            return
        }
        if let until = rateLimitUntil(for: checkpoint.book.serverID) {
            let id = checkpoint.book.id
            let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
            let recordedDate = (try? container.mainContext.fetch(descriptor).first)?.nextAttemptAt ?? until
            scheduleRetry(checkpoint, client: client, at: max(until, recordedDate))
            return
        }
        flushingBookIDs.insert(checkpoint.book.id)
        defer { flushingBookIDs.remove(checkpoint.book.id) }
        do {
            guard isCurrent(checkpoint), !suspendedBulkBookIDs.contains(checkpoint.book.id) else { return }
            if shouldShowNotice(for: checkpoint) {
                showNotice(.init(state: .syncing, page: checkpoint.page, providerName: client.providerName))
            }
            let book = resolvedBook(for: checkpoint)
            let remote = try await client.remoteProgress(for: book)
            guard isCurrent(checkpoint), !suspendedBulkBookIDs.contains(checkpoint.book.id) else { return }
            let resolution = mergePolicy.resolve(
                local: checkpoint,
                remotePage: remote.position,
                remoteCompleted: remote.completed,
                remoteObservedAt: remote.modifiedAt,
                remoteEPUBLocator: remote.epubLocator
            )
            switch resolution {
            case .keepRemote:
                break
            case .pushLocal:
                try await client.markProgress(book: book, position: checkpoint.page, locator: checkpoint.epubLocator)
            case .pushCompletion:
                try await client.markProgress(book: book, position: checkpoint.page, completed: true, locator: checkpoint.epubLocator)
            case .pushRegression:
                if client.capabilities.regressionRequiresReset {
                    try await client.markUnread(book: book)
                    if checkpoint.page > 1 {
                        try await client.markProgress(book: book, position: checkpoint.page, locator: checkpoint.epubLocator)
                    }
                } else {
                    try await client.markProgress(book: book, position: checkpoint.page, locator: checkpoint.epubLocator)
                }
            }
            guard isCurrent(checkpoint) else { return }
            retryTasks[checkpoint.book.id]?.cancel()
            retryTasks[checkpoint.book.id] = nil
            if resolution == .keepRemote, !ReaderResumeLocation.pendingWins(checkpoint, over: remote) {
                rememberRemoteProgress(remote, for: book)
            } else {
                // Also retain pending mutations restored from builds that did
                // not yet have the independent resume store.
                saveResumeCheckpoint(checkpoint)
            }
            deleteRecord(matching: checkpoint)
            // Tracker updates are downstream of an acknowledged local write.
            // A newer server checkpoint merely resolves the queue and must not
            // publish the superseded local checkpoint to a tracker.
            if resolution != .keepRemote { await onAcknowledged?(checkpoint) }
            if consumeNoticeRequest(for: checkpoint) {
                showNotice(.init(state: .succeeded, page: checkpoint.page, providerName: client.providerName), dismissAfter: .seconds(3.5))
            }
        } catch {
            // An immediate background flush deliberately cancels the pending
            // debounce and retries the same durable checkpoint. Cancellation is
            // coordination, not a content-server failure, and must never flash an error
            // before the replacement request succeeds.
            guard ProgressSyncFailurePolicy.shouldReport(error) else { return }
            if let limit = error as? ContentServerRateLimitError {
                pauseServerRetries(serverID: checkpoint.book.serverID.description, limit: limit)
            }
            if isCurrent(checkpoint) {
                if let nextAttemptAt = updateFailure(id: checkpoint.book.id, error: error) {
                    scheduleRetry(checkpoint, client: client, at: nextAttemptAt)
                }
                if consumeNoticeRequest(for: checkpoint) {
                    showNotice(.init(state: .failed(error.localizedDescription), page: checkpoint.page, providerName: client.providerName), dismissAfter: .seconds(6))
                }
            }
        }
    }

    private func shouldShowNotice(for checkpoint: ReadingCheckpoint) -> Bool {
        noticeCheckpoints[checkpoint.book.id] == checkpoint
    }

    private func resolvedBook(for checkpoint: ReadingCheckpoint) -> Book {
        let id = checkpoint.book.id
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.id == id })
        if let record = try? container.mainContext.fetch(descriptor).first,
           let value = try? JSONDecoder().decode(Book.self, from: record.payload) {
            return value
        }
        let context = checkpoint.remoteContext ?? RemoteBookContext(
            seriesID: "",
            chapterID: checkpoint.book.remoteID
        )
        return Book(
            key: checkpoint.book,
            seriesKey: SeriesKey(serverID: checkpoint.book.serverID, remoteID: context.seriesID),
            title: "Book \(checkpoint.book.remoteID)",
            number: "",
            numberSort: 0,
            sizeBytes: 0,
            fileHash: "",
            mediaType: "application/octet-stream",
            pageCount: checkpoint.pageCount,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: checkpoint.epubLocator == nil ? .images : .epub,
            remoteContext: context
        )
    }

    private func consumeNoticeRequest(for checkpoint: ReadingCheckpoint) -> Bool {
        guard shouldShowNotice(for: checkpoint) else { return false }
        noticeCheckpoints[checkpoint.book.id] = nil
        return true
    }

    private func showNotice(_ notice: ProgressSyncNotice, dismissAfter duration: Duration? = nil) {
        noticeDismissTask?.cancel()
        syncNotice = notice
        guard let duration else { return }
        noticeDismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.syncNotice?.id == notice.id else { return }
            self?.syncNotice = nil
        }
    }

    private func finishBackgroundFlush(cancel: Bool) {
        if cancel { backgroundFlushTask?.cancel() }
        backgroundFlushTask = nil
        if backgroundTaskIdentifier != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
            backgroundTaskIdentifier = .invalid
        }
    }

    private func isCurrent(_ checkpoint: ReadingCheckpoint) -> Bool {
        let id = checkpoint.book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first,
              let current = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload) else { return false }
        return current == checkpoint
    }

    private func deleteRecord(matching checkpoint: ReadingCheckpoint) {
        let context = container.mainContext
        let id = checkpoint.book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        if let record = try? context.fetch(descriptor).first,
           let current = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload),
           current == checkpoint {
            context.delete(record)
        }
        try? context.save()
        refreshProblemCount()
    }

    private func updateFailure(id: String, error: Error) -> Date? {
        let context = container.mainContext
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        if let record = try? context.fetch(descriptor).first {
            record.attempts += 1
            record.lastError = error.localizedDescription
            let seconds = ProgressRetryPolicy.delay(attempts: record.attempts)
            record.nextAttemptAt = Date().addingTimeInterval(seconds)
            if let limit = error as? ContentServerRateLimitError {
                record.nextAttemptAt = max(record.nextAttemptAt, limit.retryAt)
            }
            try? context.save()
            refreshProblemCount()
            return record.nextAttemptAt
        }
        refreshProblemCount()
        return nil
    }

    private func pauseServerRetries(serverID: String, limit: ContentServerRateLimitError) {
        let context = container.mainContext
        let pending = (try? context.fetch(FetchDescriptor<PendingProgressRecord>(predicate: #Predicate {
            $0.serverID == serverID
        }, sortBy: [SortDescriptor(\.id)]))) ?? []
        for (index, item) in pending.enumerated() {
            item.rateLimitedUntil = max(item.rateLimitedUntil ?? .distantPast, limit.retryAt)
            item.nextAttemptAt = max(item.nextAttemptAt, limit.retryAt.addingTimeInterval(Double(index)))
            item.lastError = limit.localizedDescription
        }
        try? context.save()
        refreshProblemCount()
    }

    private func scheduleRetry(_ checkpoint: ReadingCheckpoint, client: ServerClient, at date: Date) {
        let id = checkpoint.book.id
        retryTasks[id]?.cancel()
        retryTasks[id] = Task { [weak self] in
            let delay = max(0, date.timeIntervalSinceNow)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            await self?.flush(checkpoint, client: client)
        }
    }

    private func refreshProblemCount() {
        syncProblemCount = ((try? container.mainContext.fetchCount(FetchDescriptor<PendingProgressRecord>())) ?? 0)
    }
}

enum ProgressRetryPolicy {
    static func delay(attempts: Int) -> TimeInterval {
        min(pow(2, Double(max(0, attempts))) * 5, 3_600)
    }
}

enum ProgressSyncFailurePolicy {
    static func shouldReport(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let urlError = error as? URLError, urlError.code == .cancelled { return false }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return false }
        return true
    }
}
