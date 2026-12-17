import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@MainActor
struct ProgressCoordinatorTests {
    @Test func manualUnreadFollowsAnAlreadySentCheckpoint() async throws {
        let server = CheckpointTestServer(stallsFirstWrite: true)
        let (client, book) = kavitaFixture(server: server)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 4))
        let automatic = Task { await coordinator.flushAllImmediately(client: client) }
        try #require(await server.waitForFirstWrite())
        let manual = Task { await coordinator.setReadStatus(book: book, read: false, client: client) }
        await Task.yield()
        await server.releaseFirstWrite()
        await automatic.value
        #expect(await manual.value)
        let remote = try await client.remoteProgress(for: book)
        #expect(remote.position == nil)
        #expect(coordinator.pendingCheckpoint(for: book.key) == nil)
        #expect(coordinator.savedCheckpoint(for: book.key)?.page == 1)
    }

    @Test(arguments: [false, true])
    func delayedWriteDoesNotDiscardNewerReading(externalUpdate: Bool) async throws {
        let server = CheckpointTestServer(stallsFirstWrite: true)
        let (client, book) = kavitaFixture(server: server)
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 4))
        let earlier = Task { await coordinator.flushAllImmediately(client: client) }
        try #require(await server.waitForFirstWrite())
        let latest = ReadingCheckpoint(book: book, zeroBasedPage: 7)
        coordinator.recordOffline(latest)
        await server.releaseFirstWrite()
        await earlier.value
        #expect(coordinator.pendingCheckpoint(for: book.key) == latest)
        if externalUpdate {
            // A different writer can revisit the same page after our write.
            await server.updateFromAnotherDevice(rawPage: 4)
        }
        let reopened = ProgressCoordinator(modelContainer: container)
        let remote = try await client.remoteProgress(for: book)
        #expect(remote.position == 5)
        #expect(try #require(remote.modifiedAt) > latest.observedAt)
        let record = try #require(try container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>()).first)
        let write = try #require(record.supersededWritePayload.map { try JSONDecoder().decode(SupersededProgressWrite.self, from: $0) })
        #expect(write.matches(remote) != externalUpdate,
                "Remote \(String(describing: remote.modifiedAt?.timeIntervalSince1970)), start \(write.startedAt.timeIntervalSince1970), acknowledgement \(write.acknowledgedAt.timeIntervalSince1970)")
        let expectedPage = externalUpdate ? 5 : 8
        #expect(reopened.resumeLocation(book: book, remote: remote, history: nil).page == expectedPage)
        await reopened.flushAllImmediately(client: client)
        let final = try await client.remoteProgress(for: book)
        #expect(final.position == expectedPage)
        #expect(reopened.savedCheckpoint(for: book.key)?.page == expectedPage)
        #expect(reopened.pendingCheckpoint(for: book.key) == nil)
        #expect(reopened.syncNotice == nil)
        #expect(await server.writtenPages == (externalUpdate ? [4] : [4, 7]))
    }

    @Test(arguments: [KavitaMangaFormat.archive, .pdf, .epub])
    func newerKavitaResetWinsOverQueuedReading(format: KavitaMangaFormat) async throws {
        let server = CheckpointTestServer()
        let (client, book) = kavitaFixture(server: server, format: format)
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        container.mainContext.insert(CachedBookRecord(book: book))
        let checkpoint = ReadingCheckpoint(
            book: book, zeroBasedPage: 5, epubLocator: format == .epub ? "//body/p[6]" : nil
        )
        coordinator.recordOffline(checkpoint)
        await server.updateFromAnotherDevice(rawPage: 0)

        let metadata = try await client.book(id: book.key.remoteID)
        #expect(metadata.readPage == nil)
        #expect(try #require(metadata.readProgressModifiedAt) > checkpoint.observedAt)
        let remote = try await client.remoteProgress(for: book)
        #expect(remote.position == nil)
        #expect(remote.modifiedAt == metadata.readProgressModifiedAt)
        let resumed = coordinator.resumeLocation(book: book, remote: remote, history: nil)
        #expect(resumed == ReaderResumeLocation(page: 1, locator: nil))
        await coordinator.flushAllImmediately(client: client)
        #expect(await server.writtenPages.isEmpty)
        #expect(coordinator.pendingCheckpoint(for: book.key) == nil)
    }

    @Test func delayedKavitaFirstPageAckDoesNotDiscardNewerReading() async throws {
        let server = CheckpointTestServer(stallsFirstWrite: true, hasProgressRow: true)
        let (client, book) = kavitaFixture(server: server)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 0))
        let earlier = Task { await coordinator.flushAllImmediately(client: client) }
        try #require(await server.waitForFirstWrite())
        let latest = ReadingCheckpoint(book: book, zeroBasedPage: 7)
        coordinator.recordOffline(latest)
        await server.releaseFirstWrite()
        await earlier.value
        let remote = try await client.remoteProgress(for: book)
        #expect(remote.position == nil)
        #expect(try #require(remote.modifiedAt) > latest.observedAt)
        #expect(coordinator.resumeLocation(book: book, remote: remote, history: nil).page == 8)
        await coordinator.flushAllImmediately(client: client)
        #expect(await server.writtenPages == [0, 7])
    }

    @Test func resumeOnlyPromptsForAnUndatedServerPositionWithoutQueuedProgress() throws {
        let (_, book) = kavitaFixture(server: CheckpointTestServer())
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let undated = RemoteProgress(position: 3, completed: false, modifiedAt: nil, epubLocator: nil)
        let dated = RemoteProgress(position: 3, completed: false, modifiedAt: .now, epubLocator: nil)
        let unread = RemoteProgress(position: nil, completed: false, modifiedAt: nil, epubLocator: nil)
        coordinator.rememberRemoteProgress(RemoteProgress(
            position: 8, completed: false, modifiedAt: nil, epubLocator: nil
        ), for: book)
        #expect(coordinator.ambiguousResumeConflict(
            book: book, remote: undated, history: nil, providerName: "Kavita", pageCount: 30
        )?.local.oneBasedPage == 8)
        for remote in [dated, unread] {
            #expect(coordinator.ambiguousResumeConflict(
                book: book, remote: remote, history: nil, providerName: "Kavita", pageCount: 30
            ) == nil)
        }
        #expect(coordinator.resumeLocation(book: book, remote: dated, history: nil).page == 3)

        // The same timestamp comparison governs restoring and sending a rewind.
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 1, observedAt: try #require(dated.modifiedAt))
        coordinator.recordOffline(checkpoint)
        #expect(coordinator.ambiguousResumeConflict(
            book: book, remote: undated, history: nil, providerName: "Kavita", pageCount: 30
        ) == nil)
        #expect(coordinator.resumeLocation(book: book, remote: dated, history: nil).page == 2)
        #expect(ProgressMergePolicy().resolve(
            local: checkpoint, remotePage: 3, remoteCompleted: false, remoteObservedAt: dated.modifiedAt
        ) == .pushRegression)
    }

    @Test func closingOnTheSamePageKeepsNewerServerProgressAndShowsTheResult() async throws {
        let server = CheckpointTestServer()
        let (client, book) = kavitaFixture(server: server)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 4)
        coordinator.saveReaderCheckpoint(checkpoint, client: client, event: .reading)
        await coordinator.flushAllImmediately(client: client)
        #expect(coordinator.syncNotice == nil)
        await server.updateFromAnotherDevice(rawPage: 8)
        let exit = ReadingCheckpoint(book: book, zeroBasedPage: 4, observedAt: Date().addingTimeInterval(2))
        coordinator.saveReaderCheckpoint(exit, client: client, event: .readerExit)
        await coordinator.flushAllImmediately(client: client)
        #expect(await server.writtenPages == [4])
        #expect(coordinator.syncNotice?.state == .keptServerPosition)
        #expect(coordinator.syncNotice?.operation == .progress(page: 9))
        #expect(coordinator.savedCheckpoint(for: book.key)?.page == 9)
    }

    @Test(arguments: [false, true])
    func closingUntouchedOnePageBookPreservesServerCompletion(completedEPUB: Bool) async throws {
        let server = CheckpointTestServer()
        let (client, book) = kavitaFixture(
            server: server, format: completedEPUB ? .epub : .archive, pageCount: 1
        )
        if completedEPUB { await server.updateFromAnotherDevice(rawPage: 1) }
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let original = try await client.remoteProgress(for: book)
        let restored = coordinator.resumeLocation(book: book, remote: original, history: nil)
        coordinator.finishReaderCheckpoint(book: book, page: restored.page, client: client, event: .readerExit)
        #expect(coordinator.pendingCheckpoint(for: book.key) == nil)
        for _ in 0..<100 where coordinator.syncNotice?.state == .syncing {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(coordinator.syncNotice?.state == (completedEPUB ? .succeeded : .positionUnchanged))
        #expect(await server.writtenPages.isEmpty)
        #expect(coordinator.savedCheckpoint(for: book.key)?.completed == completedEPUB)
    }

    @Test func closingAfterAnEPUBLayoutChangeRetainsTheSettledLocator() throws {
        let (_, book) = kavitaFixture(server: CheckpointTestServer(), format: .epub, pageCount: 1)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let settled = ReadingCheckpoint(book: book, zeroBasedPage: 0, epubLocator: "//body/main[1]/p[8]")
        coordinator.saveReaderCheckpoint(settled, client: nil, event: .reading)
        let afterLayout = ReadingCheckpoint(book: book, zeroBasedPage: 0, epubLocator: "//body/main[1]/p[6]")
        coordinator.saveReaderCheckpoint(afterLayout, client: nil, event: .readerExit, preserveSettledLocator: true)
        #expect(coordinator.pendingCheckpoint(for: book.key) == settled)
        #expect(coordinator.syncNotice?.state == .savedOnDevice)
    }

    @Test func offlineReaderOnlyShowsConfirmationOnExplicitExit() throws {
        let (_, book) = kavitaFixture(server: CheckpointTestServer())
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 3)
        for event in [ReaderCheckpointEvent.reading, .appSwitch, .bookTransition] {
            coordinator.saveReaderCheckpoint(checkpoint, client: nil, event: event)
            #expect(coordinator.syncNotice == nil)
        }
        coordinator.saveReaderCheckpoint(checkpoint, client: nil, event: .readerExit)
        #expect(coordinator.syncNotice?.state == .savedOnDevice)
        #expect(coordinator.pendingCheckpoint(for: book.key)?.page == 4)
    }

    @Test(arguments: [false, true])
    func singleSectionEPUBRetainsLocalLocatorUntilNewerServerReset(hasProgressRow: Bool) async throws {
        let server = CheckpointTestServer(hasProgressRow: hasProgressRow)
        let (client, book) = kavitaFixture(server: server, format: .epub, pageCount: 1)
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let locator = "//body/main[1]/p[10]"
        coordinator.record(ReadingCheckpoint(book: book, zeroBasedPage: 0, epubLocator: locator),
                           client: client, noticePolicy: .afterReaderExit)
        await coordinator.flushAllImmediately(client: client)
        #expect(await server.writtenPages == [0])
        #expect(coordinator.syncNotice?.state == .savedOnDevice)
        #expect(coordinator.pendingCheckpoint(for: book.key) == nil)
        let remote = try await client.remoteProgress(for: book)
        #expect(remote.position == nil)
        #expect(!remote.completed)
        let reopened = ProgressCoordinator(modelContainer: container)
        let saved = try #require(reopened.savedCheckpoint(for: book.key))
        #expect(reopened.resumeLocation(book: book, remote: remote, history: nil).locator == locator,
                "Remote \(String(describing: remote.modifiedAt?.timeIntervalSince1970)), wire locator \(String(describing: remote.unreadEPUBLocator)), acknowledgement \(String(describing: saved.providerAcknowledgedAt?.timeIntervalSince1970))")
        await server.updateFromAnotherDevice(rawPage: 0)
        let reset = try await client.remoteProgress(for: book)
        #expect(reopened.resumeLocation(book: book, remote: reset, history: nil).locator == nil)
        #expect(reopened.savedCheckpoint(for: book.key)?.epubLocator == nil)
    }

    @Test func delayedPageZeroWriteDoesNotDiscardNewerEPUBLocator() async throws {
        let server = CheckpointTestServer(stallsFirstWrite: true, hasProgressRow: true)
        let (client, book) = kavitaFixture(server: server, format: .epub, pageCount: 1)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 0, epubLocator: "//body/main[1]/p[2]"))
        let earlier = Task { await coordinator.flushAllImmediately(client: client) }
        try #require(await server.waitForFirstWrite())
        let locator = "//body/main[1]/p[10]"
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 0, epubLocator: locator))
        await server.releaseFirstWrite()
        await earlier.value
        await coordinator.flushAllImmediately(client: client)

        let remote = try await client.remoteProgress(for: book)
        #expect(await server.writtenPages == [0, 0])
        #expect(!remote.completed)
        #expect(coordinator.resumeLocation(book: book, remote: remote, history: nil).locator == locator)
        #expect(coordinator.pendingCheckpoint(for: book.key) == nil)
    }

    private func kavitaFixture(
        server: CheckpointTestServer,
        format: KavitaMangaFormat = .archive,
        pageCount: Int = 30
    ) -> (ServerClient, Book) {
        let host = "\(UUID().uuidString.lowercased()).example.invalid"
        let profile = ServerProfile(id: ServerID(), name: "Kavita",
            baseURL: URL(string: "https://\(host)")!, userID: "1",
            username: "fixture", isActive: true, kind: .kavita)
        CheckpointTestURLProtocol.register(server, format: format, pageCount: pageCount, for: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CheckpointTestURLProtocol.self]
        let kavita = KavitaClient(profile: profile, authKey: "fixture", deviceID: "fixture",
                                 session: URLSession(configuration: configuration))
        let book = Book(
            key: BookKey(serverID: profile.id, remoteID: "5"),
            seriesKey: SeriesKey(serverID: profile.id, remoteID: "3"),
            title: "Fixture", number: "1", numberSort: 1, sizeBytes: 0,
            fileHash: "fixture", mediaType: format.rawValue.mediaType,
            pageCount: pageCount, readPage: nil, completed: false,
            readProgressModifiedAt: nil, lastModified: nil,
            contentKind: format == .epub ? .epub : .images,
            remoteContext: RemoteBookContext(seriesID: "3", volumeID: "4", libraryID: "2", chapterID: "5"))
        return (ServerClient(kavita: kavita, profile: profile), book)
    }

    @Test("Cancelled replacement requests do not surface as sync failures")
    func cancelledRequestsAreNotReported() {
        #expect(!ProgressSyncFailurePolicy.shouldReport(CancellationError()))
        #expect(!ProgressSyncFailurePolicy.shouldReport(URLError(.cancelled)))
        #expect(ProgressSyncFailurePolicy.shouldReport(URLError(.timedOut)))
    }

    @Test("Only manual mark read/unread outcomes trigger haptic feedback")
    func manualSyncFeedbackIsLimitedToManualOutcomes() {
        #expect(ManualSyncFeedback.forNotice(operation: .markRead(title: "Vol 1"), state: .succeeded) == .success)
        #expect(ManualSyncFeedback.forNotice(operation: .markUnread(title: "Vol 1"), state: .failed("offline")) == .error)
        #expect(ManualSyncFeedback.forNotice(operation: .markRead(title: "Vol 1"), state: .syncing) == nil)
        #expect(ManualSyncFeedback.forNotice(operation: .progress(page: 12), state: .succeeded) == nil)
        #expect(ManualSyncFeedback.forNotice(operation: .progress(page: 12), state: .failed("offline")) == nil)
    }

    @Test("A newer lower page replaces an older pending page")
    func newestPendingCheckpointReplacesFurthestPage() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
        let book = BookKey(serverID: serverID, remoteID: "book")
        let profile = ServerProfile(
            id: serverID,
            name: "Test",
            baseURL: URL(string: "https://example.com")!,
            userID: "user",
            username: "user@example.com",
            isActive: true
        )
        let kavita = KavitaClient(profile: profile, authKey: "test", deviceID: "test")
        let client = ServerClient(kavita: kavita, profile: profile)

        coordinator.record(
            ReadingCheckpoint(book: book, zeroBasedPage: 293, pageCount: 353, observedAt: Date(timeIntervalSince1970: 1_000)),
            client: client
        )
        coordinator.record(
            ReadingCheckpoint(book: book, zeroBasedPage: 3, pageCount: 353, observedAt: Date(timeIntervalSince1970: 2_000)),
            client: client
        )

        #expect(coordinator.pendingCheckpoint(for: book)?.page == 4)
    }

    @Test("Offline reading checkpoints remain pending for the next connection")
    func offlineCheckpointIsDurable() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "44444444-4444-4444-4444-444444444444")!)
        let book = BookKey(serverID: serverID, remoteID: "downloaded-book")

        coordinator.recordOffline(
            ReadingCheckpoint(book: book, zeroBasedPage: 24, pageCount: 100)
        )

        #expect(coordinator.pendingCheckpoint(for: book)?.page == 25)
    }

    @Test("Choosing provider progress removes the superseded local checkpoint")
    func providerChoiceDiscardsPendingProgress() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "66666666-6666-6666-6666-666666666666")!)
        let key = BookKey(serverID: serverID, remoteID: "conflicted-book")
        let book = Book(
            key: key,
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: "Volume 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 40,
            readPage: 8,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )
        coordinator.recordOffline(
            ReadingCheckpoint(book: key, zeroBasedPage: 19, pageCount: 40)
        )

        coordinator.acceptProviderProgress(
            RemoteProgress(position: 8, completed: false, modifiedAt: .now, epubLocator: nil),
            for: book
        )

        #expect(coordinator.pendingCheckpoint(for: key) == nil)
        #expect(coordinator.savedCheckpoint(for: key)?.page == 8)
    }

    @Test("Choosing downloaded progress creates an authoritative offline checkpoint")
    func downloadedChoicePersistsExplicitProgress() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "77777777-7777-7777-7777-777777777777")!)
        let key = BookKey(serverID: serverID, remoteID: "downloaded-conflict")
        let seriesKey = SeriesKey(serverID: serverID, remoteID: "series")
        let book = Book(
            key: key,
            seriesKey: seriesKey,
            title: "Volume 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 50,
            readPage: 30,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )

        coordinator.recordExplicitSelection(
            book: book,
            oneBasedPage: 12,
            pageCount: 50,
            client: nil
        )

        let selected = try #require(coordinator.pendingCheckpoint(for: key))
        #expect(selected.page == 12)
        #expect(selected.forceWrite == true)
        #expect(!selected.intentionalRegression)
        #expect(!selected.completed)
    }

    @Test("Choosing the final page preserves completion semantics")
    func finalPageChoiceIsACompletion() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "88888888-8888-8888-8888-888888888888")!)
        let key = BookKey(serverID: serverID, remoteID: "completed-conflict")
        let seriesKey = SeriesKey(serverID: serverID, remoteID: "series")
        let book = Book(
            key: key,
            seriesKey: seriesKey,
            title: "Volume 2",
            number: "2",
            numberSort: 2,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 50,
            readPage: 12,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )

        coordinator.recordExplicitSelection(
            book: book,
            oneBasedPage: 50,
            pageCount: 50,
            client: nil
        )

        let selected = try #require(coordinator.pendingCheckpoint(for: key))
        #expect(selected.completed)
        #expect(selected.forceWrite == true)
        #expect(!selected.intentionalRegression)
    }

    @Test("Cross-book reading keeps independent durable checkpoints")
    func crossBookCheckpointsRemainIndependent() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "55555555-5555-5555-5555-555555555555")!)
        let outgoingBook = BookKey(serverID: serverID, remoteID: "chapter-1")
        let incomingBook = BookKey(serverID: serverID, remoteID: "chapter-2")

        coordinator.recordOffline(
            ReadingCheckpoint(book: outgoingBook, zeroBasedPage: 19, pageCount: 20)
        )
        coordinator.recordOffline(
            ReadingCheckpoint(book: incomingBook, zeroBasedPage: 2, pageCount: 24)
        )

        let outgoing = try #require(coordinator.pendingCheckpoint(for: outgoingBook))
        let incoming = try #require(coordinator.pendingCheckpoint(for: incomingBook))
        #expect(outgoing.page == 20)
        #expect(outgoing.completed)
        #expect(incoming.page == 3)
        #expect(!incoming.completed)
    }

    @Test("A partial Kavita bulk failure retains untouched progress and records confirmed books")
    func partialBulkReadKeepsUnchangedBooksPending() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BulkReadMockURLProtocol.self]
        let profile = ServerProfile(
            id: ServerID(), name: "Kavita", baseURL: URL(string: "https://kavita.example.com")!,
            userID: "reader", username: "reader", isActive: true
        )
        let client = ServerClient(
            kavita: KavitaClient(profile: profile, authKey: "test", deviceID: "test", session: URLSession(configuration: configuration)),
            profile: profile
        )
        let books = (1...3).map { number -> Book in
            let id = String(number)
            return Book(
                key: BookKey(serverID: profile.id, remoteID: id),
                seriesKey: SeriesKey(serverID: profile.id, remoteID: id),
                title: "Volume \(number)", number: id, numberSort: Double(number),
                sizeBytes: 0, fileHash: "hash-\(number)", mediaType: "application/zip",
                pageCount: 20, readPage: 3, completed: false,
                readProgressModifiedAt: nil, lastModified: nil
            )
        }
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        for book in books {
            coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 2))
        }

        let failed = books[1]
        let series = Series(key: failed.seriesKey, libraryID: "1", title: "Fixture", summary: "", status: "",
                            readingDirection: "", genres: [], tags: [], booksCount: 1, booksReadCount: 0,
                            booksInProgressCount: 1, lastModified: nil)
        for read in [true, false] {
            #expect(await coordinator.setReadStatus(book: failed, read: read, client: client) == false)
            #expect(coordinator.pendingCheckpoint(for: failed.key)?.page == 3)
            #expect(await coordinator.setReadStatus(series: series, read: read, client: client) == false)
            #expect(coordinator.pendingCheckpoint(for: failed.key)?.page == 3)
        }

        let result = await coordinator.setReadStatus(books: books, read: true, client: client)

        #expect(!result.succeeded)
        #expect(result.appliedBooks.map(\.id) == [books[0].id])
        #expect(coordinator.pendingCheckpoint(for: books[0].key) == nil)
        #expect(coordinator.savedCheckpoint(for: books[0].key)?.completed == true)
        #expect(coordinator.pendingCheckpoint(for: books[1].key)?.page == 3)
        #expect(coordinator.pendingCheckpoint(for: books[2].key)?.page == 3)
        #expect(coordinator.savedCheckpoint(for: books[1].key)?.completed == false)
        if case .failed(let message) = coordinator.syncNotice?.state {
            #expect(message.contains("1 of 3 books updated"))
        } else {
            Issue.record("A partial failure must show an error toast")
        }
    }

    @Test("Progress retries use bounded exponential backoff")
    func retryBackoffIsBounded() {
        #expect(ProgressRetryPolicy.delay(attempts: 0) == 5)
        #expect(ProgressRetryPolicy.delay(attempts: 1) == 10)
        #expect(ProgressRetryPolicy.delay(attempts: 4) == 80)
        #expect(ProgressRetryPolicy.delay(attempts: 20) == 3_600)
    }
}

private final class BulkReadMockURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            return data
        } ?? request.httpBody ?? Data()
        let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let status = (payload?["seriesId"] as? Int == 2 || payload?["seriesIds"] as? [Int] == [2])
            ? 403 : 204
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private actor CheckpointTestServer {
    private let stallsFirstWrite: Bool
    private var hasProgressRow: Bool
    private var rawPage = 0
    private var modifiedAt: Date?
    private var locator: String?
    private var writeGate: CheckedContinuation<Void, Never>?
    private(set) var writtenPages: [Int] = []

    init(stallsFirstWrite: Bool = false, hasProgressRow: Bool = false) {
        self.stallsFirstWrite = stallsFirstWrite
        self.hasProgressRow = hasProgressRow
        modifiedAt = hasProgressRow ? Date().addingTimeInterval(-60) : nil
    }

    func waitForFirstWrite() async -> Bool {
        for _ in 0..<200 {
            if writeGate != nil { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func releaseFirstWrite() {
        writeGate?.resume()
        writeGate = nil
    }

    func updateFromAnotherDevice(rawPage: Int) {
        self.rawPage = rawPage
        hasProgressRow = true
        modifiedAt = Date().addingTimeInterval(1)
    }

    func write(_ progress: KavitaProgressDTO) async {
        writtenPages.append(progress.pageNum)
        if stallsFirstWrite, writtenPages.count == 1 {
            await withCheckedContinuation { writeGate = $0 }
            // The server commits after the reading event on the client.
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard hasProgressRow || progress.pageNum > 0 else { return }
        rawPage = progress.pageNum
        hasProgressRow = true
        locator = progress.bookScrollId
        modifiedAt = .now
    }

    func read() throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var fields: [String: Any] = [
            "volumeId": 4, "chapterId": 5, "pageNum": rawPage, "seriesId": 3, "libraryId": 2
        ]
        if let modifiedAt { fields["lastModifiedUtc"] = formatter.string(from: modifiedAt) }
        if let locator { fields["bookScrollId"] = locator }
        return try JSONSerialization.data(withJSONObject: fields)
    }
}

private final class CheckpointTestURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: (CheckpointTestServer, Data)] = [:]

    static func register(_ server: CheckpointTestServer, format: KavitaMangaFormat, pageCount: Int, for host: String) {
        let info = Data("""
            {"volumeId":4,"seriesFormat":\(format.rawValue),"seriesId":3,"libraryId":2,"libraryType":0,
            "pages":\(pageCount),"fileName":"Fixture"}
            """.utf8)
        lock.withLock { servers[host] = (server, info) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let (server, info) = Self.lock.withLock({ Self.servers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let isWrite = request.httpMethod == "POST"
        let progress = isWrite ? readProgressPayload() : nil
        Task { @Sendable [self, url, server, isWrite, progress] in
            do {
                let data: Data
                if isWrite && url.lastPathComponent == "mark-multiple-unread" {
                    await server.updateFromAnotherDevice(rawPage: 0)
                    data = Data("{}".utf8)
                } else if isWrite {
                    guard let progress else { throw URLError(.cannotDecodeContentData) }
                    await server.write(progress)
                    data = Data("{}".utf8)
                } else if url.lastPathComponent == "chapter-info" {
                    data = info
                } else {
                    data = try await server.read()
                }
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    private func readProgressPayload() -> KavitaProgressDTO? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return try? JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: data)
    }

    override func stopLoading() {}
}
