import SwiftUI

// Shared with the widget extension: no app state or app assets.

/// Colours for reading heatmaps: the theme's track for empty days and the
/// accent, deepening with the level.
struct ReadingHeatPalette {
    let accent: Color
    let design: AppThemeDesign

    func fill(level: Int) -> Color {
        switch level {
        case 0: design.progressTrack
        case 1: accent.opacity(0.3)
        case 2: accent.opacity(0.5)
        case 3: accent.opacity(0.75)
        default: accent
        }
    }

    /// Day numbers stay legible on light and dark squares.
    func number(level: Int, isFuture: Bool) -> Color {
        if isFuture { return design.tertiaryInk }
        return level >= 3 ? .white : design.ink
    }
}

/// Draws a `ReadingCalendarLayout`. Squares keep their identity (the day),
/// so changing layouts inside an animation moves and resizes them.
struct ReadingCalendarHeatmap: View {
    let layout: ReadingCalendarLayout
    let palette: ReadingHeatPalette
    var selectedDay: Date?
    var maximumCellSize: CGFloat = 44
    var onSelect: ((Date) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            let step = min(
                maximumCellSize,
                proxy.size.width / CGFloat(max(1, layout.columns)),
                proxy.size.height / CGFloat(max(1, layout.rows))
            )
            let gap = max(1.5, step * (layout.isYear ? 0.16 : 0.12))
            let gridWidth = step * CGFloat(layout.columns)
            let gridHeight = step * CGFloat(layout.rows)
            ZStack(alignment: .topLeading) {
                ForEach(layout.labels) { label in
                    Text(label.text)
                        .font(.system(size: max(9, min(14, step * (label.isMonth ? 1.15 : 0.5))),
                                      weight: label.isMonth ? .semibold : .medium))
                        .foregroundStyle(label.isMonth ? palette.design.ink : palette.design.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: step * CGFloat(label.span) - gap, height: step - gap,
                               alignment: label.isMonth ? .bottomLeading : .center)
                        .offset(x: step * CGFloat(label.column), y: step * CGFloat(label.row))
                        .transition(.opacity)
                }
                ForEach(layout.cells) { cell in
                    square(cell, size: step - gap)
                        .offset(x: step * CGFloat(cell.column), y: step * CGFloat(cell.row))
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
            // One target for the whole grid picks the nearest day, so the
            // small squares of a year (and the gaps) are easy to hit.
            .contentShape(.rect)
            .onTapGesture { location in
                guard let onSelect, let day = nearestDay(to: location, step: step) else { return }
                onSelect(day)
            }
            .allowsHitTesting(onSelect != nil)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(CGFloat(max(1, layout.columns)) / CGFloat(max(1, layout.rows)), contentMode: .fit)
    }

    @ViewBuilder
    private func square(_ cell: ReadingCalendarLayout.Cell, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(1.5, size * 0.24), style: .continuous)
        let isSelected = cell.id == selectedDay
        let base = shape
            .fill(cell.isFuture ? palette.design.progressTrack.opacity(0.35) : palette.fill(level: cell.level))
            .overlay {
                if isSelected {
                    shape.stroke(palette.design.ink, lineWidth: size > 16 ? 2 : 1.5)
                } else if cell.isToday {
                    shape.stroke(palette.accent, lineWidth: size > 16 ? 1.5 : 1)
                }
            }
            .overlay {
                if layout.showsDayNumbers, size >= 20 {
                    Text(cell.dayNumber.formatted())
                        .font(.system(size: size * 0.4, weight: cell.isToday ? .bold : .medium, design: .rounded))
                        .foregroundStyle(palette.number(level: cell.level, isFuture: cell.isFuture))
                }
            }
            .frame(width: size, height: size)
        if let onSelect, !cell.isFuture {
            base
                .accessibilityElement()
                .accessibilityAction { onSelect(cell.id) }
                .accessibilityLabel(cell.id.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .accessibilityValue("\(cell.pages) pages")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            base.accessibilityHidden(true)
        }
    }
}

extension ReadingCalendarHeatmap {
    /// The past day whose square is nearest a tap, within one square of it.
    func nearestDay(to location: CGPoint, step: CGFloat) -> Date? {
        ReadingCalendarLayout.nearestCell(
            in: layout.cells.filter { !$0.isFuture },
            column: location.x / step - 0.5,
            row: location.y / step - 0.5
        )?.id
    }
}

/// The heatmap's key: faint to full colour.
struct ReadingHeatLegend: View {
    let palette: ReadingHeatPalette
    var showsGoalNote = false
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 2 : 4) {
            Text("Less")
            ForEach(0..<5) { level in
                RoundedRectangle(cornerRadius: 2)
                    .fill(palette.fill(level: level))
                    .frame(width: compact ? 8 : 11, height: compact ? 8 : 11)
            }
            Text("More")
            if showsGoalNote {
                Spacer(minLength: 4)
                Text("Full colour: goal met")
            }
        }
        .font(.system(size: compact ? 10 : 12))
        .foregroundStyle(palette.design.secondaryInk)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsGoalNote ? "Stronger colour means more pages; full colour met the goal" : "Stronger colour means more pages")
    }
}
