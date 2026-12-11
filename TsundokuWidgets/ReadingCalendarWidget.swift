import SwiftUI
import WidgetKit

/// A calendar heatmap of reading across devices: this month in the small,
/// medium and large sizes (the large one adds this week's bars) and the
/// whole year beside this week in the extra large size.
struct ReadingCalendarWidget: Widget {
    let kind = "com.kramji12.KomgaReader.reading-calendar"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ThemedWidget(appearance: entry.appearance) {
                ReadingCalendarWidgetView(statistics: entry.snapshot.statistics, today: entry.date)
            }
        }
        .configurationDisplayName("Reading Calendar")
        .description("See the days you read this month or year. The stronger the colour, the more pages.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

struct ReadingCalendarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetDesign) private var design
    let statistics: ReadingStatistics
    let today: Date

    private let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemMedium: medium
        case .systemExtraLarge: extraLarge
        default: large
        }
    }

    // MARK: Sizes

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(today.formatted(.dateTime.month(.wide)))
                    .font(.caption.weight(.semibold))
                    .fontDesign(design.displayDesign)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(Text(pagesToday.formatted()).foregroundStyle(design.accent).bold()) today")
                    .foregroundStyle(design.secondaryInk)
                    .font(.caption)
                    .lineLimit(1)
                    .accessibilityLabel("\(pagesToday) pages today")
            }
            heatmap(style: .month)
        }
        .padding(12)
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(today.formatted(.dateTime.month(.wide)))
                    .font(.caption.weight(.semibold))
                    .fontDesign(design.displayDesign)
                heatmap(style: .month)
            }
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(title: "Reading", systemImage: "calendar", compact: true)
                stat(pagesToday, label: todayLabel)
                stat(pagesThisWeek, label: "this week")
                stat(currentStreak, label: currentStreak == 1 ? "day streak" : "days streak")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                WidgetHeader(title: today.formatted(.dateTime.month(.wide).year()), systemImage: "calendar")
                Spacer(minLength: 4)
                streakBadge
            }
            heatmap(style: .month)
                .frame(maxHeight: .infinity)
            HStack(alignment: .firstTextBaseline) {
                Text("This week")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(pagesThisWeek.formatted()) pages · \(pagesToday.formatted()) today")
                    .font(.caption)
                    .foregroundStyle(design.secondaryInk)
            }
            WeeklyBarGraph(days: week, compact: false)
                .frame(height: 92)
        }
        .padding(14)
    }

    private var extraLarge: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(title: today.formatted(.dateTime.year()), systemImage: "calendar")
                heatmap(style: .year(monthsPerRow: 4))
                ReadingHeatLegend(palette: palette, showsGoalNote: statistics.goal > 0, compact: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 16) {
                    stat(pagesToday, label: todayLabel)
                    stat(pagesThisWeek, label: "this week")
                    stat(currentStreak, label: currentStreak == 1 ? "day streak" : "days streak")
                }
                Text("This week")
                    .font(.caption.weight(.semibold))
                WeeklyBarGraph(days: week, compact: false)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
    }

    // MARK: Pieces

    private var palette: ReadingHeatPalette { ReadingHeatPalette(accent: design.accent, design: design) }

    private func heatmap(style: ReadingCalendarLayout.Style) -> some View {
        ReadingCalendarHeatmap(
            layout: ReadingCalendarLayout.make(
                style: style,
                containing: today,
                today: today,
                goal: statistics.goal,
                calendar: calendar,
                pages: { statistics.pages(on: $0, calendar: calendar) }
            ),
            palette: palette
        )
        .frame(maxWidth: .infinity)
        .widgetAccentable()
    }

    private func stat(_ value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value.formatted())
                .font(.system(.title3, design: design.displayDesign, weight: design.displayWeight))
                .foregroundStyle(design.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(design.secondaryInk)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var currentStreak: Int { statistics.activeStreak(on: today, calendar: calendar) }

    private var streakBadge: some View {
        Label(currentStreak == 1 ? "1 day" : "\(currentStreak) days", systemImage: "flame.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(currentStreak > 0 ? design.accent : design.secondaryInk)
            .accessibilityLabel("\(currentStreak) day streak")
    }

    private var todayLabel: String {
        statistics.goal > 0 ? "of \(statistics.goal.formatted()) today" : "today"
    }

    /// Today's pages from the daily totals, so a snapshot written before
    /// midnight does not carry yesterday's count into today.
    private var pagesToday: Int {
        statistics.recentDays.isEmpty && statistics.currentWeek.isEmpty
            ? statistics.pagesToday
            : statistics.pages(on: today, calendar: calendar)
    }

    private var pagesThisWeek: Int {
        statistics.recentDays.isEmpty ? statistics.pagesThisWeek : week.reduce(0) { $0 + $1.pages }
    }

    private var week: [DailyReadingStatistics] {
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? calendar.startOfDay(for: today)
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map {
                DailyReadingStatistics(date: $0, pages: statistics.pages(on: $0, calendar: calendar))
            }
        }
    }
}
