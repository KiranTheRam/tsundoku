import Foundation
import Observation
import SwiftData
import UIKit

struct ProgressSyncNotice: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case syncing
        case succeeded
        case savedOnDevice
        case keptServerPosition
        case positionUnchanged
        case saveFailed(String)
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

enum ReaderCheckpointEvent: Equatable {
    case reading
    case appSwitch
    case bookTransition
    case readerExit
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
    @ObservationIgnored private var backgroundFlushTasks: [ServerID: Task<Void, Never>] = [:]
    @ObservationIgnored private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var noticeCheckpoints: [String: ReadingCheckpoint] = [:]
    @ObservationIgnored private var manualBooks: Set<BookKey> = []
    @ObservationIgnored private var manualSeries: SeriesKey?
    @ObservationIgnored private var manualWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var onAcknowledged: ((ReadingCheckpoint) async -> Void)?
    @ObservationIgnored private var flushingCheckpoints: [String: ReadingCheckpoint] = [:]
    @ObservationIgnored private var flushWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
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
        client: ServerClient?,
        immediate: Bool = false,
        noticePolicy: ProgressNoticePolicy = .silent
    ) {
        do {
            guard try persist(checkpoint) else { return }
        } catch {
            if noticePolicy == .afterReaderExit {
                showNotice(.init(state: .saveFailed(error.localizedDescription), page: checkpoint.page,
                                 providerName: client?.providerName ?? ""), dismissAfter: .seconds(6))
            }
            return
        }
        noticeCheckpoints[checkpoint.book.id] = noticePolicy == .afterReaderExit && client != nil ? checkpoint : nil
        retryTasks[checkpoint.book.id]?.cancel()
        retryTasks[checkpoint.book.id] = nil
        debounceTasks[checkpoint.book.id]?.cancel()
        guard let client else {
            debounceTasks[checkpoint.book.id] = nil
            if noticePolicy == .afterReaderExit {
                showNotice(.init(state: .savedOnDevice, page: checkpoint.page, providerName: ""), dismissAfter: .seconds(3.5))
            }
            return
        }
        debounceTasks[checkpoint.book.id] = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled, let self else { return }
            self.debounceTasks[checkpoint.book.id] = nil
            await self.flush(checkpoint, client: client)
        }
    }

    /// Persists a checkpoint while its content server is unavailable. The
    /// normal activation path retries this durable mutation after reconnecting.
    func recordOffline(_ checkpoint: ReadingCheckpoint) {
        record(checkpoint, client: nil)
    }

    func saveReaderCheckpoint(
        _ position: ReadingCheckpoint, client: ServerClient?, event: ReaderCheckpointEvent,
        preserveSettledLocator: Bool = false
    ) {
        var checkpoint = position
        // Close and chapter changes can flush a position that was already
        // observed. They must not make that position newer than another
        // device's intervening reading.
        if event == .readerExit || event == .bookTransition {
            let pending = pendingCheckpoint(for: position.book)
            if let previous = pending ?? savedCheckpoint(for: position.book),
               previous.page == position.page, previous.completed == position.completed,
               preserveSettledLocator || previous.epubLocator?.nilIfEmpty == position.epubLocator?.nilIfEmpty {
                checkpoint.observedAt = previous.observedAt
                checkpoint.epubLocator = previous.epubLocator
                checkpoint.forceWrite = pending?.forceWrite
                checkpoint.intentionalRegression = pending?.intentionalRegression ?? false
                checkpoint.providerAcknowledgedAt = previous.providerAcknowledgedAt
            }
        }
        record(
            checkpoint, client: client,
            immediate: checkpoint.completed || event != .reading,
            noticePolicy: event == .readerExit ? .afterReaderExit : .silent
        )
        if let client, event == .appSwitch || event == .readerExit {
            beginBackgroundFlush(client: client)
        }
    }

    /// Close and book transitions may follow a restore or an already settled
    /// position. Flush pending work without turning either into a new read.
    func finishReaderCheckpoint(book: Book, page: Int, client: ServerClient?, event: ReaderCheckpointEvent) {
        if let pending = pendingCheckpoint(for: book.key) {
            saveReaderCheckpoint(pending, client: client, event: event)
            return
        }
        guard event == .readerExit else { return }
        let saved = savedCheckpoint(for: book.key)
        guard let client, rateLimitUntil(for: book.key.serverID) == nil else {
            showNotice(.init(state: saved == nil ? .positionUnchanged : .savedOnDevice,
                             page: page, providerName: client?.providerName ?? ""), dismissAfter: .seconds(3.5))
            return
        }

        let notice = ProgressSyncNotice(state: .syncing, page: page, providerName: client.providerName)
        showNotice(notice)
        Task { [weak self] in
            let remote = try? await client.remoteProgress(for: book)
            guard let self, self.syncNotice?.id == notice.id else { return }
            var state: ProgressSyncNotice.State = saved == nil ? .positionUnchanged : .savedOnDevice
            var resultPage = page
            if let remote, self.pendingCheckpoint(for: book.key) == nil,
               saved.map({ KavitaEPUBProgressPolicy.retainsLocalLocator($0, for: book, over: remote) }) != true {
                resultPage = remote.position ?? 1
                let differs = resultPage != page || saved.map {
                    $0.completed != remote.completed
                        || $0.epubLocator?.nilIfEmpty != remote.epubLocator?.nilIfEmpty
                } == true
                state = differs ? .keptServerPosition : (remote.position == nil ? .positionUnchanged : .succeeded)
                self.rememberRemoteProgress(remote, for: book)
            }
            self.showNotice(.init(state: state, page: resultPage, providerName: client.providerName),
                            dismissAfter: .seconds(3.5))
        }
    }

    func retryAll(client: ServerClient) async {
        let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
        let books = records.compactMap { try? JSONDecoder().decode(ReadingCheckpoint.self, from: $0.payload).book }
            .filter { $0.serverID == client.profile.id }
        for book in books {
            guard !Task.isCancelled else { return }
            guard let checkpoint = pendingCheckpoint(for: book) else { continue }
            debounceTasks[book.id]?.cancel()
            debounceTasks[book.id] = nil
            retryTasks[book.id]?.cancel()
            retryTasks[book.id] = nil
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
        let started = Date()
        await beginManualUpdate(books: [book.key])
        defer { endManualUpdate(client: client) }
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        do {
            if read {
                try await client.markRead(book: book)
                cancelOlderProgress(for: book.key, through: started)
                let checkpoint = ReadingCheckpoint(
                    book: book,
                    zeroBasedPage: max(0, book.pageCount - 1),
                    completed: true
                )
                if pendingCheckpoint(for: book.key) == nil { saveResumeCheckpoint(checkpoint, replacing: true) }
                try? container.mainContext.save()
                await onAcknowledged?(checkpoint)
            } else {
                try await client.markUnread(book: book)
                cancelOlderProgress(for: book.key, through: started)
                if pendingCheckpoint(for: book.key) == nil {
                    rememberRemoteProgress(RemoteProgress(position: nil, completed: false, modifiedAt: .now, epubLocator: nil), for: book)
                }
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
        let started = Date()
        await beginManualUpdate(books: Set(books.map(\.key)))
        defer { endManualUpdate(client: client) }
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        var appliedBooks: [Book] = []
        do {
            try await client.setReadStatus(books: books, read: read) { confirmed in
                for book in confirmed {
                    self.cancelOlderProgress(for: book.key, through: started)
                    appliedBooks.append(book)
                    guard self.pendingCheckpoint(for: book.key) == nil else { continue }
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
        let started = Date()
        await beginManualUpdate(books: [], series: series.key)
        defer { endManualUpdate(client: client) }
        showNotice(.init(state: .syncing, operation: operation, providerName: client.providerName))
        do {
            try await client.setReadStatus(series: series, read: read)
            for key in manualBooks { cancelOlderProgress(for: key, through: started) }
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
        guard let record = pendingRecord(for: book) else { return nil }
        return try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload)
    }

    private func pendingRecord(for book: BookKey) -> PendingProgressRecord? {
        let id = book.id
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        return try? container.mainContext.fetch(descriptor).first
    }

    private func isSupersededWrite(_ remote: RemoteProgress, for book: BookKey) -> Bool {
        guard let payload = pendingRecord(for: book)?.supersededWritePayload,
              let write = try? JSONDecoder().decode(SupersededProgressWrite.self, from: payload) else { return false }
        return write.matches(remote)
    }

    func savedCheckpoint(for book: BookKey) -> ReadingCheckpoint? {
        let id = book.id
        let descriptor = FetchDescriptor<ResumeCheckpointRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? container.mainContext.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload)
    }

    func resumeLocation(
        book: Book, remote: RemoteProgress?, history: HistoryRecord?, offlineFallbackPage: Int? = nil
    ) -> ReaderResumeLocation {
        let pending = pendingCheckpoint(for: book.key)
        let saved = savedCheckpoint(for: book.key)
        if let remote, let local = pending ?? saved,
           KavitaEPUBProgressPolicy.retainsLocalLocator(local, for: book, over: remote) {
            return ReaderResumeLocation(page: local.page, locator: local.epubLocator)
        }
        let superseded = remote.map { isSupersededWrite($0, for: book.key) } ?? false
        let location = ReaderResumeLocation.resolve(
            remote: remote, pending: pending, saved: saved,
            historyPage: history?.page, historyDate: history?.readAt, supersededWrite: superseded,
            offlineFallbackPage: offlineFallbackPage
        )
        if let remote { rememberRemoteProgress(remote, for: book) }
        return location
    }

    func rememberRemoteProgress(_ remote: RemoteProgress, for book: Book) {
        if let pending = pendingCheckpoint(for: book.key), ProgressMergePolicy.pendingTakesPrecedence(
            pending, over: remote.modifiedAt, supersededWrite: isSupersededWrite(remote, for: book.key)
        ) { return }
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
            guard pendingCheckpoint(for: checkpoint.book) == nil else { continue }
            checkpoint.page = read ? max(1, checkpoint.pageCount) : 1
            checkpoint.completed = read
            checkpoint.epubLocator = nil
            checkpoint.observedAt = .now
            saveResumeCheckpoint(checkpoint, replacing: true)
        }
        try? container.mainContext.save()
    }

    func ambiguousResumeConflict(
        book: Book, remote: RemoteProgress, history: HistoryRecord?, providerName: String, pageCount: Int
    ) -> ReaderProgressConflict? {
        // The live unread and completed states are authoritative. A confirmed
        // local reading event can also be ordered against a provider response.
        // Ask only when an undated in-progress server position disagrees with
        // a legacy retained position and there is no pending reading event.
        guard remote.position != nil, !remote.completed, remote.modifiedAt == nil,
              pendingCheckpoint(for: book.key) == nil else { return nil }
        let saved = savedCheckpoint(for: book.key)
        guard saved != nil || history != nil else { return nil }
        let local = ReaderResumeLocation.resolve(
            remote: nil, pending: nil, saved: saved, historyPage: history?.page, historyDate: history?.readAt
        )
        return ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: local.page, sourceOneBasedPage: remote.position,
            sourceCompleted: remote.completed, sourceOrigin: .provider(providerName), pageCount: pageCount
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
        record(checkpoint, client: client, immediate: true)
    }

    /// Gives pending reader checkpoints a finite iOS background-execution window.
    /// The pending SwiftData record remains durable if the request cannot finish.
    func beginBackgroundFlush(client: ServerClient) {
        let serverID = client.profile.id
        guard backgroundFlushTasks[serverID] == nil else { return }
        if backgroundFlushTasks.isEmpty {
            backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(withName: "Tsundoku read progress") { [weak self] in
                Task { @MainActor in self?.finishBackgroundFlush(cancel: true) }
            }
        }
        backgroundFlushTasks[serverID] = Task { [weak self] in
            guard let self else { return }
            await self.flushAllImmediately(client: client)
            guard !Task.isCancelled else { return }
            self.backgroundFlushTasks.removeValue(forKey: serverID)
            if self.backgroundFlushTasks.isEmpty { self.finishBackgroundFlush(cancel: false) }
        }
    }

    func flushAllImmediately(client: ServerClient) async {
        await retryAll(client: client)
    }

    func resumeAfterBackground(client: ServerClient) {
        guard backgroundFlushTasks[client.profile.id] == nil, syncProblemCount > 0 else { return }
        Task { await retryPending(client: client) }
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

    private func persist(_ checkpoint: ReadingCheckpoint) throws -> Bool {
        let context = container.mainContext
        let id = checkpoint.book.id
        let cooldown = rateLimitUntil(for: checkpoint.book.serverID)
        let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try? context.fetch(descriptor).first {
            if let prior = try? JSONDecoder().decode(ReadingCheckpoint.self, from: existing.payload), prior.observedAt > checkpoint.observedAt {
                return false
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
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        refreshProblemCount()
        return true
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

    private func cancelOlderProgress(for book: BookKey, through date: Date) {
        guard let pending = pendingCheckpoint(for: book), pending.observedAt <= date else { return }
        cancelPendingProgress(for: book)
    }

    private func isSuspended(_ checkpoint: ReadingCheckpoint) -> Bool {
        if manualBooks.contains(checkpoint.book) { return true }
        guard let manualSeries, checkpoint.book.serverID == manualSeries.serverID,
              checkpoint.remoteContext?.seriesID == manualSeries.remoteID else { return false }
        manualBooks.insert(checkpoint.book)
        return true
    }

    // Serialize manual decisions. Stop timers first, then let already-sent
    // writes finish before asking Kavita to change the same books.
    private func beginManualUpdate(books: Set<BookKey>, series: SeriesKey? = nil) async {
        while !manualBooks.isEmpty || manualSeries != nil {
            await withCheckedContinuation { manualWaiters.append($0) }
        }
        manualBooks = books
        manualSeries = series
        if series != nil {
            let records = (try? container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())) ?? []
            for record in records {
                if let checkpoint = try? JSONDecoder().decode(ReadingCheckpoint.self, from: record.payload) {
                    _ = isSuspended(checkpoint)
                }
            }
            for checkpoint in flushingCheckpoints.values { _ = isSuspended(checkpoint) }
        }
        for key in manualBooks { suspendPendingProgress(for: key) }
        for key in manualBooks {
            while flushingCheckpoints[key.id] != nil {
                await withCheckedContinuation { flushWaiters[key.id, default: []].append($0) }
            }
        }
    }

    private func endManualUpdate(client: ServerClient) {
        for key in manualBooks { resumePendingProgress(for: key, client: client) }
        manualBooks.removeAll()
        manualSeries = nil
        if !manualWaiters.isEmpty { manualWaiters.removeFirst().resume() }
    }

    private func flush(_ checkpoint: ReadingCheckpoint, client: ServerClient) async {
        let id = checkpoint.book.id
        // Keep background time until a write already in progress finishes.
        // Replacing a debounce timer must never cancel that request.
        while let inFlight = flushingCheckpoints[id] {
            guard !Task.isCancelled, isCurrent(checkpoint) else { return }
            await withCheckedContinuation { flushWaiters[id, default: []].append($0) }
            // A failed attempt already scheduled its retry. A successful one
            // removed its record, but Close may have queued it again during
            // acknowledgement. Recheck the durable queue before returning.
            if inFlight == checkpoint, retryTasks[id] != nil { return }
        }
        guard !Task.isCancelled, isCurrent(checkpoint), !isSuspended(checkpoint) else { return }
        if let until = rateLimitUntil(for: checkpoint.book.serverID) {
            let descriptor = FetchDescriptor<PendingProgressRecord>(predicate: #Predicate { $0.id == id })
            let recordedDate = (try? container.mainContext.fetch(descriptor).first)?.nextAttemptAt ?? until
            scheduleRetry(checkpoint, client: client, at: max(until, recordedDate))
            confirmLocalSaveIfRequested(for: checkpoint, client: client)
            return
        }
        flushingCheckpoints[id] = checkpoint
        defer {
            flushingCheckpoints[id] = nil
            flushWaiters.removeValue(forKey: id)?.forEach { $0.resume() }
        }
        do {
            if shouldShowNotice(for: checkpoint) {
                showNotice(.init(state: .syncing, page: checkpoint.page, providerName: client.providerName))
            }
            let book = resolvedBook(for: checkpoint)
            let remote = try await client.remoteProgress(for: book)
            guard let record = pendingRecord(for: checkpoint.book),
                  isCurrent(checkpoint), !isSuspended(checkpoint) else { return }
            let supersededWrite = isSupersededWrite(remote, for: checkpoint.book)
            let retainedLocalLocator = checkpoint.providerAcknowledgedAt != nil
                && KavitaEPUBProgressPolicy.retainsLocalLocator(checkpoint, for: book, over: remote)
            let resolution = retainedLocalLocator ? .keepRemote : mergePolicy.resolve(
                local: checkpoint,
                remotePage: remote.position,
                remoteCompleted: remote.completed,
                remoteObservedAt: remote.modifiedAt,
                remoteEPUBLocator: remote.epubLocator,
                supersededWrite: supersededWrite
            )
            // Provider timestamps may be rounded to milliseconds on the wire.
            let writeStartedAt = Date().addingTimeInterval(-0.001)
            switch resolution {
            case .keepRemote:
                break
            case .pushLocal, .pushRegression:
                try await client.markProgress(book: book, position: checkpoint.page, locator: checkpoint.epubLocator)
            case .pushCompletion:
                try await client.markProgress(book: book, position: checkpoint.page, completed: true, locator: checkpoint.epubLocator)
            }
            let acknowledgedAt = Date().addingTimeInterval(0.001)
            guard isCurrent(checkpoint) else {
                // The same durable queue entry now holds a later checkpoint.
                // Remember the older request so a subsequent GET can recognize
                // its server timestamp, even after relaunch.
                if resolution != .keepRemote, pendingRecord(for: checkpoint.book) === record {
                    let write = SupersededProgressWrite(
                        checkpoint: checkpoint, previousModifiedAt: remote.modifiedAt,
                        startedAt: writeStartedAt, acknowledgedAt: acknowledgedAt,
                        normalizesFirstPageToUnread: checkpoint.page == 1 && !checkpoint.completed && checkpoint.epubLocator?.nilIfEmpty == nil
                    )
                    record.supersededWritePayload = try? JSONEncoder().encode(write)
                    try? container.mainContext.save()
                }
                return
            }
            retryTasks[checkpoint.book.id]?.cancel()
            retryTasks[checkpoint.book.id] = nil
            let savedSingleSectionLocator = retainedLocalLocator || (resolution != .keepRemote
                && book.contentKind == .epub && checkpoint.pageCount == 1
                && !checkpoint.completed && checkpoint.epubLocator?.nilIfEmpty != nil)
            let keepingNewerServerPosition = resolution == .keepRemote && !retainedLocalLocator && !ProgressMergePolicy.pendingTakesPrecedence(
                checkpoint, over: remote.modifiedAt, supersededWrite: supersededWrite
            )
            if keepingNewerServerPosition {
                rememberRemoteProgress(remote, for: book)
            } else {
                // Also retain pending mutations restored from builds that did
                // not yet have the independent resume store.
                var saved = checkpoint
                if savedSingleSectionLocator, !retainedLocalLocator {
                    saved.providerAcknowledgedAt = acknowledgedAt
                }
                saveResumeCheckpoint(saved)
            }
            deleteRecord(matching: checkpoint)
            // Tracker updates are downstream of an acknowledged local write.
            // A newer server checkpoint merely resolves the queue and must not
            // publish the superseded local checkpoint to a tracker.
            if resolution != .keepRemote { await onAcknowledged?(checkpoint) }
            if pendingRecord(for: checkpoint.book) == nil, consumeNoticeRequest(for: checkpoint) {
                let serverHasDifferentPosition = (remote.position ?? 1) != checkpoint.page
                    || remote.completed != checkpoint.completed
                    || remote.epubLocator?.nilIfEmpty != checkpoint.epubLocator?.nilIfEmpty
                let state: ProgressSyncNotice.State = if keepingNewerServerPosition && serverHasDifferentPosition {
                    .keptServerPosition
                } else {
                    savedSingleSectionLocator ? .savedOnDevice : .succeeded
                }
                showNotice(.init(
                    state: state, page: keepingNewerServerPosition ? remote.position ?? 1 : checkpoint.page,
                    providerName: client.providerName
                ), dismissAfter: .seconds(3.5))
            }
        } catch {
            // Expiring background work leaves its durable checkpoint queued.
            guard ProgressSyncFailurePolicy.shouldReport(error) else {
                if isCurrent(checkpoint) { confirmLocalSaveIfRequested(for: checkpoint, client: client) }
                return
            }
            if let limit = error as? ContentServerRateLimitError {
                pauseServerRetries(serverID: checkpoint.book.serverID.description, limit: limit)
            }
            if isCurrent(checkpoint) {
                if let nextAttemptAt = updateFailure(id: checkpoint.book.id, error: error) {
                    scheduleRetry(checkpoint, client: client, at: nextAttemptAt)
                }
                confirmLocalSaveIfRequested(for: checkpoint, client: client)
            }
        }
    }

    private func confirmLocalSaveIfRequested(for checkpoint: ReadingCheckpoint, client: ServerClient) {
        guard consumeNoticeRequest(for: checkpoint) else { return }
        showNotice(.init(state: .savedOnDevice, page: checkpoint.page, providerName: client.providerName),
                   dismissAfter: .seconds(3.5))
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
        if cancel { backgroundFlushTasks.values.forEach { $0.cancel() } }
        backgroundFlushTasks.removeAll()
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
            guard !Task.isCancelled, let self else { return }
            self.retryTasks[id] = nil
            await self.flush(checkpoint, client: client)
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
