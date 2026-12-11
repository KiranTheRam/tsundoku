import SwiftUI

/// Which day map the statistics page shows in its one heatmap card. The
/// Reading Calendar and Activity map are alternative views of the same
/// reading, switched by the toggle at the top right of the card.
enum ReadingHeatmapStyle: String, CaseIterable, Identifiable {
    case calendar, activity
    static let storageKey = "stats.heatmapStyle"
    var id: String { rawValue }
    var title: String { self == .calendar ? "Reading Calendar" : "Activity" }
    var symbol: String { self == .calendar ? "calendar" : "square.grid.3x3.fill" }
}

/// The compact Calendar/Activity switch in the heatmap card's header.
struct ReadingHeatmapStyleToggle: View {
    @Binding var style: ReadingHeatmapStyle

    var body: some View {
        Picker("View", selection: $style) {
            ForEach(ReadingHeatmapStyle.allCases) { option in
                Image(systemName: option.symbol)
                    .accessibilityLabel(option.title)
                    .tag(option)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityIdentifier("stats.heatmapStyle")
    }
}

/// Follows the statistics picker and period navigation. Day shows hours,
/// Week shows days, and Month/Year use GitHub-style week columns.
struct ReadingActivityCard: View {
    let layout: ReadingActivityLayout
    let goal: Int
    let palette: ReadingStatsPalette
    @Binding var style: ReadingHeatmapStyle
    let onSelect: (Date) -> Void

    @State private var tooltipID: String?
    @State private var width: CGFloat = 0
    @State private var scrollOffset: CGFloat = 0

    private var labelWidth: CGFloat { layout.period.scale == .week ? 0 : 30 }
    private let monthRowHeight: CGFloat = 16

    var body: some View {
        // Squares fill the card on iPad and stay readable on iPhone,
        // where the weeks scroll and open on the latest.
        let maximum: CGFloat = switch layout.period.scale {
        case .day: 28
        case .week: 44
        case .month: 36
        case .year: 18
        }
        let step = min(maximum, max(14, (width - labelWidth) / CGFloat(layout.columns)))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Activity", systemImage: "square.grid.3x3.fill").displayHeader().font(.headline)
                Spacer()
                ReadingHeatmapStyleToggle(style: $style)
            }
            Text(explanation)
                .font(.caption)
                .foregroundStyle(palette.design.secondaryInk)
            HStack(alignment: .top, spacing: 0) {
                weekdayLabels(step: step)
                ScrollView(.horizontal, showsIndicators: false) {
                    grid(step: step)
                }
                .frame(width: max(0, width - labelWidth))
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.x + geometry.contentInsets.leading
                } action: { _, value in scrollOffset = value }
                .overlay(alignment: .topLeading) {
                    if let tooltipID, let cell = layout.cells.first(where: { $0.id == tooltipID }),
                       let center = ReadingActivityTooltipGeometry.center(
                           column: cell.column, step: Double(step), offset: Double(scrollOffset),
                           viewportWidth: Double(max(0, width - labelWidth))) {
                        tooltip(for: cell, step: step, viewportWidth: max(0, width - labelWidth), center: CGFloat(center))
                    }
                }
                .defaultScrollAnchor(layout.period.scale == .year ? .trailing : .leading)
                .defaultScrollAnchor(.leading, for: .alignment)
                .id("\(layout.period.scale.rawValue):\(layout.period.interval.start.timeIntervalSince1970)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack {
                Text("\(layout.totalPages.formatted()) pages · \(layout.activeCells.formatted()) active \(layout.isHourly ? "hours" : "days")")
                Spacer()
                ReadingHeatLegend(palette: palette.heat)
            }
            .font(.caption)
            .foregroundStyle(palette.design.secondaryInk)
            if layout.isHourly && ((!layout.hasHourlyDetail && layout.totalPages > 0) || layout.hourlyTotalDiffers) {
                Text(layout.hasHourlyDetail
                     ? "Hourly cells show recorded hourly detail. Older reading and daily edits are included only in the total."
                     : "Hourly detail is recorded from the statistics update on.")
                    .font(.caption)
                    .foregroundStyle(palette.design.secondaryInk)
            }
        }
        .padding(14)
        .cardSurface()
        .sensoryFeedback(.selection, trigger: tooltipID)
        .onChange(of: layout.period) { _, _ in tooltipID = nil }
        .accessibilityIdentifier("stats.activity")
    }

    private var explanation: String {
        switch layout.period.scale {
        case .day: "Columns are hours; rows are AM and PM. Tap a square to see its pages."
        case .week: "Each square is a day of this week. Tap a square to see its pages."
        case .month, .year: "Each column is a week and each row a weekday. Tap a square to see its pages."
        }
    }

    private func cellDetail(_ cell: ReadingActivityLayout.Cell) -> String {
        if let hour = cell.hour {
            return "\(hour % 12 == 0 ? 12 : hour % 12) \(hour < 12 ? "AM" : "PM")"
        }
        return cell.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func weekdayLabels(step: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: monthRowHeight)
            ForEach(Array(layout.rowLabels.enumerated()), id: \.offset) { _, name in
                Text(name)
                    .font(.system(size: min(11, step * 0.68), weight: .medium))
                    .foregroundStyle(palette.design.secondaryInk)
                    .frame(width: labelWidth, height: step, alignment: .leading)
            }
        }
        .accessibilityHidden(true)
    }

    private func grid(step: CGFloat) -> some View {
        let gap = max(2, step * 0.18)
        let size = step - gap
        let gridWidth = step * CGFloat(layout.columns)
        let ink = palette.design.ink
        let divider = palette.design.secondaryInk.opacity(0.55)
        let accent = palette.accent
        let heat = palette.heat
        let selected = tooltipID
        // One Canvas: hundreds of small views in a horizontal scroll view
        // were left undrawn away from the trailing edge.
        return Canvas { context, _ in
            for label in layout.columnLabels {
                context.draw(
                    Text(label.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink),
                    at: CGPoint(x: step * CGFloat(label.column), y: monthRowHeight / 2),
                    anchor: .leading
                )
            }
            for cell in layout.cells {
                let rect = CGRect(
                    x: step * CGFloat(cell.column),
                    y: monthRowHeight + step * CGFloat(cell.row),
                    width: size,
                    height: size
                )
                let shape = Path(roundedRect: rect, cornerRadius: max(2, size * 0.22), style: .continuous)
                context.fill(shape, with: .color(heat.fill(level: cell.level).opacity(cell.isFuture ? 0.25 : 1)))
                if cell.id == selected {
                    context.stroke(shape, with: .color(ink), lineWidth: 1.5)
                } else if cell.isToday {
                    context.stroke(shape, with: .color(accent), lineWidth: 1.5)
                }
            }
            context.translateBy(x: 0, y: monthRowHeight)
            context.stroke(dividers(step: step, gap: gap), with: .color(divider), lineWidth: 1)
        }
        .frame(width: gridWidth, height: monthRowHeight + step * CGFloat(layout.rows))
        .drawingGroup()
        // Short hour/week grids need room below their cells so the scroll
        // view does not clip the tap callout.
        .padding(.bottom, layout.rows < 3 ? 52 : 0)
        .contentShape(.rect)
        .onTapGesture { location in
            let column = Int(location.x / step)
            let row = Int((location.y - monthRowHeight) / step)
            guard location.y >= monthRowHeight, let cell = layout.cell(column: column, row: row),
                  !cell.isFuture, tooltipID != cell.id else {
                withAnimation(.snappy) { tooltipID = nil }
                return
            }
            withAnimation(.snappy) { tooltipID = cell.id }
            onSelect(cell.date)
        }
        .accessibilityElement()
        .accessibilityLabel("Reading activity for \(layout.period.title(today: .now, calendar: .current))")
        .accessibilityIdentifier("stats.activityGrid")
        .accessibilityValue("\(layout.totalPages) pages. Details are also available in the chart and Reading Calendar.")
    }

    /// GitHub's stepped month boundary: down the left of the month's first
    /// day and every day below it, across, and down the next column above.
    private func dividers(step: CGFloat, gap: CGFloat) -> Path {
        Path { path in
            for start in layout.monthStarts {
                let left = CGFloat(start.column) * step - gap / 2
                let right = left + step
                let split = CGFloat(start.row) * step - gap / 2
                let bottom = step * CGFloat(layout.rows) - gap
                if start.row == 0 {
                    path.move(to: CGPoint(x: left, y: -gap / 2))
                    path.addLine(to: CGPoint(x: left, y: bottom))
                } else {
                    path.move(to: CGPoint(x: left, y: bottom))
                    path.addLine(to: CGPoint(x: left, y: split))
                    path.addLine(to: CGPoint(x: right, y: split))
                    path.addLine(to: CGPoint(x: right, y: -gap / 2))
                }
            }
        }
    }

    private func tooltip(for cell: ReadingActivityLayout.Cell, step: CGFloat, viewportWidth: CGFloat, center: CGFloat) -> some View {
        let tooltipWidth = min(132, viewportWidth)
        // Below the square in the top rows, above it otherwise.
        let below = cell.row < 3
        let y = monthRowHeight + step * CGFloat(cell.row) + (below ? step + 4 : -48)
        return VStack(spacing: 1) {
            Text(cell.pages == 1 ? "1 page" : "\(cell.pages.formatted()) pages")
                .font(.caption.weight(.bold))
            Text(cellDetail(cell))
                .font(.caption2)
                .foregroundStyle(palette.design.secondaryInk)
            if !layout.isHourly, goal > 0, cell.pages >= goal {
                Text("Goal met")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(width: tooltipWidth, height: 44)
        .background(palette.design.elevatedSurface, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(palette.design.hairline) }
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        .position(x: center, y: y + 22)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.activityTooltip")
    }
}
