import Charts
import SwiftUI

/// Settings > Reading Statistics: reading across devices by day, week,
/// month and year, a calendar heatmap, streaks, the daily goal, top
/// titles, and editing a day's total.
struct ReadingStatisticsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @State private var scale: ReadingStatsScale = .week
    @State private var anchor = Date.now
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var editingDay: ReadingDayEditTarget?
    @State private var showsGoalEditor = false

    private let calendar = Calendar.current
    private static let animation = Animation.smooth(duration: 0.45)

    var body: some View {
        let today = Date.now
        let history = appState.readingHistory(calendar: calendar)
        let goal = appState.readingGoal.pagesPerDay
        let period = ReadingPeriod.containing(anchor, scale: scale, calendar: calendar)
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let palette = ReadingStatsPalette(
            accent: theme.accent(for: .settings, colorScheme: colorScheme),
            design: design
        )
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                overview(history: history, goal: goal, today: today, palette: palette)
                scalePicker
                periodHeader(period: period, history: history, today: today)
                summaryGrid(history.summary(for: period, goal: goal, today: today), goal: goal, palette: palette)
                ReadingStatsChartCard(
                    bars: history.chartBars(for: period, today: today),
                    scale: scale,
                    goal: goal,
                    selectedDay: selectedDay,
                    missingHourlyDetail: scale == .day && history.day(period.interval.start).pages > 0
                        && !history.day(period.interval.start).hasHourlyDetail,
                    palette: palette,
                    onSelectDay: { day in select(day: day) },
                    onOpenMonth: open(month:)
                )
                ReadingStatsCalendarCard(
                    history: history,
                    period: period,
                    goal: goal,
                    today: today,
                    selectedDay: selectedDay,
                    palette: palette,
                    onSelect: { day in select(day: day) }
                )
                selectedDayCard(history.day(selectedDay), goal: goal, palette: palette)
                titlesCard("Top Series", symbol: "books.vertical", titles: history.topSeries(in: period),
                           periodHasPages: history.summary(for: period, goal: 0, today: today).pages > 0, palette: palette)
                titlesCard("Top Books", symbol: "book", titles: history.topBooks(in: period),
                           periodHasPages: history.summary(for: period, goal: 0, today: today).pages > 0, palette: palette)
                Text("Counts settled forward reading across your devices. Restores, scrubbing and moving backward do not add pages. EPUBs count sections, because rendered pages vary by device and typography. Reading time counts while you turn pages or scroll, up to five minutes between moves. Hours, time and titles are recorded from this update on.")
                    .font(.footnote)
                    .foregroundStyle(design.secondaryInk)
                    .padding(.horizontal, 4)
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .appThemeBackground(grouped: true)
        .navigationTitle("Reading Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsGoalEditor = true } label: {
                    Label("Daily Goal", systemImage: "target")
                }
                .accessibilityIdentifier("stats.goal")
            }
        }
        .sheet(item: $editingDay) { target in
            ReadingDayEditor(target: target)
        }
        .sheet(isPresented: $showsGoalEditor) {
            ReadingGoalEditor(goal: goal)
        }
        .sensoryFeedback(.selection, trigger: selectedDay)
        .sensoryFeedback(.selection, trigger: scale)
    }

    // MARK: Sections

    private func overview(history: ReadingHistory, goal: Int, today: Date, palette: ReadingStatsPalette) -> some View {
        let pagesToday = history.pages(on: today)
        let streaks = history.streaks(today: today)
        return HStack(spacing: 12) {
            Button { showsGoalEditor = true } label: {
                HStack(spacing: 12) {
                    ReadingGoalRing(progress: goal > 0 ? Double(pagesToday) / Double(goal) : 0, palette: palette)
                        .frame(width: 52, height: 52)
                        .overlay {
                            Image(systemName: goal > 0 && pagesToday >= goal ? "checkmark" : "book.pages")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pagesToday.formatted())
                            .font(.title2.weight(.bold))
                            .contentTransition(.numericText())
                        Text(goal > 0 ? "of \(goal.formatted()) today" : "pages today")
                            .font(.caption)
                            .foregroundStyle(palette.design.secondaryInk)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .cardSurface()
            }
            .buttonStyle(PressableCardButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(goal > 0 ? "\(pagesToday) of \(goal) pages today" : "\(pagesToday) pages today")
            .accessibilityHint("Sets the daily goal")

            HStack(spacing: 12) {
                Image(systemName: "flame.fill")
                    .font(.title2)
                    .foregroundStyle(streaks.current > 0 ? palette.accent : palette.design.tertiaryInk)
                    .symbolEffect(.bounce, value: streaks.current)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(streaks.current == 1 ? "1 day" : "\(streaks.current) days")
                        .font(.title2.weight(.bold))
                        .contentTransition(.numericText())
                    Text("Longest \(streaks.longest.formatted())")
                        .font(.caption)
                        .foregroundStyle(palette.design.secondaryInk)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .cardSurface()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Reading streak \(streaks.current) days, longest \(streaks.longest) days")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var scalePicker: some View {
        Picker("View", selection: Binding(
            get: { scale },
            set: { newScale in withAnimation(Self.animation) { changeScale(to: newScale) } }
        )) {
            ForEach(ReadingStatsScale.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("stats.scale")
    }

    private func periodHeader(period: ReadingPeriod, history: ReadingHistory, today: Date) -> some View {
        let current = ReadingPeriod.containing(today, scale: scale, calendar: calendar)
        let earliest = history.firstDay.map { ReadingPeriod.containing($0, scale: scale, calendar: calendar) }
        let canGoBack = period.interval.start > min(earliest?.interval.start ?? current.interval.start, current.interval.start)
        let canGoForward = period.interval.start < current.interval.start
        return HStack {
            Button { move(by: -1, period: period, today: today) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(!canGoBack)
            .accessibilityLabel("Previous \(scale.title.lowercased())")
            .accessibilityIdentifier("stats.previous")
            Spacer()
            Text(period.title(today: today, calendar: calendar))
                .displayHeader()
                .id(period.title(today: today, calendar: calendar))
                .transition(.blurReplace)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
            Button { move(by: 1, period: period, today: today) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(!canGoForward)
            .accessibilityLabel("Next \(scale.title.lowercased())")
            .accessibilityIdentifier("stats.next")
        }
        .font(.body.weight(.semibold))
    }

    private func summaryGrid(_ summary: ReadingPeriodSummary, goal: Int, palette: ReadingStatsPalette) -> some View {
        var tiles: [(String, String, String)] = [
            ("Pages", summary.pages.formatted(), "book.pages"),
            ("Reading Time", ReadingStatsFormat.duration(summary.seconds), "clock"),
        ]
        if scale != .day {
            tiles.append(("Daily Average", summary.averagePerDay.formatted(.number.precision(.fractionLength(0...1))), "chart.bar"))
            tiles.append(("Days Read", "\(summary.activeDays) of \(summary.elapsedDays)", "calendar"))
        }
        tiles.append(("Pages per Hour", summary.pagesPerHour.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—", "speedometer"))
        if scale != .day {
            if goal > 0 {
                tiles.append(("Goal Days", summary.goalDays.formatted(), "target"))
            } else if let best = summary.bestDay {
                tiles.append(("Best Day", "\(best.pages.formatted()) · \(best.date.formatted(.dateTime.month(.abbreviated).day()))", "star"))
            }
        }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(tiles, id: \.0) { title, value, symbol in
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: symbol)
                        .font(.caption)
                        .foregroundStyle(palette.design.secondaryInk)
                        .labelStyle(ReadingStatsTileLabelStyle(iconColor: palette.accent))
                    Text(value)
                        .font(.title3.weight(.semibold))
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .cardSurface()
                .accessibilityElement(children: .combine)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
    }

    private func selectedDayCard(_ day: ReadingDay, goal: Int, palette: ReadingStatsPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        .font(.headline)
                    HStack(spacing: 6) {
                        Text("\(day.pages.formatted()) pages")
                            .contentTransition(.numericText())
                        if day.seconds > 0 { Text("· \(ReadingStatsFormat.duration(day.seconds))") }
                        if goal > 0, day.pages >= goal {
                            Image(systemName: "target").foregroundStyle(palette.accent)
                                .accessibilityLabel("Goal met")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(palette.design.secondaryInk)
                    if day.isEdited {
                        Text("Edited: \(day.recordedPages.formatted()) recorded, \(day.adjustment > 0 ? "+" : "")\(day.adjustment.formatted()) by hand")
                            .font(.caption)
                            .foregroundStyle(palette.design.tertiaryInk)
                    }
                }
                Spacer()
                Button("Edit") {
                    editingDay = ReadingDayEditTarget(date: day.date)
                }
                .buttonStyle(.bordered)
                .tint(palette.accent)
                .disabled(day.date > Date.now)
                .accessibilityIdentifier("stats.editDay")
            }
            let books = Dictionary(grouping: day.books, by: \.key).values
                .map { tallies in (tallies[0], tallies.reduce(0) { $0 + $1.pages }, tallies.reduce(0) { $0 + $1.seconds }) }
                .sorted { $0.1 > $1.1 }
            if !books.isEmpty {
                Divider()
                ForEach(books, id: \.0.key) { tally, pages, seconds in
                    let lines = ReaderTitleLines.image(seriesTitle: tally.seriesTitle, bookTitle: tally.bookTitle)
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lines.primary).font(.subheadline).lineLimit(1)
                            if let secondary = lines.secondary {
                                Text(secondary).font(.caption).foregroundStyle(palette.design.secondaryInk).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(ReadingStatsFormat.pagesAndTime(pages: pages, seconds: seconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.design.secondaryInk)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(14)
        .cardSurface()
        .animation(Self.animation, value: day)
    }

    private func titlesCard(
        _ title: String,
        symbol: String,
        titles: [ReadingTitleTotal],
        periodHasPages: Bool,
        palette: ReadingStatsPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).displayHeader().font(.headline)
            if titles.isEmpty {
                Text(periodHasPages
                     ? "Titles are recorded from this update on."
                     : "Nothing read in this period.")
                    .font(.subheadline)
                    .foregroundStyle(palette.design.secondaryInk)
            } else {
                let maximum = max(1, titles.map(\.pages).max() ?? 1)
                ForEach(Array(titles.enumerated()), id: \.element.id) { index, total in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(palette.accent)
                                .frame(width: 18, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(total.title).font(.subheadline).lineLimit(1)
                                if let subtitle = total.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(palette.design.secondaryInk).lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(ReadingStatsFormat.pagesAndTime(pages: total.pages, seconds: total.seconds))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.design.secondaryInk)
                        }
                        GeometryReader { proxy in
                            Capsule().fill(palette.design.progressTrack)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(palette.accent)
                                        .frame(width: proxy.size.width * Double(total.pages) / Double(maximum))
                                }
                        }
                        .frame(height: 4)
                        .padding(.leading, 26)
                    }
                    .accessibilityElement(children: .combine)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cardSurface()
        .animation(Self.animation, value: titles)
    }

    // MARK: Actions

    private func changeScale(to newScale: ReadingStatsScale) {
        // Keep the selected day in view: zooming out shows its week, month
        // or year, and zooming in to Day shows the day itself.
        anchor = selectedDay
        scale = newScale
    }

    private func move(by count: Int, period: ReadingPeriod, today: Date) {
        withAnimation(Self.animation) {
            let next = period.shifted(by: count, calendar: calendar)
            anchor = next.interval.start
            selectedDay = next.contains(today) ? calendar.startOfDay(for: today) : next.interval.start
        }
    }

    /// Selects a day for the card below. Only the Day view moves with it:
    /// the calendar and the other views keep their period.
    private func select(day: Date) {
        withAnimation(Self.animation) {
            selectedDay = calendar.startOfDay(for: day)
            if scale == .day { anchor = selectedDay }
        }
    }

    private func open(month: Date) {
        withAnimation(Self.animation) {
            anchor = month
            let period = ReadingPeriod.containing(month, scale: .month, calendar: calendar)
            if !period.contains(selectedDay) { selectedDay = period.interval.start }
            scale = .month
        }
    }
}

// MARK: - Shared pieces

struct ReadingStatsPalette {
    let accent: Color
    let design: AppThemeDesign

    var heat: ReadingHeatPalette { ReadingHeatPalette(accent: accent, design: design) }
}

enum ReadingStatsFormat {
    static func duration(_ seconds: Int) -> String {
        guard seconds >= 60 else { return seconds > 0 ? "<1m" : "0m" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    static func pagesAndTime(pages: Int, seconds: Int) -> String {
        seconds >= 60 ? "\(pages.formatted()) p · \(duration(seconds))" : "\(pages.formatted()) p"
    }
}

private struct ReadingStatsTileLabelStyle: LabelStyle {
    let iconColor: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(iconColor)
            configuration.title
        }
    }
}

struct ReadingGoalRing: View {
    let progress: Double
    let palette: ReadingStatsPalette

    var body: some View {
        ZStack {
            Circle().stroke(palette.design.progressTrack, lineWidth: 6)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(palette.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.smooth(duration: 0.6), value: progress)
    }
}

// MARK: - Chart

private struct ReadingStatsChartCard: View {
    let bars: [ReadingChartBar]
    let scale: ReadingStatsScale
    let goal: Int
    let selectedDay: Date
    let missingHourlyDetail: Bool
    let palette: ReadingStatsPalette
    let onSelectDay: (Date) -> Void
    let onOpenMonth: (Date) -> Void

    /// The bar whose total the callout shows.
    @State private var calloutID: Int?

    private var showsGoal: Bool { goal > 0 && (scale == .week || scale == .month) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(palette.design.secondaryInk)
            Chart {
                ForEach(bars) { bar in
                    BarMark(
                        x: .value("Period", String(bar.id)),
                        y: .value("Pages", bar.pages),
                        width: .ratio(scale == .month ? 0.7 : 0.6)
                    )
                    .foregroundStyle(color(for: bar))
                    .clipShape(.rect(cornerRadius: scale == .month ? 2 : 4))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        if bar.id == calloutID {
                            callout(for: bar)
                        }
                    }
                }
                if showsGoal {
                    RuleMark(y: .value("Goal", goal))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(palette.design.secondaryInk)
                }
            }
            .chartXAxis {
                AxisMarks(values: labelledIDs) { value in
                    AxisValueLabel {
                        if let id = value.as(String.self), let index = Int(id), bars.indices.contains(index) {
                            Text(bars[index].label).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(palette.design.hairline)
                    AxisValueLabel()
                }
            }
            // Headroom so the callout above the tallest bar stays inside.
            .chartYScale(domain: 0...yMaximum)
            .chartXScale(domain: bars.map { String($0.id) })
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(.rect)
                        .onTapGesture { location in
                            guard let frame = proxy.plotFrame else { return }
                            let x = location.x - geometry[frame].origin.x
                            guard let id: String = proxy.value(atX: x), let index = Int(id),
                                  bars.indices.contains(index), !bars[index].isFuture else {
                                withAnimation(.snappy) { calloutID = nil }
                                return
                            }
                            tap(bars[index])
                        }
                }
            }
            .frame(height: 210)
            .overlay {
                if missingHourlyDetail || bars.allSatisfy({ $0.pages == 0 }) {
                    Text(missingHourlyDetail ? "Hourly detail is recorded from this update on." : "No reading")
                        .font(.caption)
                        .foregroundStyle(palette.design.secondaryInk)
                        .padding(8)
                        .background(palette.design.surface, in: .capsule)
                }
            }
            .accessibilityIdentifier("stats.chart")
        }
        .padding(14)
        .cardSurface()
        .animation(.smooth(duration: 0.45), value: bars)
        .sensoryFeedback(.selection, trigger: calloutID)
        // A new period or scale starts without a callout.
        .onChange(of: bars.first?.start) { _, _ in calloutID = nil }
        .onChange(of: scale) { _, _ in calloutID = nil }
    }

    private func callout(for bar: ReadingChartBar) -> some View {
        VStack(spacing: 1) {
            Text(bar.pages == 1 ? "1 page" : "\(bar.pages.formatted()) pages")
                .font(.caption.weight(.bold))
            Text(bar.detail)
                .font(.caption2)
                .foregroundStyle(palette.design.secondaryInk)
            if scale == .year {
                Text("Tap again to open")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(palette.design.elevatedSurface, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(palette.design.hairline) }
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
        .accessibilityIdentifier("stats.chartCallout")
    }

    private func tap(_ bar: ReadingChartBar) {
        if scale == .year, calloutID == bar.id {
            onOpenMonth(bar.start)
            return
        }
        withAnimation(.snappy) { calloutID = bar.id }
        if let day = bar.day { onSelectDay(day) }
    }

    private var yMaximum: Int {
        let tallest = max(bars.map(\.pages).max() ?? 0, showsGoal ? goal : 0, 4)
        return Int((Double(tallest) * 1.3).rounded(.up))
    }

    private var caption: String {
        switch scale {
        case .day: "Pages by hour · tap a bar for its total"
        case .week, .month: "Pages by day · tap a bar for its total"
        case .year: "Pages by month · tap a month for its total"
        }
    }

    private var labelledIDs: [String] {
        let step = switch scale {
        case .day: 6
        case .week, .year: 1
        case .month: 5
        }
        return bars.filter { scale == .month ? ($0.id == 0 || ($0.id + 1) % step == 0) : $0.id % step == 0 }
            .map { String($0.id) }
    }

    private func color(for bar: ReadingChartBar) -> Color {
        if let calloutID { return bar.id == calloutID ? palette.accent : palette.accent.opacity(0.4) }
        if let day = bar.day, day == selectedDay { return palette.accent }
        if scale == .day || scale == .year { return palette.accent }
        return palette.accent.opacity(0.55)
    }
}

// MARK: - Calendar heatmap

private struct ReadingStatsCalendarCard: View {
    let history: ReadingHistory
    let period: ReadingPeriod
    let goal: Int
    let today: Date
    let selectedDay: Date
    let palette: ReadingStatsPalette
    let onSelect: (Date) -> Void

    @State private var width: CGFloat = 0

    var body: some View {
        let layout = history.calendarLayout(
            for: period, goal: goal, today: today, monthsPerRow: width >= 560 ? 6 : 4
        )
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Reading Calendar", systemImage: "calendar").displayHeader().font(.headline)
                Spacer()
                if period.scale == .day {
                    Text(period.interval.start.formatted(.dateTime.month(.wide)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.design.secondaryInk)
                }
            }
            Text(layout.isYear
                 ? "Each square is a day; the stronger the colour, the more pages. Tap a day to see it below."
                 : "The stronger the colour, the more pages. Tap a day to see it below.")
                .font(.caption)
                .foregroundStyle(palette.design.secondaryInk)
            ReadingCalendarHeatmap(
                layout: layout,
                palette: palette.heat,
                selectedDay: selectedDay,
                maximumCellSize: 46,
                onSelect: onSelect
            )
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            ReadingHeatLegend(palette: palette.heat, showsGoalNote: goal > 0)
        }
        .padding(14)
        .cardSurface()
        .accessibilityIdentifier("stats.heatmap")
    }
}

// MARK: - Editors

struct ReadingDayEditTarget: Identifiable {
    let date: Date
    var id: Date { date }
}

private struct ReadingDayEditor: View {
    enum Mode: String, CaseIterable, Identifiable {
        case total = "Set Total"
        case adjust = "Add or Remove"
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let target: ReadingDayEditTarget
    @State private var mode: Mode = .total
    @State private var total = 0
    @State private var amount = 0
    @State private var removes = false
    @State private var didLoad = false

    var body: some View {
        let day = appState.readingHistory().day(target.date)
        let newTotal = mode == .total ? max(0, total) : max(0, day.pages + (removes ? -amount : amount))
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Recorded", value: day.recordedPages.formatted())
                    if day.isEdited {
                        LabeledContent("Edited by hand", value: (day.adjustment > 0 ? "+" : "") + day.adjustment.formatted())
                    }
                    LabeledContent("Total", value: day.pages.formatted())
                }
                .themedListRow()
                Section {
                    Picker("Edit", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("stats.editMode")
                    if mode == .total {
                        LabeledContent("Pages") {
                            TextField("Pages", value: $total, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("stats.editTotal")
                        }
                    } else {
                        Picker("Change", selection: $removes) {
                            Text("Add").tag(false)
                            Text("Remove").tag(true)
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Pages") {
                            TextField("Pages", value: $amount, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("stats.editAmount")
                        }
                    }
                    LabeledContent("New Total", value: newTotal.formatted())
                        .contentTransition(.numericText())
                } footer: {
                    Text("Your devices keep counting: reading recorded on this day later still adds to the total.")
                }
                .themedListRow()
                if day.isEdited {
                    Section {
                        Button("Reset to Recorded", role: .destructive) {
                            appState.resetReadingAdjustment(on: target.date)
                            dismiss()
                        }
                    }
                    .themedListRow()
                }
            }
            .themedScrollContent()
            .navigationTitle(target.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if mode == .total {
                            appState.setReadingTotal(total, on: target.date)
                        } else {
                            appState.adjustReading(by: removes ? -amount : amount, on: target.date)
                        }
                        dismiss()
                    }
                    .disabled(newTotal == day.pages)
                    .accessibilityIdentifier("stats.editSave")
                }
            }
            .animation(.smooth, value: mode)
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                total = day.pages
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ReadingGoalEditor: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var pages: Int

    init(goal: Int) {
        _enabled = State(initialValue: goal > 0)
        _pages = State(initialValue: goal > 0 ? goal : 20)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Daily Goal", isOn: $enabled.animation())
                        .accessibilityIdentifier("stats.goalToggle")
                    if enabled {
                        Stepper(value: $pages, in: 1...2000, step: pages < 20 ? 1 : 5) {
                            LabeledContent("Pages per Day", value: pages.formatted())
                                .contentTransition(.numericText())
                        }
                        .accessibilityIdentifier("stats.goalStepper")
                    }
                } footer: {
                    Text("Today's ring fills toward the goal, and goal days show darkest on the heatmap. The goal syncs to your other devices.")
                }
                .themedListRow()
            }
            .themedScrollContent()
            .navigationTitle("Daily Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        appState.setReadingGoal(enabled ? pages : 0)
                        dismiss()
                    }
                    .accessibilityIdentifier("stats.goalSave")
                }
            }
        }
        .presentationDetents([.medium])
    }
}
