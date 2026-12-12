import SwiftUI

// Shared with the widget extension, so this file must not use `AppState`
// or the app's asset catalog.

/// How many recent weeks fit a space, and how large their squares are.
struct ReadingActivityGridFit: Equatable {
    let weeks: Int
    let step: CGFloat

    /// The height of the month-name row above the squares.
    static func monthRowHeight(step: CGFloat) -> CGFloat { max(11, min(14, step * 0.8)) }

    /// Squares as large as the height allows (up to `maximumStep`), then as
    /// many weeks as fit the width, between `minimumWeeks` and `maximumWeeks`.
    /// The squares shrink if even the minimum does not fit.
    static func make(
        width: CGFloat,
        height: CGFloat?,
        labelWidth: CGFloat,
        maximumStep: CGFloat,
        minimumWeeks: Int = 4,
        maximumWeeks: Int = 53
    ) -> ReadingActivityGridFit {
        let available = max(1, width - labelWidth)
        var step = maximumStep
        if let height, height > 0 {
            // Seven rows plus the month row: solve step * 7 + row = height.
            step = min(step, max(4, (height - monthRowHeight(step: step)) / 7))
        }
        let weeks = min(maximumWeeks, max(minimumWeeks, Int(available / step)))
        return ReadingActivityGridFit(weeks: weeks, step: min(step, available / CGFloat(weeks)))
    }
}

/// A static GitHub-style grid of the last weeks of reading: one column per
/// week, one row per weekday, stronger colour for more pages. It measures
/// its space and shows as many weeks as fit, ending with this week.
struct ReadingActivityRecentGrid: View {
    let today: Date
    let goal: Int
    let calendar: Calendar
    let palette: ReadingHeatPalette
    var maximumStep: CGFloat = 18
    var maximumWeeks = 53
    /// Fill the offered height too (widgets); otherwise size from the width.
    var fillsHeight = false
    var showsWeekdays = true
    let pages: (Date) -> Int

    var body: some View {
        GeometryReader { proxy in
            let labelWidth: CGFloat = showsWeekdays ? 24 : 0
            let fit = ReadingActivityGridFit.make(
                width: proxy.size.width,
                height: fillsHeight ? proxy.size.height : nil,
                labelWidth: labelWidth,
                maximumStep: maximumStep,
                maximumWeeks: maximumWeeks
            )
            let layout = ReadingActivityLayout.recentWeeks(
                fit.weeks, today: today, goal: goal, calendar: calendar, pages: pages
            )
            ReadingActivityGridCanvas(
                layout: layout,
                step: fit.step,
                labelWidth: labelWidth,
                palette: palette
            )
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: fillsHeight ? .center : .top)
        }
        .frame(height: fillsHeight ? nil : estimatedHeight)
        .accessibilityElement()
        .accessibilityLabel("Reading activity, recent weeks")
    }

    /// Home sizes the grid from its width; this keeps the row from
    /// collapsing before the width is known.
    private var estimatedHeight: CGFloat {
        maximumStep * 7 + ReadingActivityGridFit.monthRowHeight(step: maximumStep)
    }
}

/// Draws a `ReadingActivityLayout` in one Canvas (hundreds of small views are
/// slow, and widgets render a Canvas as one image).
struct ReadingActivityGridCanvas: View {
    let layout: ReadingActivityLayout
    let step: CGFloat
    let labelWidth: CGFloat
    let palette: ReadingHeatPalette

    var body: some View {
        let monthRow = ReadingActivityGridFit.monthRowHeight(step: step)
        let gap = max(1.5, step * 0.18)
        let size = step - gap
        let ink = palette.design.ink
        let secondary = palette.design.secondaryInk
        let divider = palette.design.secondaryInk.opacity(0.5)
        let accent = palette.accent
        let width = labelWidth + step * CGFloat(layout.columns)
        let height = monthRow + step * CGFloat(layout.rows)
        Canvas { context, _ in
            let fontSize = max(8, min(11, step * 0.62))
            // GitHub labels every other weekday.
            if labelWidth > 0 {
                for (row, name) in layout.rowLabels.enumerated() where row % 2 == 1 {
                    context.draw(
                        Text(name).font(.system(size: fontSize, weight: .medium)).foregroundStyle(secondary),
                        at: CGPoint(x: 0, y: monthRow + step * (CGFloat(row) + 0.5) - gap / 2),
                        anchor: .leading
                    )
                }
            }
            for label in layout.columnLabels {
                let x = labelWidth + step * CGFloat(label.column)
                // A name that would run past the last week is left off.
                guard x + step * 2 <= width else { continue }
                context.draw(
                    Text(label.text).font(.system(size: fontSize + 1, weight: .semibold)).foregroundStyle(ink),
                    at: CGPoint(x: x, y: monthRow / 2),
                    anchor: .leading
                )
            }
            for cell in layout.cells {
                let rect = CGRect(
                    x: labelWidth + step * CGFloat(cell.column),
                    y: monthRow + step * CGFloat(cell.row),
                    width: size,
                    height: size
                )
                let shape = Path(roundedRect: rect, cornerRadius: max(1.5, size * 0.22), style: .continuous)
                context.fill(
                    shape,
                    with: .color(cell.isFuture ? palette.design.progressTrack.opacity(0.35) : palette.fill(level: cell.level))
                )
                if cell.isToday {
                    context.stroke(shape, with: .color(accent), lineWidth: 1.25)
                }
            }
            var dividers = Path()
            for start in layout.monthStarts {
                let left = labelWidth + CGFloat(start.column) * step - gap / 2
                let right = left + step
                let split = monthRow + CGFloat(start.row) * step - gap / 2
                let top = monthRow - gap / 2
                let bottom = monthRow + step * CGFloat(layout.rows) - gap
                if start.row == 0 {
                    dividers.move(to: CGPoint(x: left, y: top))
                    dividers.addLine(to: CGPoint(x: left, y: bottom))
                } else {
                    dividers.move(to: CGPoint(x: left, y: bottom))
                    dividers.addLine(to: CGPoint(x: left, y: split))
                    dividers.addLine(to: CGPoint(x: right, y: split))
                    dividers.addLine(to: CGPoint(x: right, y: top))
                }
            }
            context.stroke(dividers, with: .color(divider), lineWidth: 1)
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
