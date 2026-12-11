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
        /// Time in the EPUB reader, counted under Books.
        let isText: Bool
        /// A moment on the day the time was read, which can be earlier
        /// than the flush: time read before midnight belongs to that day.
        let date: Date
    }

    private var book: Book?
    private var seriesTitle = ""
    private var isText = false
    private var lastActivity: Date?
    private var pending: TimeInterval = 0

    /// Notes a position report. A gap that crosses midnight saves the part
    /// before midnight to the earlier day, so this can return two flushes.
    mutating func note(book: Book, seriesTitle: String, isText: Bool = false, at date: Date, calendar: Calendar = .current) -> [Flush] {
        guard let current = self.book, current.key == book.key else {
            let flush = take(at: lastActivity ?? date)
            self.book = book
            self.seriesTitle = seriesTitle
            self.isText = isText
            lastActivity = date
            return flush.map { [$0] } ?? []
        }
        var flushes: [Flush] = []
        if let lastActivity {
            let counted = min(max(0, date.timeIntervalSince(lastActivity)), Self.idleLimit)
            if let midnight = calendar.dateInterval(of: .day, for: lastActivity)?.end, date >= midnight {
                let beforeMidnight = min(counted, max(0, midnight.timeIntervalSince(lastActivity)))
                pending += beforeMidnight
                if let flush = take(at: lastActivity) { flushes.append(flush) }
                pending += counted - beforeMidnight
            } else {
                pending += counted
            }
        }
        lastActivity = date
        self.seriesTitle = seriesTitle
        if pending >= Self.flushInterval, let flush = take(at: date) { flushes.append(flush) }
        return flushes
    }

    /// Ends the session, returning the time not yet saved. It belongs to
    /// the day of the last report.
    mutating func end(at date: Date = .now) -> Flush? {
        let flush = take(at: lastActivity ?? date)
        book = nil
        lastActivity = nil
        pending = 0
        return flush
    }

    private mutating func take(at date: Date) -> Flush? {
        guard let book, pending >= 1 else { return nil }
        let seconds = Int(pending)
        pending -= Double(seconds)
        return Flush(book: book, seriesTitle: seriesTitle, seconds: seconds, isText: isText, date: date)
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
    /// The unscoped counts behind an edit: image pages and EPUB words, each
    /// recorded and as adjusted. Editing one kind keeps the other's edit.
    var recordedImagePages = 0
    var imagePageAdjustment = 0
    var recordedWords = 0
    var wordAdjustment = 0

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
    /// What the tap callout names: "9 AM", "Tue, Dec 8" or "March 2026".
    let detail: String
    let pages: Int
    /// The day a tap selects; `nil` for hours and months.
    let day: Date?
    let start: Date
    let isFuture: Bool
}

struct ReadingTimelinePoint: Identifiable, Equatable, Sendable {
    /// The start of the bar's hour, day or month.
    let id: Date
    let pages: Int
    let previous: Int
    let isFuture: Bool
}

struct ReadingTimeline: Equatable, Sendable {
    let scale: ReadingStatsScale
    let unit: Calendar.Component
    let start: Date
    let end: Date
    let points: [ReadingTimelinePoint]

    static func unit(for scale: ReadingStatsScale) -> Calendar.Component {
        switch scale {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        }
    }

    /// The bar containing a date.
    func point(containing date: Date, calendar: Calendar) -> ReadingTimelinePoint? {
        guard let start = calendar.dateInterval(of: unit, for: date)?.start else { return nil }
        return points.first { $0.id == start }
    }

    func points(in period: ReadingPeriod) -> [ReadingTimelinePoint] {
        points.filter { period.contains($0.id) }
    }

    func periods(calendar: Calendar) -> [ReadingPeriod] {
        var result: [ReadingPeriod] = []
        var period = ReadingPeriod.containing(start, scale: scale, calendar: calendar)
        while period.interval.start < end {
            result.append(period)
            let next = period.shifted(by: 1, calendar: calendar)
            guard next.interval.start > period.interval.start else { break }
            period = next
        }
        return result
    }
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

/// Which reading the statistics show: everything, the image reader (manga,
/// comics and PDFs), or the EPUB reader.
enum ReadingScope: String, CaseIterable, Identifiable, Sendable {
    case all, images, books
    static let storageKey = "stats.scope"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .images: "Manga & Comics"
        case .books: "Books"
        }
    }
}

/// Reading by day, built from every device's buckets and the adjustments.
/// EPUB words become pages with `wordsPerPage`, this device's page size.
struct ReadingHistory: Sendable {
    let calendar: Calendar
    let scope: ReadingScope
    let wordsPerPage: Double
    private let days: [Date: ReadingDay]

    /// One day's raw counts before they are scoped and converted.
    private struct Raw {
        var pages = 0
        var words = 0
        var hourlyPages = Array(repeating: 0, count: 24)
        var hourlyWords = Array(repeating: 0, count: 24)
        var hasHourlyPages = false
        var hasHourlyWords = false
        var seconds = 0
        var bookSeconds = 0
        var books: [ReadingBookTally] = []
        var pageAdjustment = 0
        var wordAdjustment = 0
        var adjustmentEditedAt: Date?
    }

    init(
        buckets: [ReadingStatisticsBucket],
        calendar: Calendar = .current,
        scope: ReadingScope = .all,
        wordsPerPage: Double = EPUBPageEstimate.fallbackWordsPerPage
    ) {
        self.calendar = calendar
        self.scope = scope
        self.wordsPerPage = max(1, wordsPerPage)
        var raw: [Date: Raw] = [:]
        for bucket in buckets {
            let date = calendar.startOfDay(for: bucket.day)
            var day = raw[date] ?? Raw()
            if bucket.isAdjustment {
                // Adjustment IDs come from the editing device's local
                // midnight, so edits of one date made in different time
                // zones have different IDs. Each edit is a whole-day
                // correction, so the newest wins rather than adding them.
                if let editedAt = day.adjustmentEditedAt, editedAt >= bucket.modifiedAt { continue }
                day.adjustmentEditedAt = bucket.modifiedAt
                day.pageAdjustment = bucket.pages
                day.wordAdjustment = bucket.words ?? 0
            } else {
                day.pages += bucket.pages
                day.words += bucket.words ?? 0
                day.seconds += bucket.seconds ?? 0
                day.bookSeconds += bucket.bookSeconds ?? 0
                if let hourly = bucket.hourlyPages {
                    day.hasHourlyPages = true
                    for (hour, pages) in hourly {
                        if let hour = Int(hour), (0..<24).contains(hour) { day.hourlyPages[hour] += pages }
                    }
                }
                if let hourly = bucket.hourlyWords {
                    day.hasHourlyWords = true
                    for (hour, words) in hourly {
                        if let hour = Int(hour), (0..<24).contains(hour) { day.hourlyWords[hour] += words }
                    }
                }
                day.books += bucket.books.map { Array($0.values) } ?? []
            }
            raw[date] = day
        }
        let wordsPerPage = self.wordsPerPage
        self.days = raw.reduce(into: [:]) { days, entry in
            days[entry.key] = Self.day(entry.value, date: entry.key, scope: scope, wordsPerPage: wordsPerPage)
        }
    }

    private static func day(_ raw: Raw, date: Date, scope: ReadingScope, wordsPerPage: Double) -> ReadingDay {
        let bookPages = EPUBPageEstimate.pages(words: raw.words, wordsPerPage: wordsPerPage)
        // Book pages by hour add up to the day's book pages.
        let bookHourly = EPUBPageEstimate.apportion(raw.hourlyWords, wordsPerPage: wordsPerPage)
        let editedBookPages = EPUBPageEstimate.pages(words: raw.words + raw.wordAdjustment, wordsPerPage: wordsPerPage)
        let books = raw.books.compactMap { tally -> ReadingBookTally? in
            switch (scope, tally.isText) {
            case (.images, true), (.books, false): return nil
            case (_, true):
                var converted = tally
                converted.pages = EPUBPageEstimate.pages(words: tally.words ?? 0, wordsPerPage: wordsPerPage)
                return converted
            default: return tally
            }
        }
        var day = ReadingDay(date: date)
        day.books = books
        let imageTotal = max(0, raw.pages + raw.pageAdjustment)
        let bookTotal = max(0, editedBookPages)
        switch scope {
        case .images:
            day.recordedPages = raw.pages
            day.adjustment = imageTotal - raw.pages
            day.seconds = max(0, raw.seconds - raw.bookSeconds)
            day.hourlyPages = raw.hourlyPages
            day.hasHourlyDetail = raw.hasHourlyPages
        case .books:
            day.recordedPages = bookPages
            day.adjustment = bookTotal - bookPages
            day.seconds = raw.bookSeconds
            day.hourlyPages = bookHourly
            day.hasHourlyDetail = raw.hasHourlyWords
        case .all:
            // Each kind's edit is clamped on its own before they are added.
            day.recordedPages = raw.pages + bookPages
            day.adjustment = imageTotal + bookTotal - day.recordedPages
            day.seconds = raw.seconds
            day.hourlyPages = zip(raw.hourlyPages, bookHourly).map(+)
            day.hasHourlyDetail = raw.hasHourlyPages || raw.hasHourlyWords
        }
        day.recordedWords = raw.words
        day.wordAdjustment = raw.wordAdjustment
        day.recordedImagePages = raw.pages
        day.imagePageAdjustment = raw.pageAdjustment
        return day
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
                    detail: start.formatted(.dateTime.hour()),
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
                    detail: date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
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
                    detail: start.formatted(.dateTime.month(.wide).year()),
                    pages: pages,
                    day: nil,
                    start: start,
                    isFuture: start > now
                )
            }
        }
    }

    /// Every bar of a scrolling chart: hours for Day (the last 62 days),
    /// days for Week and Month, months for Year, from the first reading to
    /// the end of the current period. `previous` is the same bar one period
    /// earlier, for the comparison bars.
    func timeline(scale: ReadingStatsScale, today: Date, including selectedDate: Date? = nil) -> ReadingTimeline {
        let current = ReadingPeriod.containing(today, scale: scale, calendar: calendar)
        var first = firstDay ?? today
        if scale == .day {
            first = max(first, calendar.date(byAdding: .day, value: -61, to: calendar.startOfDay(for: today)) ?? first)
        }
        // Keep the usual hourly timeline small, but include older dates
        // reached through the arrows or by changing scale from a past period.
        if let selectedDate { first = min(first, selectedDate) }
        let start = ReadingPeriod.containing(min(first, today), scale: scale, calendar: calendar).interval.start
        let end = current.interval.end
        let unit = ReadingTimeline.unit(for: scale)
        var points: [ReadingTimelinePoint] = []
        var seenHours: [Date: Set<Int>] = [:]
        var date = start
        while date < end {
            var previousDate = calendar.date(byAdding: scale.component, value: -1, to: date)
            // A short previous month has no counterpart for its missing
            // days. Calendar arithmetic otherwise repeats its final day.
            if scale == .month, let previous = previousDate,
               calendar.component(.day, from: previous) != calendar.component(.day, from: date) {
                previousDate = nil
            }
            // Buckets aggregate both occurrences of a repeated local hour.
            // Show that total once rather than doubling it at the DST fold.
            let repeatsHour = scale == .day && !seenHours[calendar.startOfDay(for: date), default: []]
                .insert(calendar.component(.hour, from: date)).inserted
            points.append(ReadingTimelinePoint(
                id: date,
                pages: repeatsHour ? 0 : pages(in: unit, at: date),
                previous: repeatsHour ? 0 : previousDate.map { pages(in: unit, at: $0) } ?? 0,
                isFuture: date > today
            ))
            guard let next = calendar.date(byAdding: unit, value: 1, to: date), next > date else { break }
            date = next
        }
        return ReadingTimeline(scale: scale, unit: unit, start: start, end: end, points: points)
    }

    private func pages(in unit: Calendar.Component, at date: Date) -> Int {
        switch unit {
        case .hour:
            return day(date).hourlyPages[calendar.component(.hour, from: date)]
        case .month:
            guard let interval = calendar.dateInterval(of: .month, for: date) else { return 0 }
            return ReadingPeriod(scale: .month, interval: interval).days(calendar: calendar)
                .reduce(0) { $0 + pages(on: $1) }
        default:
            return pages(on: date)
        }
    }

    /// The same selected period as the chart and summary above it.
    func activityLayout(for period: ReadingPeriod, today: Date, goal: Int) -> ReadingActivityLayout {
        let selected = day(period.interval.start)
        return ReadingActivityLayout.make(
            period: period, today: today, goal: goal, calendar: calendar,
            hourlyPages: selected.hourlyPages, hasHourlyDetail: selected.hasHourlyDetail
        ) { pages(on: $0) }
    }

    private static func hourLabel(_ hour: Int, calendar: Calendar) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = calendar.date(from: components) ?? .now
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)))
    }

    /// The calendar heatmap for a period: a week, the month (for a day or
    /// a month), or the year.
    func calendarLayout(for period: ReadingPeriod, goal: Int, today: Date, monthsPerRow: Int) -> ReadingCalendarLayout {
        let style: ReadingCalendarLayout.Style = switch period.scale {
        case .day, .month: .month
        case .week: .week
        case .year: .year(monthsPerRow: monthsPerRow)
        }
        return ReadingCalendarLayout.make(
            style: style,
            containing: period.interval.start,
            today: today,
            goal: goal,
            calendar: calendar,
            pages: { pages(on: $0) }
        )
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
