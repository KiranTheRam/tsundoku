import XCTest
@testable import KomgaReader

final class TrackerProgressRuleTests: XCTestCase {
    let books = [
        TrackerBookProgress(bookID: "a", numberSort: 1, completed: true),
        TrackerBookProgress(bookID: "b", numberSort: 2.5, completed: true),
        TrackerBookProgress(bookID: "c", numberSort: 3, completed: false)
    ]

    func testRuleFormulas() {
        XCTAssertEqual(TrackerProgressRule.bookNumber(offset: 1).progress(completedBooks: books), 3)
        XCTAssertEqual(TrackerProgressRule.completedBookCount(offset: -1).progress(completedBooks: books), 1)
        XCTAssertEqual(TrackerProgressRule.manualPerBook(["a": 7, "b": 14]).progress(completedBooks: books), 14)
    }
}
