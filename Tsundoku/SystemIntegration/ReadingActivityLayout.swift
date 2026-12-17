import Foundation

/// The callout is outside the scrolling content and stays within the
/// visible viewport, including after scrolling into the middle of a year.
enum ReadingActivityTooltipGeometry {
    static func center(column: Int, step: Double, offset: Double, viewportWidth: Double) -> Double? {
        guard viewportWidth > 0 else { return nil }
        let center = (Double(column) + 0.5) * step - offset
        guard center + step / 2 > 0, center - step / 2 < viewportWidth else { return nil }
        let half = min(132, viewportWidth) / 2
        return min(max(half, center), viewportWidth - half)
    }
}

/// Activity for the selected period: hourly AM/PM rows for Day, seven
/// columns for Week, and GitHub-style week columns for Month and Year.
struct ReadingActivityLayout: Equatable, Sendable {
    struct Cell: Identifiable, Equatable, Sendable {
        let date: Date
        let hour: Int?
        let column: Int
        let row: Int
        let pages: Int
        let level: Int
        let isFuture: Bool
        let isToday: Bool

        var id: String { "\(date.timeIntervalSince1970):\(hour.map(String.init) ?? "day")" }
    }

    struct MonthStart: Identifiable, Equatable, Sendable {
        let id: Date
        let column: Int
        let row: Int
    }

    struct ColumnLabel: Identifiable, Equatable, Sendable {
        let id: String
        let column: Int
        let text: String
    }

    let period: ReadingPeriod
    let columns: Int
    let rows: Int
    let cells: [Cell]
    let monthStarts: [MonthStart]
    let columnLabels: [ColumnLabel]
    let rowLabels: [String]
    let totalPages: Int
    let activeCells: Int
    let hasHourlyDetail: Bool

    var isHourly: Bool { period.scale == .day }
    var hourlyTotalDiffers: Bool { isHourly && totalPages != cells.reduce(0) { $0 + $1.pages } }

    static func make(
        period: ReadingPeriod,
        today: Date,
        goal: Int,
        calendar: Calendar,
        hourlyPages: [Int] = [],
        hasHourlyDetail: Bool = false,
        pages: (Date) -> Int
    ) -> ReadingActivityLayout {
        let todayStart = calendar.startOfDay(for: today)
        var placed: [(date: Date, hour: Int?, column: Int, row: Int, pages: Int, future: Bool)] = []
        var labels: [ColumnLabel] = []
        var starts: [MonthStart] = []
        let columns: Int
        let rows: Int
        let rowLabels: [String]
        let symbols = (0..<7).map { calendar.shortWeekdaySymbols[(calendar.firstWeekday - 1 + $0) % 7] }

        switch period.scale {
        case .day:
            columns = 12
            rows = 2
            rowLabels = ["AM", "PM"]
            for hour in 0..<24 {
                // Statistics aggregate repeated local hours into one bucket.
                // Keep 24 distinct hour identities even on 23/25-hour days.
                let future = period.interval.start > todayStart
                    || (period.contains(today) && hour > calendar.component(.hour, from: today))
                let count = !future && hourlyPages.indices.contains(hour) ? hourlyPages[hour] : 0
                placed.append((period.interval.start, hour, hour % 12, hour / 12, count, future))
            }
            labels = (0..<12).map { ColumnLabel(id: "hour-\($0)", column: $0, text: $0 == 0 ? "12" : String($0)) }
        case .week:
            columns = 7
            rows = 1
            rowLabels = [""]
            for (column, date) in period.days(calendar: calendar).enumerated() {
                placed.append((date, nil, column, 0, date > todayStart ? 0 : pages(date), date > todayStart))
                labels.append(ColumnLabel(id: "day-\(column)", column: column, text: symbols[column]))
            }
        case .month, .year:
            let gridStart = calendar.dateInterval(of: .weekOfYear, for: period.interval.start)?.start ?? period.interval.start
            rows = 7
            rowLabels = symbols
            for date in period.days(calendar: calendar) {
                let offset = calendar.dateComponents([.day], from: gridStart, to: date).day ?? 0
                placed.append((date, nil, offset / 7, offset % 7, date > todayStart ? 0 : pages(date), date > todayStart))
                if calendar.component(.day, from: date) == 1 {
                    starts.append(MonthStart(id: date, column: offset / 7, row: offset % 7))
                }
            }
            columns = (placed.last?.column ?? 0) + 1
            if period.scale == .month {
                // Name each week with its first date inside this month.
                labels = (0..<columns).compactMap { column in
                    guard let date = placed.first(where: { $0.column == column })?.date else { return nil }
                    return ColumnLabel(id: "week-\(column)", column: column, text: String(calendar.component(.day, from: date)))
                }
                starts = []
            } else {
                labels = starts.enumerated().compactMap { index, month in
                    let preferred = month.row == 0 ? month.column : month.column + 1
                    let next = index + 1 < starts.count ? starts[index + 1].column : columns
                    let column = next - preferred >= 2 ? preferred : month.column
                    return ColumnLabel(id: "month-\(month.id.timeIntervalSince1970)", column: column,
                                       text: month.id.formatted(.dateTime.month(.abbreviated)))
                }
            }
        }

        let maximum = placed.map(\.pages).max() ?? 0
        let cells = placed.map { item in
            Cell(date: item.date, hour: item.hour, column: item.column, row: item.row, pages: item.pages,
                 level: ReadingCalendarLayout.level(pages: item.pages, goal: period.scale == .day ? 0 : goal, maximum: maximum),
                 isFuture: item.future,
                 isToday: item.date == todayStart && (item.hour == nil || item.hour == calendar.component(.hour, from: today)))
        }
        return ReadingActivityLayout(
            period: period, columns: columns, rows: rows, cells: cells,
            monthStarts: starts.filter { $0.column > 0 || $0.row > 0 }, columnLabels: labels, rowLabels: rowLabels,
            totalPages: period.scale == .day ? pages(period.interval.start) : cells.reduce(0) { $0 + $1.pages },
            activeCells: cells.filter { !$0.isFuture && $0.pages > 0 }.count, hasHourlyDetail: hasHourlyDetail
        )
    }

    /// The last `weeks` weeks through this one, drawn like a GitHub
    /// profile: week columns, weekday rows, month names and dividers. Home's
    /// Activity card and the Activity widget fit as many weeks as their
    /// width allows.
    static func recentWeeks(
        _ weeks: Int,
        today: Date,
        goal: Int,
        calendar: Calendar,
        pages: (Date) -> Int
    ) -> ReadingActivityLayout {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)
            ?? DateInterval(start: calendar.startOfDay(for: today), duration: 7 * 86_400)
        let start = calendar.date(byAdding: .weekOfYear, value: -(max(1, weeks) - 1), to: thisWeek.start)
            ?? thisWeek.start
        // The year scale lays out week columns with month labels; the
        // interval, not the calendar year, decides which days it covers.
        let period = ReadingPeriod(scale: .year, interval: DateInterval(start: start, end: thisWeek.end))
        return make(period: period, today: today, goal: goal, calendar: calendar, pages: pages)
    }

    func cell(column: Int, row: Int) -> Cell? {
        guard (0..<columns).contains(column), (0..<rows).contains(row) else { return nil }
        return cells.first { $0.column == column && $0.row == row }
    }
}
