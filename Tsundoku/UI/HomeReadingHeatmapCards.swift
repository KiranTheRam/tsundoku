import SwiftUI

/// Home's Reading Calendar section: this month as a calendar heatmap, all
/// reading, like the Reading Calendar widget. Tapping it opens Reading
/// Statistics.
struct HomeReadingCalendarCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    private let calendar = Calendar.current
    private static let cellSize: CGFloat = 44

    var body: some View {
        let today = Date.now
        let history = appState.readingHistory(scope: .all, calendar: calendar)
        let goal = appState.readingGoal.pagesPerDay
        let month = ReadingPeriod.containing(today, scale: .month, calendar: calendar)
        let summary = history.summary(for: month, goal: goal, today: today)
        let palette = homeStatsPalette(appState: appState, colorScheme: colorScheme)
        let layout = history.calendarLayout(for: month, goal: goal, today: today, monthsPerRow: 4)

        NavigationLink(value: HomeReadingStatisticsRoute()) {
            VStack(alignment: .leading, spacing: 12) {
                HomeStatsCardHeader(
                    title: today.formatted(.dateTime.month(.wide)),
                    detail: "\(summary.pages.formatted()) pages · \(summary.activeDays.formatted()) days",
                    palette: palette
                )
                // The heatmap keeps a square frame; capping its width at the
                // largest squares keeps it from adding empty rows of space.
                ReadingCalendarHeatmap(layout: layout, palette: palette.heat, maximumCellSize: Self.cellSize)
                    .frame(maxWidth: Self.cellSize * CGFloat(layout.columns))
                    .frame(maxWidth: .infinity)
                ReadingHeatLegend(palette: palette.heat, showsGoalNote: goal > 0)
            }
            .foregroundStyle(palette.design.ink)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .contentShape(.rect)
        }
        .buttonStyle(PressableCardButtonStyle())
        .padding(.horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Reading calendar for \(today.formatted(.dateTime.month(.wide))): "
                + "\(summary.pages) pages on \(summary.activeDays) days"
        )
        .accessibilityHint("Opens Reading Statistics")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.readingCalendar")
    }
}

/// Home's Activity section: a GitHub-style map of the last weeks, as many as
/// fit the card, ending with this week. Tapping it opens Reading Statistics.
struct HomeReadingActivityCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    private let calendar = Calendar.current

    var body: some View {
        let today = Date.now
        let history = appState.readingHistory(scope: .all, calendar: calendar)
        let goal = appState.readingGoal.pagesPerDay
        let palette = homeStatsPalette(appState: appState, colorScheme: colorScheme)
        let streak = history.streaks(today: today).current

        NavigationLink(value: HomeReadingStatisticsRoute()) {
            VStack(alignment: .leading, spacing: 12) {
                HomeStatsCardHeader(
                    title: "Recent Weeks",
                    detail: streak == 1 ? "1-day streak" : "\(streak.formatted())-day streak",
                    palette: palette
                )
                ReadingActivityRecentGrid(
                    today: today,
                    goal: goal,
                    calendar: calendar,
                    palette: palette.heat,
                    maximumStep: 18
                ) { history.pages(on: $0) }
                ReadingHeatLegend(palette: palette.heat, showsGoalNote: goal > 0)
            }
            .foregroundStyle(palette.design.ink)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .contentShape(.rect)
        }
        .buttonStyle(PressableCardButtonStyle())
        .padding(.horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading activity for recent weeks, \(streak)-day streak")
        .accessibilityHint("Opens Reading Statistics")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.readingActivity")
    }
}

/// The title and a one-line total at the top of a Home stats card.
private struct HomeStatsCardHeader: View {
    let title: String
    let detail: String
    let palette: ReadingStatsPalette

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
            Spacer(minLength: 8)
            Text(detail)
                .font(.caption)
                .foregroundStyle(palette.design.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// The stats palette Home's cards share: the theme's Home accent.
@MainActor
private func homeStatsPalette(appState: AppState, colorScheme: ColorScheme) -> ReadingStatsPalette {
    let theme = appState.appAppearanceSettings.theme
    return ReadingStatsPalette(
        accent: theme.accent(for: .home, colorScheme: colorScheme),
        design: theme.design(for: colorScheme)
    )
}
