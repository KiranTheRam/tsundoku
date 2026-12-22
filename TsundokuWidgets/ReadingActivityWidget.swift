import SwiftUI
import WidgetKit

/// A GitHub-style map of recent reading across devices: one column per
/// week, one row per weekday, ending with this week. Each size shows as many
/// weeks as fit; the extra large size shows a year.
struct ReadingActivityWidget: Widget {
    let kind = "com.kramji12.KomgaReader.reading-activity"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ThemedWidget(entry: entry) {
                ReadingActivityWidgetView(statistics: entry.snapshot.statistics, today: entry.date)
            }
        }
        .configurationDisplayName("Activity")
        .description("See your recent weeks of reading. The stronger the colour, the more pages.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct ReadingActivityWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetDesign) private var design
    @Environment(\.compactPadWidget) private var compactPad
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
                WidgetHeader(title: "Activity", systemImage: "square.grid.3x3.fill", compact: true)
                Spacer(minLength: 4)
                streakBadge(compact: true)
            }
            grid(maximumStep: 18, showsWeekdays: false)
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                WidgetHeader(title: "Activity", systemImage: "square.grid.3x3.fill", compact: true)
                Spacer(minLength: 4)
                Text("\(Text(pagesThisWeek.formatted()).foregroundStyle(design.accent).bold()) this week")
                    .font(.footnote)
                    .foregroundStyle(design.secondaryInk)
                    .lineLimit(1)
                    .accessibilityLabel("\(pagesThisWeek) pages this week")
                streakBadge(compact: true)
            }
            grid(maximumStep: 18, showsWeekdays: true)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                WidgetHeader(title: "Activity", systemImage: "square.grid.3x3.fill")
                Spacer(minLength: 4)
                streakBadge(compact: false)
            }
            stats
            grid(maximumStep: 24, showsWeekdays: true)
            ReadingHeatLegend(palette: palette, showsGoalNote: statistics.goal > 0)
        }
    }

    private var extraLarge: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                WidgetHeader(title: "Activity", systemImage: "square.grid.3x3.fill")
                Spacer(minLength: 16)
                stats
                    .frame(maxWidth: 360)
            }
            grid(maximumStep: 30, showsWeekdays: true)
            ReadingHeatLegend(palette: palette, showsGoalNote: statistics.goal > 0)
        }
    }

    // MARK: Pieces

    private var palette: ReadingHeatPalette { ReadingHeatPalette(accent: design.accent, design: design) }

    private func grid(maximumStep: CGFloat, showsWeekdays: Bool) -> some View {
        ReadingActivityRecentGrid(
            today: today,
            goal: statistics.goal,
            calendar: calendar,
            palette: palette,
            maximumStep: maximumStep,
            maximumWeeks: ReadingStatistics.activityWeeks,
            fillsHeight: true,
            showsWeekdays: showsWeekdays
        ) { statistics.pages(on: $0, calendar: calendar) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetAccentable()
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: compactPad ? 8 : 16) {
            stat(pagesToday, label: statistics.goal > 0 ? "of \(statistics.goal.formatted()) today" : "today")
            stat(pagesThisWeek, label: "this week")
            stat(activeDaysThisMonth, label: activeDaysThisMonth == 1 ? "day this month" : "days this month")
        }
    }

    private func stat(_ value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value.formatted())
                .font(.system(.title2, design: design.displayDesign, weight: design.displayWeight))
                .foregroundStyle(design.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption)
                .foregroundStyle(design.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(compactPad ? 0.85 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func streakBadge(compact: Bool) -> some View {
        Label(compact ? currentStreak.formatted() : (currentStreak == 1 ? "1 day" : "\(currentStreak) days"),
              systemImage: "flame.fill")
            .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(currentStreak > 0 ? design.accent : design.secondaryInk)
            .lineLimit(1)
            .accessibilityLabel("\(currentStreak) day streak")
    }

    private var currentStreak: Int { statistics.activeStreak(on: today, calendar: calendar) }

    /// Today's pages from the daily totals, so a snapshot written before
    /// midnight does not carry yesterday's count into today.
    private var pagesToday: Int {
        statistics.recentDays.isEmpty && statistics.currentWeek.isEmpty
            ? statistics.pagesToday
            : statistics.pages(on: today, calendar: calendar)
    }

    private var pagesThisWeek: Int {
        guard !statistics.recentDays.isEmpty else { return statistics.pagesThisWeek }
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? calendar.startOfDay(for: today)
        return (0..<7).reduce(0) { total, offset in
            total + (calendar.date(byAdding: .day, value: offset, to: start).map {
                statistics.pages(on: $0, calendar: calendar)
            } ?? 0)
        }
    }

    private var activeDaysThisMonth: Int {
        guard let month = calendar.dateInterval(of: .month, for: today) else { return 0 }
        return statistics.recentDays.filter {
            $0.pages > 0 && month.contains($0.date) && $0.date <= today
        }.count
    }
}
