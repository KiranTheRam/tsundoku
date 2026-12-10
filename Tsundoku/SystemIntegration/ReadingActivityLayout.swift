import Foundation

/// The last year of reading in GitHub's layout: one column per week
/// (oldest on the left), one row per weekday, a month name above the first
/// full week of each month, and a divider where each month starts.
struct ReadingActivityLayout: Equatable, Sendable {
    struct Cell: Identifiable, Equatable, Sendable {
        let id: Date
        let column: Int
        let row: Int
        let pages: Int
        let level: Int
        let isFuture: Bool
        let isToday: Bool
    }

    /// Where a month's first day sits, for its divider.
    struct MonthStart: Identifiable, Equatable, Sendable {
        let id: Date
        let column: Int
        let row: Int
    }

    struct MonthLabel: Identifiable, Equatable, Sendable {
        let id: Date
        let column: Int
        let text: String
    }

    let columns: Int
    let cells: [Cell]
    let monthStarts: [MonthStart]
    let monthLabels: [MonthLabel]
    /// Short weekday names in row order, from the calendar's first weekday.
    let weekdays: [String]
    let totalPages: Int
    let activeDays: Int

    static func make(
        today: Date,
        weeks: Int = 53,
        goal: Int,
        calendar: Calendar,
        pages: (Date) -> Int
    ) -> ReadingActivityLayout {
        let todayStart = calendar.startOfDay(for: today)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: todayStart)?.start ?? todayStart
        let start = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) ?? thisWeek

        var days: [(date: Date, column: Int, row: Int, pages: Int)] = []
        var date = start
        var index = 0
        while index < weeks * 7 {
            days.append((date, index / 7, index % 7, date > todayStart ? 0 : pages(date)))
            index += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        let maximum = days.map(\.pages).max() ?? 0
        let cells = days.map { day in
            Cell(
                id: day.date,
                column: day.column,
                row: day.row,
                pages: day.pages,
                level: ReadingCalendarLayout.level(pages: day.pages, goal: goal, maximum: maximum),
                isFuture: day.date > todayStart,
                isToday: day.date == todayStart
            )
        }

        let starts = days
            .filter { calendar.component(.day, from: $0.date) == 1 && $0.date <= todayStart }
            .map { MonthStart(id: $0.date, column: $0.column, row: $0.row) }
        // A month's name sits over its first full week. The partial month at
        // the left edge is named only if it has room before the next name.
        var labels: [MonthLabel] = []
        let firstColumnMonth = calendar.dateInterval(of: .month, for: start)?.start ?? start
        // The current month, at the right edge, may start mid-week with a
        // single full week; its name then sits over the week it starts in.
        var candidates = [(month: firstColumnMonth, column: 0, fallback: 0)]
        candidates += starts.map { ($0.id, $0.row == 0 ? $0.column : $0.column + 1, $0.column) }
        for (index, candidate) in candidates.enumerated() {
            let isLast = index + 1 == candidates.count
            let nextColumn = isLast ? weeks : candidates[index + 1].column
            let room = isLast ? 2 : 3
            let column = nextColumn - candidate.column >= room ? candidate.column
                : isLast && nextColumn - candidate.fallback >= room ? candidate.fallback : nil
            guard let column else { continue }
            labels.append(MonthLabel(
                id: candidate.month,
                column: column,
                text: candidate.month.formatted(.dateTime.month(.abbreviated))
            ))
        }

        let symbols = calendar.shortWeekdaySymbols
        let weekdays = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
        let past = cells.filter { !$0.isFuture }
        return ReadingActivityLayout(
            columns: weeks,
            cells: cells,
            monthStarts: starts.filter { $0.column > 0 || $0.row > 0 },
            monthLabels: labels,
            weekdays: weekdays,
            totalPages: past.reduce(0) { $0 + $1.pages },
            activeDays: past.filter { $0.pages > 0 }.count
        )
    }

    func cell(column: Int, row: Int) -> Cell? {
        let index = column * 7 + row
        guard (0..<7).contains(row), cells.indices.contains(index) else { return nil }
        return cells[index]
    }
}
