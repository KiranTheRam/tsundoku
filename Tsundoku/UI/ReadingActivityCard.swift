import SwiftUI

/// The last 12 months in GitHub's layout: a column per week, a labelled
/// row per weekday, month names and a divider where each month starts.
/// Tapping a square shows its total in place; the map never moves.
struct ReadingActivityCard: View {
    let layout: ReadingActivityLayout
    let goal: Int
    let palette: ReadingStatsPalette
    let onSelect: (Date) -> Void

    @State private var tooltipDay: Date?
    @State private var width: CGFloat = 0

    private let labelWidth: CGFloat = 30
    private let monthRowHeight: CGFloat = 16

    var body: some View {
        // Squares fill the card on iPad and stay readable on iPhone,
        // where the weeks scroll and open on the latest.
        let step = min(18, max(14, (width - labelWidth) / CGFloat(layout.columns)))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Activity", systemImage: "square.grid.3x3.fill").displayHeader().font(.headline)
                Spacer()
                Text("Last 12 months")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.design.secondaryInk)
            }
            Text("Each column is a week and each row a weekday. Tap a square to see its pages.")
                .font(.caption)
                .foregroundStyle(palette.design.secondaryInk)
            HStack(alignment: .top, spacing: 0) {
                weekdayLabels(step: step)
                ScrollView(.horizontal, showsIndicators: false) {
                    grid(step: step)
                }
                .frame(width: max(0, width - labelWidth))
                .defaultScrollAnchor(.trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack {
                Text("\(layout.totalPages.formatted()) pages on \(layout.activeDays.formatted()) days")
                Spacer()
                ReadingHeatLegend(palette: palette.heat)
            }
            .font(.caption)
            .foregroundStyle(palette.design.secondaryInk)
        }
        .padding(14)
        .cardSurface()
        .sensoryFeedback(.selection, trigger: tooltipDay)
        .accessibilityIdentifier("stats.activity")
    }

    private func weekdayLabels(step: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: monthRowHeight)
            ForEach(Array(layout.weekdays.enumerated()), id: \.offset) { _, name in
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
        let selected = tooltipDay
        // One Canvas: hundreds of small views in a horizontal scroll view
        // were left undrawn away from the trailing edge.
        return Canvas { context, _ in
            for label in layout.monthLabels {
                context.draw(
                    Text(label.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink),
                    at: CGPoint(x: step * CGFloat(label.column), y: monthRowHeight / 2),
                    anchor: .leading
                )
            }
            for cell in layout.cells where !cell.isFuture {
                let rect = CGRect(
                    x: step * CGFloat(cell.column),
                    y: monthRowHeight + step * CGFloat(cell.row),
                    width: size,
                    height: size
                )
                let shape = Path(roundedRect: rect, cornerRadius: max(2, size * 0.22), style: .continuous)
                context.fill(shape, with: .color(heat.fill(level: cell.level)))
                if cell.id == selected {
                    context.stroke(shape, with: .color(ink), lineWidth: 1.5)
                } else if cell.isToday {
                    context.stroke(shape, with: .color(accent), lineWidth: 1.5)
                }
            }
            context.translateBy(x: 0, y: monthRowHeight)
            context.stroke(dividers(step: step, gap: gap), with: .color(divider), lineWidth: 1)
        }
        .frame(width: gridWidth, height: monthRowHeight + step * 7)
        .drawingGroup()
        .overlay {
            if let tooltipDay, let cell = layout.cells.first(where: { $0.id == tooltipDay }) {
                tooltip(for: cell, step: step, gridWidth: gridWidth)
            }
        }
        .contentShape(.rect)
        .onTapGesture { location in
            let column = Int(location.x / step)
            let row = Int((location.y - monthRowHeight) / step)
            guard location.y >= monthRowHeight, let cell = layout.cell(column: column, row: row),
                  !cell.isFuture, tooltipDay != cell.id else {
                withAnimation(.snappy) { tooltipDay = nil }
                return
            }
            withAnimation(.snappy) { tooltipDay = cell.id }
            onSelect(cell.id)
        }
        .accessibilityElement()
        .accessibilityLabel("Reading over the last 12 months")
        .accessibilityValue("\(layout.totalPages) pages on \(layout.activeDays) days. Days are listed in the Reading Calendar.")
    }

    /// GitHub's stepped month boundary: down the left of the month's first
    /// day and every day below it, across, and down the next column above.
    private func dividers(step: CGFloat, gap: CGFloat) -> Path {
        Path { path in
            for start in layout.monthStarts {
                let left = CGFloat(start.column) * step - gap / 2
                let right = left + step
                let split = CGFloat(start.row) * step - gap / 2
                let bottom = step * 7 - gap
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

    private func tooltip(for cell: ReadingActivityLayout.Cell, step: CGFloat, gridWidth: CGFloat) -> some View {
        let tooltipWidth: CGFloat = 132
        let centre = step * (CGFloat(cell.column) + 0.5)
        let x = min(max(0, centre - tooltipWidth / 2), gridWidth - tooltipWidth)
        // Below the square in the top rows, above it otherwise.
        let below = cell.row < 3
        let y = monthRowHeight + step * CGFloat(cell.row) + (below ? step + 4 : -48)
        return VStack(spacing: 1) {
            Text(cell.pages == 1 ? "1 page" : "\(cell.pages.formatted()) pages")
                .font(.caption.weight(.bold))
            Text(cell.id.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption2)
                .foregroundStyle(palette.design.secondaryInk)
            if goal > 0, cell.pages >= goal {
                Text("Goal met")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(width: tooltipWidth, height: 44)
        .background(palette.design.elevatedSurface, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(palette.design.hairline) }
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        .position(x: x + tooltipWidth / 2, y: y + 22)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
        .allowsHitTesting(false)
        .accessibilityIdentifier("stats.activityTooltip")
    }
}
