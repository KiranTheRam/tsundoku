import Foundation
import Testing
@testable import KomgaReader

@MainActor
struct ProgressCoordinatorTests {
    @Test("Cancelled replacement requests do not surface as sync failures")
    func cancelledRequestsAreNotReported() {
        #expect(!ProgressSyncFailurePolicy.shouldReport(CancellationError()))
        #expect(!ProgressSyncFailurePolicy.shouldReport(URLError(.cancelled)))
        #expect(ProgressSyncFailurePolicy.shouldReport(URLError(.timedOut)))
    }

    @Test("A newer lower page replaces an older pending page")
    func newestPendingCheckpointReplacesFurthestPage() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let serverID = ServerID(UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
        let book = BookKey(serverID: serverID, remoteID: "book")
        let profile = KomgaServerProfile(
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
}
