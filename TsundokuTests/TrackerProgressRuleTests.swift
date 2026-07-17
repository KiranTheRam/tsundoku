import XCTest
@testable import Tsundoku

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

    func testVolumeArchivesProduceTrackerVolumeProgress() {
        let volumes = [
            TrackerBookProgress(bookID: "v1", numberSort: 1, completed: true, trackerProgressUnit: .volume),
            TrackerBookProgress(bookID: "v2", numberSort: 2, completed: true, trackerProgressUnit: .volume),
            TrackerBookProgress(bookID: "v3", numberSort: 3, completed: false, trackerProgressUnit: .volume)
        ]
        let update = TrackerProgressCalculator.update(rule: .bookNumber(offset: 0), books: volumes)

        XCTAssertEqual(update.chapterProgress, 2)
        XCTAssertEqual(update.volumeProgress, 2)
        XCTAssertFalse(update.completed)
    }
}
