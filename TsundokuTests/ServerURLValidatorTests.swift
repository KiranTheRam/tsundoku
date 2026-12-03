import XCTest
@testable import Tsundoku

final class ServerURLValidatorTests: XCTestCase {
    func testAllowsSecureAndLocalURLs() throws {
        XCTAssertEqual(try ServerURLValidator.validate("https://kavita.example.com/").absoluteString, "https://kavita.example.com")
        XCTAssertNoThrow(try ServerURLValidator.validate("http://192.168.1.20:25600"))
        XCTAssertNoThrow(try ServerURLValidator.validate("http://kavita.local"))
        XCTAssertNoThrow(try ServerURLValidator.validate("http://kavita"))
    }

    func testRejectsUnsafeURLs() {
        XCTAssertThrowsError(try ServerURLValidator.validate("http://example.com"))
        XCTAssertThrowsError(try ServerURLValidator.validate("ftp://192.168.1.20"))
        XCTAssertThrowsError(try ServerURLValidator.validate("https://user:pass@example.com"))
    }

    func testPrivateRanges() {
        XCTAssertTrue(ServerURLValidator.isLocalHost("10.0.0.1"))
        XCTAssertTrue(ServerURLValidator.isLocalHost("172.31.255.1"))
        XCTAssertFalse(ServerURLValidator.isLocalHost("172.32.0.1"))
        XCTAssertFalse(ServerURLValidator.isLocalHost("8.8.8.8"))
    }
}
