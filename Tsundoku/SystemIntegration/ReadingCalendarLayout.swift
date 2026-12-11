import Foundation

// Shared with the widget extension: Foundation only.

/// A calendar heatmap of reading: each square is a day, stronger in colour for more
/// pages. A week is one labelled row, a month is an ordinary month calendar,
/// and a year is twelve small month calendars.
struct ReadingCalendarLayout: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case week
        case month
        case year(monthsPerRow: Int)
    }

    struct Cell: Identifiable, Equatable, Sendable {
        let id: Date
        let column: Int
        let row: Int
        let dayNumber: Int
        let pages: Int
        /// 0 (none) to 4.
        let level: Int
        let isFuture: Bool
        let isToday: Bool
        let metGoal: Bool
    }

    struct Label: Identifiable, Equatable, Sendable {
        let id: String
        let column: Int
        let row: Int
        /// Columns the label may use.
        let span: Int
        let text: String
        let isMonth: Bool
    }

    let style: Style
    let columns: Int
    let rows: Int
    let cells: [Cell]
    let labels: [Label]

    /// Day numbers fit in week and month calendars, not in a year.
    var showsDayNumbers: Bool { !isYear }
    var isYear: Bool { if case .year = style { true } else { false } }

    static func make(
        style: Style,
        containing date: Date,
        today: Date,
        goal: Int,
        calendar: Calendar,
        pages: (Date) -> Int
    ) -> ReadingCalendarLayout {
        let todayStart = calendar.startOfDay(for: today)
        var placed: [(date: Date, column: Int, row: Int)] = []
        var labels: [Label] = []
        let columns: Int
        let rows: Int

        func weekdayLabels(row: Int, columnOffset: Int, symbols: [String], idPrefix: String) {
            for column in 0..<7 {
                labels.append(Label(
                    id: "\(idPrefix)\(column)",
                    column: columnOffset + column,
                    row: row,
                    span: 1,
                    text: symbols[(calendar.firstWeekday - 1 + column) % 7],
                    isMonth: false
                ))
            }
        }

        switch style {
        case .week:
            let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
            weekdayLabels(row: 0, columnOffset: 0, symbols: calendar.shortWeekdaySymbols, idPrefix: "weekday-")
            for offset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
                placed.append((day, offset, 1))
            }
            columns = 7
            rows = 2
        case .month:
            weekdayLabels(row: 0, columnOffset: 0, symbols: calendar.veryShortWeekdaySymbols, idPrefix: "weekday-")
            let weeks = place(month: date, column: 0, row: 1, calendar: calendar, into: &placed)
            columns = 7
            rows = 1 + weeks
        case .year(let monthsPerRow):
            let perRow = max(1, min(12, monthsPerRow))
            let yearStart = calendar.dateInterval(of: .year, for: date)?.start ?? date
            for month in 0..<12 {
                guard let monthDate = calendar.date(byAdding: .month, value: month, to: yearStart) else { continue }
                let column = (month % perRow) * 8
                let row = (month / perRow) * 8
                labels.append(Label(
                    id: "month-\(month)",
                    column: column,
                    row: row,
                    span: 7,
                    text: monthDate.formatted(.dateTime.month(.abbreviated)),
                    isMonth: true
                ))
                _ = place(month: monthDate, column: column, row: row + 1, calendar: calendar, into: &placed)
            }
            columns = perRow * 8 - 1
            rows = Int((12 + perRow - 1) / perRow) * 8 - 1
        }

        let counts = placed.map { $0.date <= todayStart ? pages($0.date) : 0 }
        let maximum = counts.max() ?? 0
        let cells = zip(placed, counts).map { place, count in
            Cell(
                id: place.date,
                column: place.column,
                row: place.row,
                dayNumber: calendar.component(.day, from: place.date),
                pages: count,
                level: level(pages: count, goal: goal, maximum: maximum),
                isFuture: place.date > todayStart,
                isToday: place.date == todayStart,
                metGoal: goal > 0 && count >= goal
            )
        }
        return ReadingCalendarLayout(style: style, columns: columns, rows: rows, cells: cells, labels: labels)
    }

    /// Places a month's days as a calendar from `column`/`row`; returns the
    /// number of week rows used.
    private static func place(
        month: Date,
        column: Int,
        row: Int,
        calendar: Calendar,
        into placed: inout [(date: Date, column: Int, row: Int)]
    ) -> Int {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return 0 }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        var index = lead
        var day = interval.start
        while day < interval.end {
            placed.append((day, column + index % 7, row + index / 7))
            index += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return (index + 6) / 7
    }

    /// Darkness of a day: quarters of the goal when there is one, else of the
    /// busiest day shown.
    /// The cell nearest a grid position (in cells, centres at whole
    /// numbers), if one is within three quarters of a cell of it.
    static func nearestCell(in cells: [Cell], column: Double, row: Double) -> Cell? {
        let nearest = cells.min {
            hypot(Double($0.column) - column, Double($0.row) - row)
                < hypot(Double($1.column) - column, Double($1.row) - row)
        }
        guard let nearest, hypot(Double(nearest.column) - column, Double(nearest.row) - row) <= 0.75 else { return nil }
        return nearest
    }

    static func level(pages: Int, goal: Int, maximum: Int) -> Int {
        guard pages > 0 else { return 0 }
        let scale = goal > 0 ? goal : max(1, maximum)
        let fraction = Double(pages) / Double(scale)
        if goal > 0, pages >= goal { return 4 }
        return min(goal > 0 ? 3 : 4, max(1, Int((fraction * 4).rounded(.up))))
    }
}
