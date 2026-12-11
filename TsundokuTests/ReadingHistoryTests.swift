import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@Suite("Reading history")
struct ReadingHistoryTests {
    private static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar().date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private static func bucket(
        _ day: Date, device: String, pages: Int, modifiedAt: Date? = nil,
        seconds: Int? = nil, hourly: [String: Int]? = nil
    ) -> ReadingStatisticsBucket {
        let start = calendar().startOfDay(for: day)
        return ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.bucketID(day: start, deviceID: device),
            day: start, deviceID: device, pages: pages, modifiedAt: modifiedAt ?? day,
            seconds: seconds, hourlyPages: hourly
        )
    }

    private static func book(_ id: String = "book") -> Book {
        let serverID = ServerID()
        return Book(
            key: BookKey(serverID: serverID, remoteID: id),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: "Volume 1", number: "1", numberSort: 1, sizeBytes: 0, fileHash: "hash",
            mediaType: "application/zip", pageCount: 100, readPage: nil, completed: false,
            readProgressModifiedAt: nil, lastModified: nil
        )
    }

    @Test("Days combine devices and the newest adjustment, never below zero")
    func daysCombineDevicesAndAdjustments() {
        let day = Self.date(2026, 12, 10)
        let older = Self.bucket(day, device: ReadingStatisticsPolicy.adjustmentDeviceID, pages: 40, modifiedAt: Self.date(2026, 12, 10, hour: 13))
        let newer = Self.bucket(day, device: ReadingStatisticsPolicy.adjustmentDeviceID, pages: -4, modifiedAt: Self.date(2026, 12, 10, hour: 14))
        let merged = ReadingStatisticsPolicy.merge(
            [Self.bucket(day, device: "phone", pages: 10), newer],
            [Self.bucket(day, device: "tablet", pages: 5), older]
        )
        let history = ReadingHistory(buckets: merged, calendar: Self.calendar())
        #expect(history.day(day).recordedPages == 15)
        #expect(history.day(day).adjustment == -4)
        #expect(history.pages(on: day) == 11)

        let tooLow = Self.bucket(day, device: ReadingStatisticsPolicy.adjustmentDeviceID, pages: -100, modifiedAt: Self.date(2026, 12, 11))
        let clamped = ReadingHistory(buckets: ReadingStatisticsPolicy.merge(merged, [tooLow]), calendar: Self.calendar())
        #expect(clamped.pages(on: day) == 0)
    }

    @Test("The whole history is kept, and only the Keychain mirror is trimmed")
    func historyIsRetained() {
        let now = Self.date(2026, 12, 10)
        let old = Self.bucket(Self.date(2025, 3, 1), device: "phone", pages: 9)
        let recent = Self.bucket(now, device: "phone", pages: 3)
        #expect(ReadingStatisticsPolicy.merge([old], [recent], now: now, calendar: Self.calendar()).count == 2)
        let mirror = ReadingStatisticsPolicy.merge([old], [recent], retainingDays: ReadingStatisticsPolicy.mirrorRetentionDays, now: now, calendar: Self.calendar())
        #expect(mirror == [recent])
    }

    @Test("Streaks count back from today, or from yesterday before reading today")
    func streaks() {
        let buckets = [
            Self.bucket(Self.date(2026, 12, 1), device: "phone", pages: 1),
            Self.bucket(Self.date(2026, 12, 2), device: "phone", pages: 1),
            Self.bucket(Self.date(2026, 12, 3), device: "phone", pages: 1),
            Self.bucket(Self.date(2026, 12, 4), device: "phone", pages: 1),
            Self.bucket(Self.date(2026, 12, 8), device: "phone", pages: 2),
            Self.bucket(Self.date(2026, 12, 9), device: "tablet", pages: 2),
        ]
        let history = ReadingHistory(buckets: buckets, calendar: Self.calendar())
        #expect(history.streaks(today: Self.date(2026, 12, 10)) == ReadingStreaks(current: 2, longest: 4))
        #expect(history.streaks(today: Self.date(2026, 12, 9)) == ReadingStreaks(current: 2, longest: 4))
        #expect(history.streaks(today: Self.date(2026, 12, 11)) == ReadingStreaks(current: 0, longest: 4))
    }

    @Test("Chart bars follow the scale: hours, days and months")
    func chartBars() {
        let calendar = Self.calendar()
        let day = Self.date(2026, 12, 10)
        let history = ReadingHistory(buckets: [
            Self.bucket(day, device: "phone", pages: 7, hourly: ["9": 4, "21": 3]),
            Self.bucket(Self.date(2026, 2, 3), device: "phone", pages: 11),
        ], calendar: calendar)
        let today = Self.date(2026, 12, 31)
        let hours = history.chartBars(for: .containing(day, scale: .day, calendar: calendar), today: today)
        #expect(hours.count == 24)
        #expect(hours[9].pages == 4 && hours[21].pages == 3)
        let week = history.chartBars(for: .containing(day, scale: .week, calendar: calendar), today: today)
        #expect(week.count == 7)
        #expect(week.first { $0.day == calendar.startOfDay(for: day) }?.pages == 7)
        #expect(history.chartBars(for: .containing(day, scale: .month, calendar: calendar), today: today).count == 31)
        let year = history.chartBars(for: .containing(day, scale: .year, calendar: calendar), today: today)
        #expect(year.count == 12)
        #expect(year[1].pages == 11 && year[11].pages == 7)
    }

    @Test("The calendar heatmap is a week row, a month calendar or twelve month calendars")
    func calendarLayout() throws {
        let calendar = Self.calendar()
        let day = Self.date(2026, 12, 10) // a Thursday; December 1 is a Tuesday
        let start = calendar.startOfDay(for: day)
        let history = ReadingHistory(buckets: [Self.bucket(day, device: "phone", pages: 20)], calendar: calendar)
        func layout(_ scale: ReadingStatsScale, goal: Int = 0, perRow: Int = 4) -> ReadingCalendarLayout {
            history.calendarLayout(for: .containing(day, scale: scale, calendar: calendar), goal: goal, today: day, monthsPerRow: perRow)
        }

        let week = layout(.week)
        #expect(week.columns == 7 && week.rows == 2)
        #expect(week.cells.count == 7 && week.labels.count == 7)
        let weekCell = try #require(week.cells.first { $0.id == start })
        #expect(weekCell.column == 4 && weekCell.row == 1 && weekCell.level == 4 && weekCell.isToday)
        #expect(week.cells.filter(\.isFuture).count == 2)
        #expect(week.showsDayNumbers)

        let month = layout(.month)
        #expect(month.columns == 7 && month.rows == 6) // weekday row and five weeks
        #expect(month.cells.count == 31)
        #expect(month.cells.first?.column == 2 && month.cells.first?.row == 1)
        let monthCell = try #require(month.cells.first { $0.id == start })
        #expect(monthCell.column == 4 && monthCell.row == 2 && monthCell.dayNumber == 10)
        #expect(layout(.day).cells.count == 31) // the Day view shows its month

        let year = layout(.year, goal: 40)
        #expect(year.isYear && !year.showsDayNumbers)
        #expect(year.cells.count == 365)
        #expect(year.labels.filter(\.isMonth).count == 12)
        #expect(year.columns == 31 && year.rows == 23)
        let yearCell = try #require(year.cells.first { $0.id == start })
        #expect(yearCell.column == 28 && yearCell.row == 18 && yearCell.level == 2 && !yearCell.metGoal)
        #expect(layout(.year, perRow: 6).columns == 47)

        // Taps pick the nearest past day; future days and far taps pick none.
        #expect(ReadingCalendarLayout.nearestCell(in: year.cells, column: 28.4, row: 17.7)?.id == start)
        #expect(ReadingCalendarLayout.nearestCell(in: year.cells, column: 7, row: 3) == nil) // the gap between months
        #expect(ReadingCalendarLayout.nearestCell(in: year.cells, column: 40, row: 40) == nil)

        #expect(ReadingCalendarLayout.level(pages: 0, goal: 10, maximum: 50) == 0)
        #expect(ReadingCalendarLayout.level(pages: 1, goal: 10, maximum: 50) == 1)
        #expect(ReadingCalendarLayout.level(pages: 10, goal: 10, maximum: 50) == 4)
        #expect(ReadingCalendarLayout.level(pages: 26, goal: 0, maximum: 50) == 3)
    }

    @Test("Full heatmap colour is reserved for meeting the daily goal")
    func goalColourThreshold() {
        for pages in 1..<20 {
            #expect(ReadingCalendarLayout.level(pages: pages, goal: 20, maximum: 100) < 4)
        }
        for pages in [20, 21, 100] {
            #expect(ReadingCalendarLayout.level(pages: pages, goal: 20, maximum: 100) == 4)
        }
        #expect(ReadingCalendarLayout.level(pages: 16, goal: 0, maximum: 20) == 4)
        #expect(ReadingCalendarLayout.level(pages: 0, goal: 20, maximum: 100) == 0)
    }

    @Test("Activity tooltips stay inside either viewport edge after scrolling")
    func activityTooltipViewport() throws {
        #expect(ReadingActivityTooltipGeometry.center(column: 31, step: 14, offset: 430, viewportWidth: 320) == 66)
        #expect(ReadingActivityTooltipGeometry.center(column: 30, step: 14, offset: 430, viewportWidth: 320) == 66)
        #expect(ReadingActivityTooltipGeometry.center(column: 52, step: 14, offset: 430, viewportWidth: 320) == 254)
        #expect(ReadingActivityTooltipGeometry.center(column: 40, step: 14, offset: 430, viewportWidth: 320) == 137)
        #expect(ReadingActivityTooltipGeometry.center(column: 0, step: 14, offset: 430, viewportWidth: 320) == nil)
        #expect(ReadingActivityTooltipGeometry.center(column: 0, step: 14, offset: 0, viewportWidth: 100) == 50)
        #expect(ReadingActivityTooltipGeometry.center(column: 0, step: 14, offset: 0, viewportWidth: 0) == nil)
    }

    @Test("Widget streaks expire after a missed day without truncating long streaks")
    func widgetStreakExpiry() throws {
        let calendar = Self.calendar()
        let last = Self.date(2026, 12, 31)
        let snapshot = ReadingStatistics(pagesToday: 4, pagesThisWeek: 4,
            recentDays: [DailyReadingStatistics(date: calendar.startOfDay(for: last), pages: 4)],
            currentStreak: 500, longestStreak: 500)
        #expect(snapshot.activeStreak(on: last, calendar: calendar) == 500)
        #expect(snapshot.activeStreak(on: Self.date(2027, 1, 1), calendar: calendar) == 500)
        #expect(snapshot.activeStreak(on: Self.date(2027, 1, 2), calendar: calendar) == 0)
        let legacy = ReadingStatistics(pagesToday: 4, pagesThisWeek: 4,
            currentWeek: [DailyReadingStatistics(date: last, pages: 4)], currentStreak: 5)
        #expect(legacy.activeStreak(on: Self.date(2027, 1, 2), calendar: calendar) == 0)
        let decoded = try JSONDecoder().decode(ReadingStatistics.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.activeStreak(on: Self.date(2027, 1, 1), calendar: calendar) == 500)
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let sunday = try #require(local.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let saturday = try #require(local.date(byAdding: .day, value: -1, to: sunday))
        let fold = ReadingStatistics(pagesToday: 1, pagesThisWeek: 1,
            recentDays: [DailyReadingStatistics(date: saturday, pages: 1)], currentStreak: 8)
        #expect(fold.activeStreak(on: sunday, calendar: local) == 8)
        #expect(fold.activeStreak(on: try #require(local.date(byAdding: .day, value: 1, to: sunday)), calendar: local) == 0)
    }

    @Test("The chart timeline runs from the first reading to the end of this period, with the period before")
    func timeline() throws {
        let calendar = Self.calendar()
        let today = Self.date(2026, 12, 10, hour: 15)
        let history = ReadingHistory(buckets: [
            Self.bucket(Self.date(2026, 10, 20), device: "phone", pages: 9, hourly: ["20": 9]),
            Self.bucket(Self.date(2026, 11, 10), device: "phone", pages: 5),
            Self.bucket(Self.date(2026, 12, 10), device: "phone", pages: 12, hourly: ["14": 12]),
        ], calendar: calendar)

        let month = history.timeline(scale: .month, today: today)
        #expect(month.unit == .day)
        #expect(month.start == Self.date(2026, 10, 1, hour: 0) && month.end == Self.date(2027, 1, 1, hour: 0))
        #expect(month.points.count == 31 + 30 + 31)
        let months = month.periods(calendar: calendar)
        #expect(months.map { calendar.component(.month, from: $0.interval.start) } == [10, 11, 12])
        #expect(months.map { month.points(in: $0).count } == [31, 30, 31])
        let december10 = try #require(month.point(containing: today, calendar: calendar))
        #expect(december10.pages == 12 && december10.previous == 5 && !december10.isFuture)
        #expect(month.points.last?.isFuture == true)
        #expect(month.points(in: .containing(today, scale: .month, calendar: calendar)).count == 31)

        let week = history.timeline(scale: .week, today: today)
        #expect(week.start == Self.date(2026, 10, 18, hour: 0)) // the Sunday before the first reading
        #expect(week.points.count % 7 == 0)

        let year = history.timeline(scale: .year, today: today)
        #expect(year.unit == .month && year.points.count == 12)
        #expect(year.points[11].pages == 12 && year.points[10].pages == 5 && year.points[9].pages == 9)

        let day = history.timeline(scale: .day, today: today)
        #expect(day.unit == .hour)
        // Day keeps the last 62 days: from October 10 to the end of today.
        #expect(day.start == Self.date(2026, 10, 20, hour: 0))
        #expect(day.point(containing: Self.date(2026, 12, 10, hour: 14), calendar: calendar)?.pages == 12)
        #expect(day.point(containing: Self.date(2026, 10, 21, hour: 20), calendar: calendar)?.previous == 9)
    }

    @Test("The hourly chart includes historical dates selected outside its initial window")
    func historicalHourlyTimeline() throws {
        let calendar = Self.calendar()
        let today = Self.date(2026, 12, 10)
        let oldDay = Self.date(2026, 3, 1)
        let history = ReadingHistory(buckets: [
            Self.bucket(oldDay, device: "phone", pages: 9, hourly: ["14": 9]),
        ], calendar: calendar)
        let initial = history.timeline(scale: .day, today: today)
        #expect(initial.point(containing: oldDay, calendar: calendar) == nil)
        let timeline = history.timeline(scale: .day, today: today, including: oldDay)
        let selected = ReadingPeriod.containing(oldDay, scale: .day, calendar: calendar)
        #expect(timeline.points(in: selected).count == 24)
        #expect(timeline.periods(calendar: calendar).contains(selected))
        #expect(timeline.points(in: selected).reduce(0) { $0 + $1.pages } == 9)
        #expect(timeline.end == initial.end)
    }

    @Test("Month comparisons leave missing days empty instead of repeating February's last day")
    func shortMonthComparison() throws {
        let calendar = Self.calendar()
        let history = ReadingHistory(buckets: [
            Self.bucket(Self.date(2026, 2, 28), device: "phone", pages: 17),
        ], calendar: calendar)
        let today = Self.date(2026, 3, 31)
        let timeline = history.timeline(scale: .month, today: today)
        let march = timeline.points(in: .containing(today, scale: .month, calendar: calendar))
        #expect(march.reduce(0) { $0 + $1.previous } == 17)
        #expect(march.suffix(3).allSatisfy { $0.previous == 0 })
    }

    @Test("A repeated daylight-saving hour shows its aggregated pages only once")
    func repeatedHourTimeline() throws {
        var calendar = Self.calendar()
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12)))
        let start = calendar.startOfDay(for: today)
        let bucket = ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.bucketID(day: start, deviceID: "phone"),
            day: start, deviceID: "phone", pages: 13, modifiedAt: today, hourlyPages: ["1": 13]
        )
        let history = ReadingHistory(buckets: [bucket], calendar: calendar)
        let timeline = history.timeline(scale: .day, today: today)
        let points = timeline.points(in: .containing(today, scale: .day, calendar: calendar))
        #expect(points.count == 25)
        #expect(points.filter { calendar.component(.hour, from: $0.id) == 1 }.count == 2)
        #expect(points.reduce(0) { $0 + $1.pages } == 13)
    }

    @Test("Activity follows the selected day, week, month and calendar year")
    func activityPeriods() throws {
        let calendar = Self.calendar()
        let today = Self.date(2026, 12, 10)
        let history = ReadingHistory(buckets: [
            Self.bucket(today, device: "phone", pages: 20, hourly: ["9": 5, "11": 15]),
            Self.bucket(Self.date(2026, 3, 1), device: "phone", pages: 40),
            Self.bucket(Self.date(2025, 12, 31), device: "phone", pages: 100),
        ], calendar: calendar)
        for scale in ReadingStatsScale.allCases {
            let period = ReadingPeriod.containing(today, scale: scale, calendar: calendar)
            let layout = history.activityLayout(for: period, today: today, goal: 40)
            #expect(layout.period == period)
            #expect(layout.cells.allSatisfy { period.contains($0.date) })
            #expect(Set(layout.cells.map(\.id)).count == layout.cells.count)
            #expect(layout.cell(column: -1, row: 0) == nil)
            #expect(layout.cell(column: layout.columns, row: 0) == nil)
            #expect(layout.cell(column: 0, row: layout.rows) == nil)
            switch scale {
            case .day:
                #expect(layout.columns == 12 && layout.rows == 2 && layout.cells.count == 24)
                #expect(layout.rowLabels == ["AM", "PM"])
                #expect(layout.cell(column: 9, row: 0)?.pages == 5)
                #expect(layout.cell(column: 11, row: 0)?.pages == 15)
                #expect(layout.cell(column: 1, row: 1)?.isFuture == true)
                #expect(layout.totalPages == 20 && layout.activeCells == 2 && layout.hasHourlyDetail)
            case .week:
                #expect(layout.columns == 7 && layout.rows == 1 && layout.cells.count == 7)
                #expect(layout.columnLabels.map(\.text) == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
                #expect(layout.cell(column: 4, row: 0)?.pages == 20)
                #expect(layout.cells.filter(\.isFuture).count == 2)
                #expect(layout.totalPages == 20 && layout.activeCells == 1)
            case .month:
                #expect(layout.columns == 5 && layout.rows == 7 && layout.cells.count == 31)
                #expect(layout.cell(column: 0, row: 0) == nil) // November 29 is outside December.
                #expect(layout.totalPages == 20 && layout.activeCells == 1)
            case .year:
                #expect(layout.columns == 53 && layout.rows == 7 && layout.cells.count == 365)
                #expect(layout.rowLabels == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
                let current = try #require(layout.cells.first { $0.isToday })
                #expect(current.column == 49 && current.row == 4 && current.level == 2)
                #expect(layout.totalPages == 60 && layout.activeCells == 2)
                #expect(layout.columnLabels.count == 12 && layout.monthStarts.count == 12)
                #expect(layout.cells.filter(\.isFuture).count == 21)
            }
        }
        let march = ReadingPeriod.containing(Self.date(2026, 3, 1), scale: .month, calendar: calendar)
        let historical = history.activityLayout(for: march, today: today, goal: 40)
        #expect(historical.totalPages == 40 && historical.cells.allSatisfy { !$0.isFuture })
    }

    @Test("Hourly activity keeps manual daily edits separate and aggregates repeated hours once")
    func hourlyActivity() throws {
        let calendar = Self.calendar()
        let today = Self.date(2026, 12, 10)
        let history = ReadingHistory(buckets: [
            Self.bucket(today, device: "phone", pages: 20, hourly: ["9": 20]),
            Self.bucket(today, device: ReadingStatisticsPolicy.adjustmentDeviceID, pages: 7),
        ], calendar: calendar)
        let period = ReadingPeriod.containing(today, scale: .day, calendar: calendar)
        let layout = history.activityLayout(for: period, today: today, goal: 40)
        #expect(layout.totalPages == 27 && layout.hourlyTotalDiffers)
        #expect(layout.cells.reduce(0) { $0 + $1.pages } == 20)

        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let fold = try #require(local.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12)))
        let folded = ReadingActivityLayout.make(
            period: .containing(fold, scale: .day, calendar: local), today: fold, goal: 0, calendar: local,
            hourlyPages: [0, 13], hasHourlyDetail: true, pages: { _ in 13 }
        )
        #expect(folded.cells.count == 24)
        #expect(folded.cells.filter { $0.hour == 1 }.count == 1)
        #expect(folded.cells.reduce(0) { $0 + $1.pages } == 13)
    }

    @Test("Activity respects Monday-first weeks and leap-year month boundaries")
    func activityCalendarBoundaries() throws {
        var calendar = Self.calendar()
        calendar.firstWeekday = 2
        let today = Self.date(2028, 12, 31)
        let february = ReadingPeriod.containing(Self.date(2028, 2, 29), scale: .month, calendar: calendar)
        let month = ReadingActivityLayout.make(period: february, today: today, goal: 0, calendar: calendar) { _ in 1 }
        #expect(month.cells.count == 29 && month.totalPages == 29)
        #expect(month.rowLabels.first == "Mon")
        #expect(month.cell(column: 0, row: 0) == nil) // February starts on Tuesday.
        let year = ReadingActivityLayout.make(
            period: .containing(today, scale: .year, calendar: calendar), today: today, goal: 0, calendar: calendar
        ) { _ in 1 }
        #expect(year.cells.count == 366 && year.totalPages == 366)
        #expect(year.columnLabels.count == 12)
    }

    @Test("Older widget snapshots decode, and day lookups use the daily totals")
    func widgetStatisticsDecoding() throws {
        let calendar = Self.calendar()
        let old = Data(#"{"pagesToday":3,"pagesThisWeek":9,"currentWeek":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(ReadingStatistics.self, from: old)
        #expect(decoded.recentDays.isEmpty && decoded.goal == 0 && decoded.currentStreak == 0)

        let day = Self.date(2026, 11, 2)
        let statistics = ReadingStatistics(
            pagesToday: 0, pagesThisWeek: 0,
            recentDays: [DailyReadingStatistics(date: calendar.startOfDay(for: day), pages: 14)]
        )
        #expect(statistics.pages(on: day, calendar: calendar) == 14)
        #expect(statistics.pages(on: Self.date(2026, 11, 3), calendar: calendar) == 0)
        let roundTrip = try JSONDecoder().decode(ReadingStatistics.self, from: JSONEncoder().encode(statistics))
        #expect(roundTrip == statistics)
    }

    @Test("Period summaries count days up to today and time-weighted speed")
    func summary() {
        let calendar = Self.calendar()
        var timed = Self.bucket(Self.date(2026, 12, 7), device: "phone", pages: 30, seconds: 1800)
        timed.books = ["s:b": ReadingBookTally(serverID: "s", seriesID: "x", bookID: "b", seriesTitle: "Series",
                                               bookTitle: "Volume 1", pages: 30, seconds: 1800)]
        let history = ReadingHistory(buckets: [
            timed,
            Self.bucket(Self.date(2026, 12, 8), device: "phone", pages: 12),
        ], calendar: calendar)
        let summary = history.summary(for: .containing(Self.date(2026, 12, 8), scale: .week, calendar: calendar),
                                      goal: 20, today: Self.date(2026, 12, 9))
        #expect(summary.pages == 42)
        #expect(summary.elapsedDays == 4) // Sunday 6th to Wednesday 9th
        #expect(summary.activeDays == 2)
        #expect(summary.goalDays == 1)
        #expect(summary.bestDay?.pages == 30)
        #expect(summary.pagesPerHour == 60)
        let series = history.topSeries(in: .containing(Self.date(2026, 12, 8), scale: .week, calendar: calendar))
        #expect(series.map(\.title) == ["Series"])
    }

    @Test("Reading time caps idle gaps and saves on book changes and exits")
    func readingTimeMeter() {
        var meter = ReadingTimeMeter()
        let start = Self.date(2026, 12, 10)
        let book = Self.book("a")
        let calendar = Self.calendar()
        #expect(meter.note(book: book, seriesTitle: "S", at: start, calendar: calendar).isEmpty)
        #expect(meter.note(book: book, seriesTitle: "S", at: start.addingTimeInterval(20), calendar: calendar).isEmpty)
        // An hour away counts as five minutes and passes the save interval.
        let flush = meter.note(book: book, seriesTitle: "S", at: start.addingTimeInterval(3620), calendar: calendar)
        #expect(flush.map(\.seconds) == [320])
        #expect(meter.note(book: book, seriesTitle: "S", at: start.addingTimeInterval(3650), calendar: calendar).isEmpty)
        let switched = meter.note(book: Self.book("b"), seriesTitle: "T", at: start.addingTimeInterval(3660), calendar: calendar)
        #expect(switched.map(\.seconds) == [30])
        #expect(switched.first?.book.key.remoteID == "a")
        #expect(meter.end() == nil)
    }

    @Test("Reading time read before midnight stays on the earlier day")
    func readingTimeMeterMidnight() {
        var meter = ReadingTimeMeter()
        let calendar = Self.calendar()
        let midnight = Self.date(2026, 12, 11, hour: 0)
        let book = Self.book("a")
        _ = meter.note(book: book, seriesTitle: "S", at: midnight.addingTimeInterval(-200), calendar: calendar)
        _ = meter.note(book: book, seriesTitle: "S", at: midnight.addingTimeInterval(-180), calendar: calendar)
        // 23:57 to 00:02: three minutes before midnight, two after.
        let flushes = meter.note(book: book, seriesTitle: "S", at: midnight.addingTimeInterval(120), calendar: calendar)
        #expect(flushes.map(\.seconds) == [200, 120])
        #expect(calendar.isDate(flushes[0].date, inSameDayAs: midnight.addingTimeInterval(-1)))
        #expect(calendar.isDate(flushes[1].date, inSameDayAs: midnight))
        // Ending later saves the remaining time to the day of the last report.
        _ = meter.note(book: book, seriesTitle: "S", at: midnight.addingTimeInterval(150), calendar: calendar)
        let ended = meter.end(at: midnight.addingTimeInterval(86_400))
        #expect(ended?.seconds == 30)
        #expect(ended.map { calendar.isDate($0.date, inSameDayAs: midnight) } == true)
    }

    @Test("Edits of one date made in different time zones keep only the newest")
    func adjustmentsAcrossTimeZones() {
        let calendar = Self.calendar()
        let day = Self.date(2026, 12, 10)
        let start = calendar.startOfDay(for: day)
        let recorded = Self.bucket(day, device: "phone", pages: 20)
        // Two adjustment IDs for Dec 10: UTC midnight and an hour later
        // (another zone's midnight, still Dec 10 here).
        let first = ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.adjustmentID(day: start), day: start,
            deviceID: ReadingStatisticsPolicy.adjustmentDeviceID, pages: 10, modifiedAt: Self.date(2026, 12, 10, hour: 13)
        )
        let shiftedDay = start.addingTimeInterval(3600)
        let second = ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.adjustmentID(day: shiftedDay), day: shiftedDay,
            deviceID: ReadingStatisticsPolicy.adjustmentDeviceID, pages: 10, modifiedAt: Self.date(2026, 12, 10, hour: 14)
        )
        #expect(first.id != second.id)
        for order in [[recorded, first, second], [second, first, recorded]] {
            let history = ReadingHistory(buckets: order, calendar: calendar)
            #expect(history.pages(on: day) == 30)
        }
    }

    @Test("The Keychain mirror drops detail, and detailed copies win ties")
    func mirrorCopyDropsDetail() {
        let day = Self.date(2026, 12, 10)
        var detailed = Self.bucket(day, device: "phone", pages: 12, seconds: 300, hourly: ["12": 12])
        detailed.books = ["s:b": ReadingBookTally(serverID: "s", seriesID: "x", bookID: "b", seriesTitle: "Series",
                                                  bookTitle: "Book", pages: 12, seconds: 300)]
        let mirrored = ReadingStatisticsPolicy.mirrorCopy([detailed])[0]
        #expect(mirrored.hourlyPages == nil && mirrored.books == nil)
        #expect(mirrored.pages == 12 && mirrored.seconds == 300)
        #expect(ReadingStatisticsPolicy.prefers(detailed, over: mirrored))
        #expect(!ReadingStatisticsPolicy.prefers(mirrored, over: detailed))
        #expect(ReadingStatisticsPolicy.merge([mirrored], [detailed]).first?.books != nil)
        #expect(ReadingStatisticsPolicy.merge([detailed], [mirrored]).first?.books != nil)
        // More pages still win over detail.
        var ahead = mirrored
        ahead.pages = 13
        #expect(ReadingStatisticsPolicy.prefers(ahead, over: detailed))
    }

    @MainActor
    @Test("Failed manual statistics saves roll back, retain the old state and allow retry")
    func manualSaveFailure() throws {
        enum SaveFailure: Error { case diskFull }
        let suite = "ReadingStatisticsSaveFailure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let date = Self.date(2026, 1, 2) // Outside the Keychain mirror's retention window.
        try state.setReadingTotal(25, on: date)
        try state.setReadingGoal(20)
        state.saveReadingStatisticsContext = { _ in throw SaveFailure.diskFull }
        #expect(throws: SaveFailure.self) { try state.setReadingTotal(40, on: date) }
        #expect(throws: SaveFailure.self) { try state.adjustReading(by: 7, on: date) }
        #expect(throws: SaveFailure.self) { try state.resetReadingAdjustment(on: date) }
        #expect(throws: SaveFailure.self) { try state.setReadingGoal(50) }
        #expect(throws: SaveFailure.self) { try state.setReadingTotal(10, on: date.addingTimeInterval(86400)) }
        #expect(state.readingHistory().pages(on: date) == 25)
        #expect(state.readingGoal.pagesPerDay == 20)
        let unrelated = PreferenceRecord(id: "unrelated.pending", encodedValue: Data())
        container.mainContext.insert(unrelated)
        #expect(throws: SaveFailure.self) { try state.setReadingTotal(42, on: date) }
        #expect(container.mainContext.insertedModelsArray.contains { $0 === unrelated })
        let records = try ModelContext(container).fetch(FetchDescriptor<PreferenceRecord>())
        #expect(records.filter { $0.id.hasPrefix(ReadingStatisticsPolicy.recordPrefix) }.count == 1)
        state.refreshReadingStatisticsBuckets()
        #expect(state.readingHistory().pages(on: date) == 25 && state.readingGoal.pagesPerDay == 20)
        state.saveReadingStatisticsContext = { try $0.save() }
        try state.setReadingTotal(40, on: date)
        try state.setReadingGoal(50)
        #expect(state.readingHistory().pages(on: date) == 40 && state.readingGoal.pagesPerDay == 50)
        state.refreshReadingStatisticsBuckets()
        #expect(state.readingHistory().pages(on: date) == 40 && state.readingGoal.pagesPerDay == 50)
    }

    @MainActor
    @Test("A manual total includes automatic advances whose earlier save failed", arguments: [false, true])
    func manualEditAfterAutomaticFailure(recoveredBeforeEdit: Bool) throws {
        enum SaveFailure: Error { case diskFull }
        let suite = "ReadingStatisticsPendingSave.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let book = Self.book()
        let now = Date.now
        state.recordReadingAdvance(book: book, seriesTitle: "S", from: 1, to: 11, at: now)
        state.saveReadingStatisticsContext = { _ in throw SaveFailure.diskFull }
        state.recordReadingAdvance(book: book, seriesTitle: "S", from: 11, to: 16, at: now)
        #expect(state.readingHistory().pages(on: now) == 10)
        #expect(throws: SaveFailure.self) { try state.setReadingTotal(20, on: now) }
        state.saveReadingStatisticsContext = { try $0.save() }
        if recoveredBeforeEdit {
            try container.mainContext.save()
            #expect(state.readingHistory().pages(on: now) == 10) // Not republished yet.
        }
        try state.setReadingTotal(20, on: now)
        #expect(state.readingHistory().pages(on: now) == 20)
        try container.mainContext.save()
        state.refreshReadingStatisticsBuckets()
        #expect(state.readingHistory().pages(on: now) == 20)
        state.recordReadingAdvance(book: book, seriesTitle: "S", from: 16, to: 18, at: now)
        #expect(state.readingHistory().pages(on: now) == 22)
    }

    @MainActor
    @Test("Recording keeps titles, hours and time; edits set or change a day's total")
    func recordingAndEditing() throws {
        let suiteName = "ReadingHistoryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let calendar = Calendar.current
        let now = Date.now
        let book = Self.book()

        state.recordReadingAdvance(book: book, seriesTitle: "Series", from: 1, to: 11, at: now)
        state.noteReadingActivity(book: book, seriesTitle: "Series", at: now)
        state.noteReadingActivity(book: book, seriesTitle: "Series", at: now.addingTimeInterval(90))
        var day = state.readingHistory().day(now)
        #expect(day.pages == 10)
        #expect(day.seconds == 90)
        #expect(day.hourlyPages[calendar.component(.hour, from: now)] == 10)
        #expect(day.books.reduce(0) { $0 + $1.pages } == 10)

        try state.setReadingTotal(25, on: now)
        #expect(state.readingHistory().pages(on: now) == 25)
        try state.adjustReading(by: -30, on: now)
        #expect(state.readingHistory().pages(on: now) == 0)
        try state.adjustReading(by: 7, on: now)
        day = state.readingHistory().day(now)
        #expect(day.pages == 7 && day.recordedPages == 10 && day.adjustment == -3)
        // Reading after an edit still adds to the day.
        state.recordReadingAdvance(book: book, seriesTitle: "Series", from: 11, to: 13, at: now)
        #expect(state.readingHistory().pages(on: now) == 9)
        #expect(state.readingStatistics().pagesToday == 9)
        try state.resetReadingAdjustment(on: now)
        #expect(state.readingHistory().pages(on: now) == 12)

        // Another device (sharing the store) sees the edits and the goal.
        try state.setReadingTotal(40, on: now)
        try state.setReadingGoal(30)
        let other = AppState(modelContainer: container, defaults: try #require(UserDefaults(suiteName: suiteName + ".other")))
        defer { UserDefaults(suiteName: suiteName + ".other")?.removePersistentDomain(forName: suiteName + ".other") }
        #expect(other.readingHistory().pages(on: now) == 40)
        #expect(other.readingGoal.pagesPerDay == 30)
    }
}
