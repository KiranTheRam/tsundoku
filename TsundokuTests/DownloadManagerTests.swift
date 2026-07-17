import XCTest
@testable import Tsundoku

final class DownloadManagerTests: XCTestCase {
    func testBackgroundTaskIdentityIncludesServer() {
        let firstServer = ServerID(UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
        let secondServer = ServerID(UUID(uuidString: "22222222-2222-2222-2222-222222222222")!)
        let descriptor = DownloadTaskDescriptor(serverID: firstServer, bookID: "42", page: 0)

        XCTAssertTrue(descriptor.belongs(to: BookKey(serverID: firstServer, remoteID: "42")))
        XCTAssertFalse(descriptor.belongs(to: BookKey(serverID: secondServer, remoteID: "42")))
        XCTAssertFalse(descriptor.belongs(to: BookKey(serverID: firstServer, remoteID: "43")))
    }

    func testChangedImagePackageIsReplaced() {
        XCTAssertFalse(DownloadPackagePolicy.requiresReplacement(
            existingRevision: "same",
            newRevision: "same",
            existingPageCount: 10,
            newPageCount: 10
        ))
        XCTAssertTrue(DownloadPackagePolicy.requiresReplacement(
            existingRevision: "old",
            newRevision: "new",
            existingPageCount: 10,
            newPageCount: 10
        ))
        XCTAssertTrue(DownloadPackagePolicy.requiresReplacement(
            existingRevision: "same",
            newRevision: "same",
            existingPageCount: 10,
            newPageCount: 11
        ))
    }
}
