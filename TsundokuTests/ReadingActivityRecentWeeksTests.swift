import Foundation
import Testing
@testable import Tsundoku

@Suite("Recent weeks activity")
struct ReadingActivityRecentWeeksTests {
    private static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }

    @Test func recentWeeksEndWithThisWeekAndMarkTheRestOfItFuture() throws {
        let calendar = Self.calendar()
        // Wednesday 2 December 2026, midday.
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)))
        let layout = ReadingActivityLayout.recentWeeks(5, today: today, goal: 0, calendar: calendar) { day in
            calendar.component(.day, from: day) == 30 ? 12 : 0
        }
        #expect(layout.columns == 5 && layout.rows == 7)
        #expect(layout.cells.count == 35)
        // The first column starts on a Sunday four weeks before this week.
        #expect(layout.cells.first?.date == calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let todayCell = try #require(layout.cells.first { $0.isToday })
        #expect(todayCell.column == 4 && todayCell.row == 3)
        #expect(layout.cells.filter(\.isFuture).count == 3)
        // 30 November is read; the 30th of October is outside the five weeks.
        #expect(layout.totalPages == 12)
        // December begins inside the last week: a divider and its name.
        #expect(layout.monthStarts.map(\.column) == [4])
        #expect(layout.columnLabels.map(\.text).contains(Date(timeIntervalSince1970: 1_796_083_200).formatted(.dateTime.month(.abbreviated))))
    }

    @Test func gridFitsAsManyWeeksAsTheWidthAllows() {
        // Squares sized by the height, then weeks by the width.
        let tall = ReadingActivityGridFit.make(width: 324, height: 140, labelWidth: 24, maximumStep: 18)
        #expect(tall.step <= 18 && tall.step * 7 + ReadingActivityGridFit.monthRowHeight(step: 18) <= 140 + 0.5)
        #expect(CGFloat(tall.weeks) * tall.step <= 300 + 0.5)
        #expect(tall.weeks >= 16)
        // Without a height (Home), the largest squares are used.
        let home = ReadingActivityGridFit.make(width: 344, height: nil, labelWidth: 24, maximumStep: 18)
        #expect(home.step == 18 && home.weeks == 17)
        // Never more than a year, and at least the minimum even when tight.
        #expect(ReadingActivityGridFit.make(width: 4_000, height: nil, labelWidth: 0, maximumStep: 18).weeks == 53)
        let tight = ReadingActivityGridFit.make(width: 40, height: nil, labelWidth: 0, maximumStep: 18)
        #expect(tight.weeks == 4 && tight.step == 10)
    }
}
