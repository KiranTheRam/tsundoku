import Foundation

/// Counts reading time from a reader's position reports. Time between two
/// reports counts up to `idleLimit`, so a reader left open does not keep
/// adding time. Pending time is handed back in whole seconds to be saved.
struct ReadingTimeMeter {
    static let idleLimit: TimeInterval = 5 * 60
    /// Save at least this often while reading continues.
    static let flushInterval: TimeInterval = 60

    struct Flush {
        let book: Book
        let seriesTitle: String
        let seconds: Int
    }

    private var book: Book?
    private var seriesTitle = ""
    private var lastActivity: Date?
    private var pending: TimeInterval = 0

    mutating func note(book: Book, seriesTitle: String, at date: Date) -> Flush? {
        guard let current = self.book, current.key == book.key else {
            let flush = take()
            self.book = book
            self.seriesTitle = seriesTitle
            lastActivity = date
            return flush
        }
        if let lastActivity {
            pending += min(max(0, date.timeIntervalSince(lastActivity)), Self.idleLimit)
        }
        lastActivity = date
        self.seriesTitle = seriesTitle
        return pending >= Self.flushInterval ? take() : nil
    }

    mutating func end() -> Flush? {
        let flush = take()
        book = nil
        lastActivity = nil
        pending = 0
        return flush
    }

    private mutating func take() -> Flush? {
        guard let book, pending >= 1 else { return nil }
        let seconds = Int(pending)
        pending -= Double(seconds)
        return Flush(book: book, seriesTitle: seriesTitle, seconds: seconds)
    }
}

/// One calendar day of reading across devices, with its manual adjustment.
struct ReadingDay: Equatable, Sendable {
    let date: Date
    var recordedPages = 0
    var adjustment = 0
    var seconds = 0
    var hourlyPages = Array(repeating: 0, count: 24)
    var hasHourlyDetail = false
    var books: [ReadingBookTally] = []

    var pages: Int { max(0, recordedPages + adjustment) }
    var isEdited: Bool { adjustment != 0 }
}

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

    /// Weeks the heatmap shows, ending with the period (a year shows itself).
    var heatmapWeeks: Int {
        switch self {
        case .day: 5
        case .week: 13
        case .month: 26
        case .year: 53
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

struct ReadingChartBar: Identifiable, Equatable, Sendable {
    /// The bar's position, so bars morph between scales.
    let id: Int
    let label: String
    let pages: Int
    /// The day a tap selects; `nil` for hours and months.
    let day: Date?
    let start: Date
    let isFuture: Bool
}

struct ReadingHeatmapCell: Identifiable, Equatable, Sendable {
    let id: Date
    let column: Int
    let row: Int
    let pages: Int
    /// 0 (none) to 4.
    let level: Int
    let isInPeriod: Bool
    let isFuture: Bool
    let metGoal: Bool
}

struct ReadingHeatmapMonthLabel: Identifiable, Equatable, Sendable {
    let id: Date
    let column: Int
    let title: String
}

struct ReadingHeatmapLayout: Equatable, Sendable {
    let columns: Int
    let cells: [ReadingHeatmapCell]
    let monthLabels: [ReadingHeatmapMonthLabel]
}

struct ReadingPeriodSummary: Equatable, Sendable {
    var pages = 0
    var seconds = 0
    var activeDays = 0
    /// Days of the period up to today.
    var elapsedDays = 0
    var bestDay: (date: Date, pages: Int)?
    var goalDays = 0
    var pagesPerHour: Double?

    var averagePerDay: Double { elapsedDays > 0 ? Double(pages) / Double(elapsedDays) : 0 }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pages == rhs.pages && lhs.seconds == rhs.seconds && lhs.activeDays == rhs.activeDays
            && lhs.elapsedDays == rhs.elapsedDays && lhs.bestDay?.date == rhs.bestDay?.date
            && lhs.bestDay?.pages == rhs.bestDay?.pages && lhs.goalDays == rhs.goalDays
            && lhs.pagesPerHour == rhs.pagesPerHour
    }
}

struct ReadingTitleTotal: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let serverID: String
    let seriesID: String
    let pages: Int
    let seconds: Int
}

struct ReadingStreaks: Equatable, Sendable {
    let current: Int
    let longest: Int
}

/// Reading by day, built from every device's buckets and the adjustments.
struct ReadingHistory: Sendable {
    let calendar: Calendar
    private let days: [Date: ReadingDay]

    init(buckets: [ReadingStatisticsBucket], calendar: Calendar = .current) {
        self.calendar = calendar
        var days: [Date: ReadingDay] = [:]
        for bucket in buckets {
            let date = calendar.startOfDay(for: bucket.day)
            var day = days[date] ?? ReadingDay(date: date)
            if bucket.isAdjustment {
                day.adjustment += bucket.pages
            } else {
                day.recordedPages += bucket.pages
                day.seconds += bucket.seconds ?? 0
                if let hourly = bucket.hourlyPages {
                    day.hasHourlyDetail = true
                    for (hour, pages) in hourly {
                        if let hour = Int(hour), (0..<24).contains(hour) { day.hourlyPages[hour] += pages }
                    }
                }
                day.books += bucket.books.map { Array($0.values) } ?? []
            }
            days[date] = day
        }
        self.days = days
    }

    func day(_ date: Date) -> ReadingDay {
        let start = calendar.startOfDay(for: date)
        return days[start] ?? ReadingDay(date: start)
    }

    func pages(on date: Date) -> Int { day(date).pages }

    var firstDay: Date? {
        days.values.filter { $0.pages > 0 }.map(\.date).min()
    }

    func streaks(today: Date) -> ReadingStreaks {
        let start = calendar.startOfDay(for: today)
        var current = 0
        var cursor = pages(on: start) > 0 ? start : calendar.date(byAdding: .day, value: -1, to: start) ?? start
        while pages(on: cursor) > 0 {
            current += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        var longest = 0
        var run = 0
        var previous: Date?
        for date in days.values.filter({ $0.pages > 0 }).map(\.date).sorted() {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == date {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previous = date
        }
        return ReadingStreaks(current: current, longest: max(longest, current))
    }

    func summary(for period: ReadingPeriod, goal: Int, today: Date) -> ReadingPeriodSummary {
        var summary = ReadingPeriodSummary()
        var timedPages = 0
        var timedSeconds = 0
        let end = calendar.startOfDay(for: today)
        for date in period.days(calendar: calendar) where date <= end {
            let day = day(date)
            summary.elapsedDays += 1
            summary.pages += day.pages
            summary.seconds += day.seconds
            if day.pages > 0 { summary.activeDays += 1 }
            if goal > 0, day.pages >= goal { summary.goalDays += 1 }
            if day.pages > (summary.bestDay?.pages ?? 0) { summary.bestDay = (date, day.pages) }
            for book in day.books where book.seconds > 0 {
                timedPages += book.pages
                timedSeconds += book.seconds
            }
        }
        if timedSeconds >= 60, timedPages > 0 {
            summary.pagesPerHour = Double(timedPages) / (Double(timedSeconds) / 3600)
        }
        return summary
    }

    func chartBars(for period: ReadingPeriod, today: Date) -> [ReadingChartBar] {
        let now = today
        switch period.scale {
        case .day:
            let day = day(period.interval.start)
            return (0..<24).map { hour in
                let start = calendar.date(byAdding: .hour, value: hour, to: period.interval.start) ?? period.interval.start
                return ReadingChartBar(
                    id: hour,
                    label: Self.hourLabel(hour, calendar: calendar),
                    pages: day.hourlyPages[hour],
                    day: nil,
                    start: start,
                    isFuture: start > now
                )
            }
        case .week, .month:
            return period.days(calendar: calendar).enumerated().map { index, date in
                ReadingChartBar(
                    id: index,
                    label: period.scale == .week
                        ? date.formatted(.dateTime.weekday(.narrow))
                        : date.formatted(.dateTime.day()),
                    pages: pages(on: date),
                    day: date,
                    start: date,
                    isFuture: date > now
                )
            }
        case .year:
            return (0..<12).compactMap { month in
                guard let start = calendar.date(byAdding: .month, value: month, to: period.interval.start),
                      let interval = calendar.dateInterval(of: .month, for: start) else { return nil }
                let monthPeriod = ReadingPeriod(scale: .month, interval: interval)
                let pages = monthPeriod.days(calendar: calendar).reduce(0) { $0 + self.pages(on: $1) }
                return ReadingChartBar(
                    id: month,
                    label: start.formatted(.dateTime.month(.narrow)),
                    pages: pages,
                    day: nil,
                    start: start,
                    isFuture: start > now
                )
            }
        }
    }

    private static func hourLabel(_ hour: Int, calendar: Calendar) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = calendar.date(from: components) ?? .now
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)))
    }

    /// A GitHub-style grid: one column per week, one row per weekday.
    func heatmap(for period: ReadingPeriod, goal: Int, today: Date) -> ReadingHeatmapLayout {
        let todayStart = calendar.startOfDay(for: today)
        let lastDay = calendar.date(byAdding: .day, value: -1, to: period.interval.end) ?? period.interval.start
        let lastWeek = calendar.dateInterval(of: .weekOfYear, for: lastDay)?.start ?? lastDay
        let firstWeek: Date
        if period.scale == .year {
            firstWeek = calendar.dateInterval(of: .weekOfYear, for: period.interval.start)?.start ?? period.interval.start
        } else {
            firstWeek = calendar.date(byAdding: .weekOfYear, value: -(period.scale.heatmapWeeks - 1), to: lastWeek) ?? lastWeek
        }
        var dates: [Date] = []
        var cursor = firstWeek
        let windowEnd = calendar.date(byAdding: .weekOfYear, value: 1, to: lastWeek) ?? lastWeek
        while cursor < windowEnd {
            if period.scale != .year || period.contains(cursor) { dates.append(cursor) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        let maximum = dates.filter { $0 <= todayStart }.map { pages(on: $0) }.max() ?? 0
        var monthLabels: [ReadingHeatmapMonthLabel] = []
        var lastLabelColumn = -3
        var cells: [ReadingHeatmapCell] = []
        for date in dates {
            let column = calendar.dateComponents([.weekOfYear], from: firstWeek, to: date).weekOfYear ?? 0
            let row = (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
            let pages = date <= todayStart ? pages(on: date) : 0
            cells.append(ReadingHeatmapCell(
                id: date,
                column: column,
                row: row,
                pages: pages,
                level: Self.level(pages: pages, goal: goal, maximum: maximum),
                isInPeriod: period.contains(date),
                isFuture: date > todayStart,
                metGoal: goal > 0 && pages >= goal
            ))
            // Label a column when a month starts in it, as GitHub does.
            if calendar.component(.day, from: date) == 1, column - lastLabelColumn >= 3 {
                monthLabels.append(ReadingHeatmapMonthLabel(
                    id: date, column: column, title: date.formatted(.dateTime.month(.abbreviated))
                ))
                lastLabelColumn = column
            }
        }
        let columns = (cells.map(\.column).max() ?? 0) + 1
        return ReadingHeatmapLayout(columns: columns, cells: cells, monthLabels: monthLabels)
    }

    static func level(pages: Int, goal: Int, maximum: Int) -> Int {
        guard pages > 0 else { return 0 }
        let scale = goal > 0 ? goal : max(1, maximum)
        let fraction = Double(pages) / Double(scale)
        return min(4, max(1, Int((fraction * 4).rounded(.up))))
    }

    func topSeries(in period: ReadingPeriod, limit: Int = 5) -> [ReadingTitleTotal] {
        top(in: period, limit: limit, key: \.seriesKey) { books in
            let first = books[0]
            let titles = Set(books.map(\.bookID))
            return (first.seriesTitle, titles.count == 1 ? first.bookTitle : "\(titles.count) books")
        }
    }

    func topBooks(in period: ReadingPeriod, limit: Int = 5) -> [ReadingTitleTotal] {
        top(in: period, limit: limit, key: \.key) { books in
            // Book titles are often just "Volume 17", so lead with the series.
            let lines = ReaderTitleLines.image(seriesTitle: books[0].seriesTitle, bookTitle: books[0].bookTitle)
            return (lines.primary, lines.secondary)
        }
    }

    private func top(
        in period: ReadingPeriod,
        limit: Int,
        key: KeyPath<ReadingBookTally, String>,
        titles: ([ReadingBookTally]) -> (String, String?)
    ) -> [ReadingTitleTotal] {
        let books = period.days(calendar: calendar).flatMap { day($0).books }
        return Dictionary(grouping: books, by: { $0[keyPath: key] })
            .map { id, books in
                // The newest titles win; tallies from later days come last.
                let (title, subtitle) = titles(books.reversed())
                return ReadingTitleTotal(
                    id: id,
                    title: title,
                    subtitle: subtitle,
                    serverID: books[0].serverID,
                    seriesID: books[0].seriesID,
                    pages: books.reduce(0) { $0 + $1.pages },
                    seconds: books.reduce(0) { $0 + $1.seconds }
                )
            }
            .filter { $0.pages > 0 || $0.seconds > 0 }
            .sorted {
                if $0.pages != $1.pages { return $0.pages > $1.pages }
                if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            .prefix(limit)
            .map { $0 }
    }
}
