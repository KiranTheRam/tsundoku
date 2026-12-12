import SwiftUI

/// Opens Reading Statistics from Home.
struct HomeReadingStatisticsRoute: Hashable {}

/// Home's Reading Stats section: today against the daily goal, the current
/// streak, and this week's days. All reading, like the widgets; tapping it
/// opens Reading Statistics.
struct HomeReadingStatsCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    private let calendar = Calendar.current

    var body: some View {
        let today = Date.now
        let history = appState.readingHistory(scope: .all, calendar: calendar)
        let goal = appState.readingGoal.pagesPerDay
        let week = ReadingPeriod.containing(today, scale: .week, calendar: calendar)
        let summary = history.summary(for: week, goal: goal, today: today)
        let pagesToday = history.pages(on: today)
        let streak = history.streaks(today: today).current
        let theme = appState.appAppearanceSettings.theme
        let palette = ReadingStatsPalette(
            accent: theme.accent(for: .home, colorScheme: colorScheme),
            design: theme.design(for: colorScheme)
        )
        let days = HomeWeekBars.make(
            days: week.days(calendar: calendar), history: history, today: today, calendar: calendar
        )

        NavigationLink(value: HomeReadingStatisticsRoute()) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ReadingGoalRing(progress: goal > 0 ? Double(pagesToday) / Double(goal) : 0, palette: palette)
                            .frame(width: 44, height: 44)
                            .overlay {
                                Image(systemName: goal > 0 && pagesToday >= goal ? "checkmark" : "book.pages")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(pagesToday.formatted())
                                .font(.title2.weight(.bold))
                                .contentTransition(.numericText())
                            Text(goal > 0 ? "of \(goal.formatted()) today" : "pages today")
                                .font(.caption)
                                .foregroundStyle(palette.design.secondaryInk)
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(streak > 0 ? palette.accent : palette.design.tertiaryInk)
                        Text(streak == 1 ? "1-day streak" : "\(streak.formatted())-day streak")
                    }
                    .font(.subheadline.weight(.semibold))
                    Text("\(summary.pages.formatted()) pages · \(ReadingStatsFormat.duration(summary.seconds)) this week")
                        .font(.caption)
                        .foregroundStyle(palette.design.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                HomeWeekBarsView(bars: days, goal: goal, palette: palette)
                    .frame(maxWidth: 220)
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
            (goal > 0 ? "\(pagesToday) of \(goal) pages today" : "\(pagesToday) pages today")
                + ", \(streak)-day streak, \(summary.pages) pages this week"
        )
        .accessibilityHint("Opens Reading Statistics")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.readingStats")
    }
}

/// One day of the Home card's week.
struct HomeWeekBar: Identifiable, Equatable {
    let date: Date
    let pages: Int
    let isToday: Bool
    let isFuture: Bool
    let initial: String

    var id: Date { date }
}

enum HomeWeekBars {
    static func make(days: [Date], history: ReadingHistory, today: Date, calendar: Calendar) -> [HomeWeekBar] {
        let start = calendar.startOfDay(for: today)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return days.map { day in
            HomeWeekBar(
                date: day,
                pages: day > start ? 0 : history.pages(on: day),
                isToday: calendar.isDate(day, inSameDayAs: today),
                isFuture: day > start,
                initial: symbols[(calendar.component(.weekday, from: day) - 1) % symbols.count]
            )
        }
    }

    /// Bar heights as fractions of the tallest day or the goal, whichever
    /// is higher; a day with any reading shows at least a sliver.
    static func fractions(_ bars: [HomeWeekBar], goal: Int) -> [Double] {
        let scale = Double(max(bars.map(\.pages).max() ?? 0, goal, 1))
        return bars.map { $0.pages > 0 ? max(0.08, Double($0.pages) / scale) : 0 }
    }
}

private struct HomeWeekBarsView: View {
    let bars: [HomeWeekBar]
    let goal: Int
    let palette: ReadingStatsPalette

    @State private var appeared = false

    var body: some View {
        let fractions = HomeWeekBars.fractions(bars, goal: goal)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(bar.isToday ? palette.accent : palette.accent.opacity(0.45))
                                .frame(height: max(bar.pages > 0 ? 4 : 0, proxy.size.height * (appeared ? fractions[index] : 0)))
                        }
                        .frame(maxWidth: .infinity)
                        .background(alignment: .bottom) {
                            Capsule()
                                .fill(palette.design.progressTrack.opacity(bar.isFuture ? 0.4 : 1))
                        }
                    }
                    Text(bar.initial)
                        .font(.caption2.weight(bar.isToday ? .bold : .regular))
                        .foregroundStyle(bar.isToday ? palette.design.ink : palette.design.secondaryInk)
                }
                .animation(.spring(response: 0.5, dampingFraction: 0.78).delay(Double(index) * 0.035), value: appeared)
                .animation(.smooth, value: fractions[index])
            }
        }
        .frame(height: 84)
        .onAppear { appeared = true }
    }
}
