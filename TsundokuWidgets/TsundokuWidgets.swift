import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

struct TsundokuWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: TsundokuSystemSnapshot
    let isPlaceholder: Bool
    let displaySize: CGSize
    var appearance = TsundokuSharedStore.loadAppearance()
}

struct TsundokuWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TsundokuWidgetEntry {
        TsundokuWidgetEntry(date: .now, snapshot: .preview, isPlaceholder: true, displaySize: context.displaySize)
    }

    func getSnapshot(in context: Context, completion: @escaping (TsundokuWidgetEntry) -> Void) {
        let isPlaceholder = context.isPreview
        completion(TsundokuWidgetEntry(
            date: .now,
            snapshot: isPlaceholder ? .preview : TsundokuSharedStore.loadSnapshot(),
            isPlaceholder: isPlaceholder,
            displaySize: context.displaySize
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TsundokuWidgetEntry>) -> Void) {
        let snapshot = TsundokuSharedStore.loadSnapshot()
        let entry = TsundokuWidgetEntry(
            date: .now, snapshot: snapshot, isPlaceholder: false, displaySize: context.displaySize
        )
        let refreshInterval: TimeInterval = snapshot.generatedAt == .distantPast ? 60 : 30 * 60
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(refreshInterval))))
    }
}

struct ContinueReadingWidget: Widget {
    let kind = "com.kramji12.KomgaReader.continue-reading"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ThemedWidget(entry: entry) {
                ContinueReadingWidgetView(entry: entry)
            }
        }
        .configurationDisplayName("Continue Reading")
        .description("Resume your most recently read books at the exact saved position.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct ContinueReadingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TsundokuWidgetEntry

    var body: some View {
        if let first = entry.snapshot.recentItems.first {
            switch family {
            case .systemSmall:
                SmallResumeView(item: first)
                    .widgetURL(entry.isPlaceholder ? TsundokuSharedStore.widgetRefreshURL : first.resumeURL)
            case .systemLarge:
                ResumeListView(
                    items: Array(entry.snapshot.recentItems.prefix(5)),
                    linksEnabled: !entry.isPlaceholder
                )
                .widgetURL(entry.isPlaceholder ? TsundokuSharedStore.widgetRefreshURL : nil)
            default:
                ResumeListView(
                    items: Array(entry.snapshot.recentItems.prefix(2)),
                    linksEnabled: !entry.isPlaceholder
                )
                .widgetURL(entry.isPlaceholder ? TsundokuSharedStore.widgetRefreshURL : nil)
            }
        } else {
            WidgetEmptyState()
                .widgetURL(TsundokuSharedStore.widgetRefreshURL)
        }
    }
}

private struct WidgetEmptyState: View {
    @Environment(\.widgetDesign) private var design
    @Environment(\.compactPadWidget) private var compactPad

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "book.closed.fill")
                .font(.title)
                .foregroundStyle(design.accent)
                .widgetAccentable()
            Text("Nothing to resume")
                .font(.headline.weight(design.displayWeight))
                .fontDesign(design.displayDesign)
                .multilineTextAlignment(.center)
            Text("Open Tsundoku and start reading")
                .font(.caption)
                .foregroundStyle(design.secondaryInk)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(compactPad ? 0 : 12)
        .accessibilityElement(children: .combine)
    }
}

private struct SmallResumeView: View {
    @Environment(\.widgetDesign) private var design
    @Environment(\.compactPadWidget) private var compactPad
    let item: SystemResumeItem

    var body: some View {
        Group {
            if compactPad {
                compactLayout
            } else {
                standardLayout
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Resume \(item.titles.primary), \(progressLabel(item))")
    }

    private var compactLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.titles.primary)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .layoutPriority(1)
            HStack(spacing: 7) {
                WidgetCover(item: item, cornerRadius: design.cardCornerRadius / 2)
                    .frame(width: 36, height: 54)
                VStack(alignment: .leading, spacing: 3) {
                    if let secondary = item.titles.secondary {
                        Text(secondary)
                            .lineLimit(1)
                    }
                    Text(compactProgressLabel(item))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 5) {
                        WidgetProgressBar(value: item.progress)
                        WidgetPlayButton(size: 22)
                    }
                }
                .font(.caption)
                .foregroundStyle(design.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var standardLayout: some View {
        HStack(spacing: 8) {
            WidgetCover(item: item, cornerRadius: design.cardCornerRadius * 2 / 3)
                .frame(width: 52)
                .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.titles.primary)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(item.titles.secondary == nil ? 3 : 2)
                    .truncationMode(.tail)
                if let secondary = item.titles.secondary {
                    Text(secondary)
                        .font(.caption)
                        .foregroundStyle(design.secondaryInk)
                        .lineLimit(1)
                }
                Text(compactProgressLabel(item))
                    .font(.caption)
                    .foregroundStyle(design.secondaryInk)
                    .lineLimit(1)
                WidgetProgressBar(value: item.progress)
                Spacer(minLength: 0)
                WidgetPlayButton(size: 36)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ResumeListView: View {
    @Environment(\.compactPadWidget) private var compactPad
    let items: [SystemResumeItem]
    let linksEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compactPad ? 4 : 8) {
            WidgetHeader(title: "Continue Reading", systemImage: "book.fill")
            ForEach(items) { item in
                if linksEnabled {
                    Link(destination: item.resumeURL) {
                        ResumeRow(item: item)
                    }
                    .buttonStyle(.plain)
                } else {
                    ResumeRow(item: item)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct ResumeRow: View {
    @Environment(\.widgetDesign) private var design
    @Environment(\.compactPadWidget) private var compactPad
    @Environment(\.widgetFamily) private var family
    let item: SystemResumeItem

    var body: some View {
        let coverHeight: CGFloat = compactPad ? (family == .systemMedium ? 42 : 48) : 54
        HStack(spacing: 10) {
            WidgetCover(item: item, cornerRadius: design.cardCornerRadius / 2, shadowScale: 0.5)
                .frame(width: coverHeight * 2 / 3, height: coverHeight)
            VStack(alignment: .leading, spacing: compactPad ? 2 : 3) {
                Text(item.titles.primary)
                    .font(compactPad && family == .systemMedium ? .subheadline.weight(.semibold) : .headline)
                    .lineLimit(1)
                Text(item.detailLabel)
                    .font(.footnote)
                    .foregroundStyle(design.secondaryInk)
                    .lineLimit(1)
                WidgetProgressBar(value: item.progress)
            }
            Spacer(minLength: 4)
            WidgetPlayButton(size: compactPad ? 32 : 40)
        }
        .contentShape(.rect)
    }
}

private struct WidgetCover: View {
    @Environment(\.widgetDesign) private var design
    let item: SystemResumeItem
    let cornerRadius: CGFloat
    var shadowScale: CGFloat = 1

    var body: some View {
        let shadow = design.cardShadow
        Color.clear
            .overlay { artwork }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .shadow(
                color: shadow.color.opacity(shadow.opacity),
                radius: shadow.radius * shadowScale,
                x: shadow.x * shadowScale,
                y: shadow.y * shadowScale
            )
    }

    @ViewBuilder private var artwork: some View {
        if let data = try? Data(contentsOf: item.coverURL), let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFill()
        } else {
            ZStack {
                design.surface
                design.accent.opacity(0.16)
                Image(systemName: "book.closed.fill")
                    .font(.title2)
                    .foregroundStyle(design.accent)
            }
        }
    }
}

/// Lock Screen Continue Reading. Accessory widgets render in the system's
/// monochrome vibrant style, so they show text and progress rather than covers.
struct ContinueReadingAccessoryWidget: Widget {
    let kind = "com.kramji12.KomgaReader.continue-reading-accessory"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ContinueReadingAccessoryView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Continue Reading")
        .description("Resume your most recent book from the Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private struct ContinueReadingAccessoryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TsundokuWidgetEntry

    var body: some View {
        if let item = entry.snapshot.recentItems.first {
            content(item)
                .widgetURL(entry.isPlaceholder ? TsundokuSharedStore.widgetRefreshURL : item.resumeURL)
        } else {
            emptyState
                .widgetURL(TsundokuSharedStore.widgetRefreshURL)
        }
    }

    @ViewBuilder private func content(_ item: SystemResumeItem) -> some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: item.progress) {
                Image(systemName: "book.fill")
            } currentValueLabel: {
                Text(item.progress, format: .percent.precision(.fractionLength(0)))
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
            .accessibilityLabel("Resume \(item.titles.primary), \(progressLabel(item))")
        case .accessoryInline:
            Label("\(item.titles.primary) · \(compactProgressLabel(item))", systemImage: "book.fill")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Continue Reading", systemImage: "book.fill")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(item.titles.primary)
                    .font(.headline)
                    .lineLimit(1)
                Text(item.compactDetailLabel)
                    .font(.caption)
                    .lineLimit(1)
                Gauge(value: item.progress) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resume \(item.titles.primary), \(item.detailLabel)")
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "book.closed.fill").font(.title3)
            }
            .accessibilityLabel("Nothing to resume")
        case .accessoryInline:
            Label("Nothing to resume", systemImage: "book.closed.fill")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Continue Reading", systemImage: "book.closed.fill")
                    .font(.caption2.weight(.semibold))
                Text("Nothing to resume")
                    .font(.headline)
                Text("Start reading in Tsundoku")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Control Center, Lock Screen, and Action button control that opens the most
/// recently read book at its saved page.
struct ContinueReadingControl: ControlWidget {
    static let kind = "com.kramji12.KomgaReader.continue-reading-control"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ContinueReadingIntent()) {
                Label("Continue Reading", systemImage: "book.fill")
            }
        }
        .displayName("Continue Reading")
        .description("Open the book you read most recently at your saved page.")
    }
}

struct ReadingStatisticsWidget: Widget {
    let kind = "com.kramji12.KomgaReader.reading-statistics"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ThemedWidget(entry: entry) {
                ReadingStatisticsWidgetView(statistics: entry.snapshot.statistics, today: entry.date)
            }
        }
        .configurationDisplayName("Reading Stats")
        .description("See today against your goal, your streak and this week across your devices.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadLiveActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.seriesTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.attributes.bookTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ProgressView(value: context.state.progress)
                        .tint(Color.accentColor)
                }
                Text(progressPercent(context.state))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.92))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(progressPercent(context.state))
                        .font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.attributes.seriesTitle)
                            .font(.headline)
                            .lineLimit(1)
                        Text(context.attributes.bookTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        ProgressView(value: context.state.progress)
                            .tint(Color.accentColor)
                        Text(context.state.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down")
                    .foregroundStyle(.tint)
            } compactTrailing: {
                Text(progressPercent(context.state))
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "arrow.down")
                    .foregroundStyle(.tint)
            }
        }
    }

    private func progressPercent(_ state: DownloadLiveActivityAttributes.ContentState) -> String {
        state.status == "Paused" ? "Paused" : "\(Int((state.progress * 100).rounded()))%"
    }
}

/// Home's Reading Stats card as a widget: today against the daily goal, the
/// current streak, and this week's days.
private struct ReadingStatisticsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetDesign) private var design
    let statistics: ReadingStatistics
    let today: Date

    private let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: large
        default: medium
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            todayRow(ringSize: 42)
            streakRow
            Spacer(minLength: 0)
            weekTotal
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                todayRow(ringSize: 44)
                streakRow
                weekTotal
            }
            .fixedSize(horizontal: true, vertical: false)
            WidgetWeekCapsules(days: week, goal: statistics.goal, today: today)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetHeader(title: "Reading Stats", systemImage: "chart.bar.fill")
            HStack(alignment: .center) {
                todayRow(ringSize: 52)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    streakRow
                    weekTotal
                }
            }
            WeeklyBarGraph(days: week, compact: false)
                .frame(maxHeight: .infinity)
        }
    }

    // MARK: Pieces

    private func todayRow(ringSize: CGFloat) -> some View {
        HStack(spacing: 10) {
            WidgetGoalRing(progress: statistics.goal > 0 ? Double(pagesToday) / Double(statistics.goal) : 0)
                .frame(width: ringSize, height: ringSize)
                .overlay {
                    Image(systemName: statistics.goal > 0 && pagesToday >= statistics.goal ? "checkmark" : "book.pages")
                        .font(.system(size: ringSize * 0.3, weight: .semibold))
                        .foregroundStyle(design.accent)
                        .widgetAccentable()
                }
            VStack(alignment: .leading, spacing: 0) {
                Text(pagesToday.formatted())
                    .font(.system(.title2, design: design.displayDesign, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(statistics.goal > 0 ? "of \(statistics.goal.formatted()) today" : "pages today")
                    .font(.caption)
                    .foregroundStyle(design.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statistics.goal > 0
            ? "\(pagesToday) of \(statistics.goal) pages today"
            : "\(pagesToday) pages today")
    }

    private var streakRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "flame.fill")
                .foregroundStyle(currentStreak > 0 ? design.accent : design.tertiaryInk)
                .widgetAccentable()
            Text(currentStreak == 1 ? "1-day streak" : "\(currentStreak.formatted())-day streak")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.subheadline.weight(.semibold))
    }

    private var weekTotal: some View {
        Text("\(pagesThisWeek.formatted()) pages this week")
            .font(.caption)
            .foregroundStyle(design.secondaryInk)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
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
        statistics.recentDays.isEmpty && statistics.currentWeek.isEmpty
            ? statistics.pagesThisWeek
            : week.reduce(0) { $0 + $1.pages }
    }

    /// This week's days, read from the daily totals so a snapshot from last
    /// week shows an empty new week rather than last week's bars.
    private var week: [DailyReadingStatistics] {
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? calendar.startOfDay(for: today)
        let todayStart = calendar.startOfDay(for: today)
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map {
                DailyReadingStatistics(date: $0, pages: $0 > todayStart ? 0 : statistics.pages(on: $0, calendar: calendar))
            }
        }
    }
}

/// The goal ring from Home's Reading Stats card.
private struct WidgetGoalRing: View {
    @Environment(\.widgetDesign) private var design
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(design.progressTrack, lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(design.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
        .accessibilityHidden(true)
    }
}

/// The week's capsule bars from Home's Reading Stats card: today in full
/// colour, scaled to the tallest day or the goal.
private struct WidgetWeekCapsules: View {
    @Environment(\.widgetDesign) private var design
    let days: [DailyReadingStatistics]
    let goal: Int
    let today: Date

    private let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        let scale = Double(max(days.map(\.pages).max() ?? 0, goal, 1))
        let todayStart = calendar.startOfDay(for: today)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(days) { day in
                let isToday = calendar.isDate(day.date, inSameDayAs: today)
                let fraction = day.pages > 0 ? max(0.08, Double(day.pages) / scale) : 0
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(isToday ? design.accent : design.accent.opacity(0.45))
                                .frame(height: day.pages > 0 ? max(4, proxy.size.height * fraction) : 0)
                                .widgetAccentable()
                        }
                        .frame(maxWidth: .infinity)
                        .background(alignment: .bottom) {
                            Capsule().fill(design.progressTrack.opacity(day.date > todayStart ? 0.4 : 1))
                        }
                    }
                    Text(day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? design.ink : design.secondaryInk)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue("\(day.pages) pages")
            }
        }
    }
}

struct WeeklyBarGraph: View {
    @Environment(\.widgetTheme) private var theme
    @Environment(\.widgetDesign) private var design
    let days: [DailyReadingStatistics]
    let compact: Bool

    var body: some View {
        GeometryReader { geometry in
            let maximum = max(1, days.map(\.pages).max() ?? 0)
            let availableBarHeight = max(12, geometry.size.height - (compact ? 32 : 42))
            HStack(alignment: .bottom, spacing: compact ? 3 : 8) {
                ForEach(days) { day in
                    VStack(spacing: compact ? 2 : 4) {
                        Text(day.pages.formatted())
                            .font(.system(size: compact ? 10 : 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(design.secondaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        bar
                            .frame(height: max(4, availableBarHeight * CGFloat(day.pages) / CGFloat(maximum)))
                        Text(day.date.formatted(.dateTime.weekday(compact ? .narrow : .abbreviated)))
                            .font(.system(size: compact ? 10 : 13, weight: .medium))
                            .foregroundStyle(design.secondaryInk)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue("\(day.pages) pages")
                }
            }
        }
    }

    /// Screentone prints its bars as ink hatching, like its progress bars.
    @ViewBuilder private var bar: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 3 : 5, style: .continuous)
        if theme.progressFillStyle == .striped {
            StripedFill(color: design.ink)
                .clipShape(shape)
                .overlay { shape.stroke(design.ink, lineWidth: 1) }
        } else {
            shape.fill(design.accent.gradient)
        }
    }
}

// MARK: - Theme

extension EnvironmentValues {
    /// The app theme a widget is drawn in, and its palette for the widget's
    /// colour scheme (the app's Light or Dark choice, else the system's).
    @Entry var widgetTheme: AppThemeID = .defaultTheme
    @Entry var widgetDesign: AppThemeDesign = AppThemeID.defaultTheme.design(for: .light)
    @Entry var compactPadWidget = false
}

/// Draws a widget in the theme chosen in the app: its background and print
/// texture, ink, accent and display type. Tinted and Clear Home Screens
/// replace the background and colours as they do for every widget.
struct ThemedWidget<Content: View>: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var systemMargins
    let entry: TsundokuWidgetEntry
    @ViewBuilder let content: () -> Content

    var body: some View {
        let appearance = entry.appearance
        let colorScheme = appearance.appearance.preferredColorScheme ?? systemColorScheme
        let design = appearance.theme.design(for: colorScheme)
        let compactPad = usesCompactPadLayout
        content()
            .padding(contentMargins(compactPad: compactPad))
            .foregroundStyle(design.ink)
            .tint(design.accent)
            .environment(\.widgetTheme, appearance.theme)
            .environment(\.widgetDesign, design)
            .environment(\.compactPadWidget, compactPad)
            .environment(\.colorScheme, colorScheme)
            .containerBackground(for: .widget) {
                ZStack {
                    // Default's widgets keep their grouped card colour.
                    design.surfaceStyle == .material ? design.surface : design.background
                    ThemeTextureLayer(design: design)
                }
                .environment(\.colorScheme, colorScheme)
            }
    }

    private var usesCompactPadLayout: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        // WidgetKit lays out the mini's widgets on these canvases before
        // scaling them down for the Home Screen.
        switch family {
        case .systemSmall, .systemMedium: return entry.displaySize.height == 141
        case .systemLarge, .systemExtraLarge: return entry.displaySize.height == 305.5
        default: return false
        }
    }

    private func contentMargins(compactPad: Bool) -> EdgeInsets {
        guard compactPad else { return systemMargins }
        return EdgeInsets(
            top: min(systemMargins.top, 11),
            leading: min(systemMargins.leading, 11),
            bottom: min(systemMargins.bottom, 11),
            trailing: min(systemMargins.trailing, 11)
        )
    }
}

/// A section title in the theme's display type, its symbol in the accent,
/// as the app's section headers are drawn.
struct WidgetHeader: View {
    @Environment(\.widgetDesign) private var design
    let title: String
    let systemImage: String
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: systemImage)
                .foregroundStyle(design.accent)
                .widgetAccentable()
            Text(title)
                .tracking(compact ? 0 : design.displayTracking)
        }
        .font(compact ? .subheadline.weight(.semibold) : .headline.weight(design.displayWeight))
        .fontDesign(design.displayDesign)
        .lineLimit(1)
    }
}

/// The app's progress bar: the theme's track, filled with the accent, or
/// with ink hatching in Screentone.
private struct WidgetProgressBar: View {
    @Environment(\.widgetTheme) private var theme
    @Environment(\.widgetDesign) private var design
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(design.progressTrack)
                Group {
                    if theme.progressFillStyle == .striped {
                        StripedFill(color: design.ink)
                    } else {
                        design.accent
                    }
                }
                .frame(width: proxy.size.width * min(1, max(0, value)))
                .clipShape(Capsule())
                .widgetAccentable()
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

private struct WidgetPlayButton: View {
    @Environment(\.widgetDesign) private var design
    let size: CGFloat

    var body: some View {
        Image(systemName: "play.circle.fill")
            .resizable()
            .widgetAccentedRenderingMode(.fullColor)
            .symbolRenderingMode(.palette)
            .foregroundStyle(design.accentInk, design.accent)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private func progressLabel(_ item: SystemResumeItem) -> String { item.progressLabel }

private func compactProgressLabel(_ item: SystemResumeItem) -> String { item.compactProgressLabel }

extension TsundokuSystemSnapshot {
    static let preview: Self = {
        let item = SystemResumeItem(
            serverID: "preview",
            seriesID: "series",
            bookID: "book",
            seriesTitle: "We Never Learn",
            bookTitle: "Volume 7",
            page: 37,
            pageCount: 192,
            readAt: .now
        )
        return Self(
            series: [SystemSeriesSummary(serverID: "preview", seriesID: "series", title: "We Never Learn")],
            recentItems: [item],
            statistics: ReadingStatistics(
                pagesToday: 42,
                pagesThisWeek: 186,
                currentWeek: zip(0..<7, [18, 31, 22, 42, 37, 24, 12]).compactMap { offset, pages in
                    Calendar.current.date(byAdding: .day, value: offset - 6, to: .now).map {
                        DailyReadingStatistics(date: $0, pages: pages)
                    }
                },
                // The widget gallery shows a plausible year of reading.
                recentDays: (0..<366).compactMap { offset in
                    let pattern = [0, 18, 31, 0, 42, 12, 24, 55, 0, 8, 37, 20, 0, 0, 28]
                    let pages = pattern[(offset * 7 + offset / 9) % pattern.count]
                    let start = Calendar.current.startOfDay(for: .now)
                    return Calendar.current.date(byAdding: .day, value: -offset, to: start).map {
                        DailyReadingStatistics(date: $0, pages: offset < 7 ? [12, 24, 37, 42, 22, 31, 18][offset] : pages)
                    }
                },
                goal: 40,
                currentStreak: 9,
                longestStreak: 23
            ),
            generatedAt: .now
        )
    }()
}

@main
struct TsundokuWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinueReadingWidget()
        ContinueReadingAccessoryWidget()
        ContinueReadingControl()
        ReadingStatisticsWidget()
        ReadingCalendarWidget()
        ReadingActivityWidget()
        DownloadLiveActivity()
    }
}
