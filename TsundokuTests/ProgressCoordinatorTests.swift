import Foundation
import Testing
@testable import Tsundoku

@MainActor
struct ProgressCoordinatorTests {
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
        let komga = KomgaClient(profile: profile, apiKey: "test")
        let client = ServerClient(komga: komga, profile: profile)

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

    @Test("A partial Komga bulk failure retains untouched progress and records confirmed books")
    func partialBulkReadKeepsUnchangedBooksPending() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BulkReadMockURLProtocol.self]
        let profile = ServerProfile(
            id: ServerID(), name: "Komga", baseURL: URL(string: "https://komga.example.com")!,
            userID: "reader", username: "reader", isActive: true
        )
        let client = ServerClient(
            komga: KomgaClient(profile: profile, apiKey: "test", session: URLSession(configuration: configuration)),
            profile: profile
        )
        let books = (1...3).map { number in
            Book(
                key: BookKey(serverID: profile.id, remoteID: "book-\(number)"),
                seriesKey: SeriesKey(serverID: profile.id, remoteID: "series"),
                title: "Volume \(number)", number: String(number), numberSort: Double(number),
                sizeBytes: 0, fileHash: "hash-\(number)", mediaType: "application/zip",
                pageCount: 20, readPage: 3, completed: false,
                readProgressModifiedAt: nil, lastModified: nil
            )
        }
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        for book in books {
            coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 2))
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
        let status = request.url?.path.contains("book-2") == true ? 403 : 204
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
