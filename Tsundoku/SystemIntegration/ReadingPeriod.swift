import Foundation

// Shared with the widget extension (the Activity widget lays out its weeks
// with `ReadingActivityLayout`), so this file must not use `AppState`.

enum ReadingStatsScale: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year

    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

/// A day, week, month or year.
struct ReadingPeriod: Equatable, Sendable {
    let scale: ReadingStatsScale
    let interval: DateInterval

    static func containing(_ date: Date, scale: ReadingStatsScale, calendar: Calendar) -> ReadingPeriod {
        let interval = calendar.dateInterval(of: scale.component, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
        return ReadingPeriod(scale: scale, interval: interval)
    }

    func shifted(by count: Int, calendar: Calendar) -> ReadingPeriod {
        let date = calendar.date(byAdding: scale.component, value: count, to: interval.start) ?? interval.start
        return .containing(date, scale: scale, calendar: calendar)
    }

    func contains(_ date: Date) -> Bool {
        date >= interval.start && date < interval.end
    }

    /// The days in the period, in order.
    func days(calendar: Calendar) -> [Date] {
        var days: [Date] = []
        var day = interval.start
        while day < interval.end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    func title(today: Date, calendar: Calendar) -> String {
        let current = ReadingPeriod.containing(today, scale: scale, calendar: calendar)
        let previous = current.shifted(by: -1, calendar: calendar)
        switch scale {
        case .day:
            if self == current { return "Today" }
            if self == previous { return "Yesterday" }
            return interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()
                .year(calendar.isDate(interval.start, equalTo: today, toGranularity: .year) ? .omitted : .defaultDigits))
        case .week:
            if self == current { return "This Week" }
            if self == previous { return "Last Week" }
            let last = interval.end.addingTimeInterval(-1)
            return (interval.start..<last).formatted(.interval.month(.abbreviated).day())
        case .month:
            return interval.start.formatted(.dateTime.month(.wide).year())
        case .year:
            return interval.start.formatted(.dateTime.year())
        }
    }
}
