import Observation
import SwiftUI
import UIKit

/// How far a vertical reader has been pulled past the start or end of the
/// current section or chapter.
struct ReaderBoundaryPull: Equatable {
    /// True when pulling past the end, toward the next section or chapter.
    let next: Bool
    /// Points of rubber-band overscroll.
    let distance: CGFloat
    /// The overscroll at which releasing (EPUB) or continuing (manga) moves on.
    let threshold: CGFloat

    /// 0 is a flat line; 1 is a fully formed arrow.
    var progress: CGFloat {
        guard threshold > 0 else { return 1 }
        return min(1, max(0, distance / threshold))
    }

    var isArmed: Bool { progress >= 1 }

    /// Overscroll past either edge of a vertical scroll view, or nil when the
    /// content is within its normal range.
    static func measure(
        offset: CGFloat,
        minimumOffset: CGFloat,
        maximumOffset: CGFloat,
        threshold: CGFloat
    ) -> ReaderBoundaryPull? {
        if offset < minimumOffset - 0.5 {
            return ReaderBoundaryPull(next: false, distance: minimumOffset - offset, threshold: threshold)
        }
        if offset > maximumOffset + 0.5 {
            return ReaderBoundaryPull(next: true, distance: offset - maximumOffset, threshold: threshold)
        }
        return nil
    }
}

/// Holds the live pull outside the reader's own view state, so per-frame
/// updates redraw only the indicator rather than the whole reader.
@MainActor @Observable
final class ReaderBoundaryPullModel {
    private(set) var pull: ReaderBoundaryPull?

    func update(_ value: ReaderBoundaryPull?) {
        guard pull != value else { return }
        pull = value
    }
}

/// A line that bends into a shallow chevron. `bend` 0 is flat and spans the
/// full width; as it bends, each half keeps its length and tilts, so the ends
/// draw inward like a bending bar.
struct ReaderBoundaryArrowShape: Shape {
    /// Each half's tilt from flat when fully bent.
    static let maximumAngle: CGFloat = .pi * 22 / 180

    var bend: CGFloat
    var pointsUp: Bool

    var animatableData: CGFloat {
        get { bend }
        set { bend = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let angle = Self.maximumAngle * min(1, max(0, bend))
        let half = rect.width / 2
        let reach = half * cos(angle)
        let rise = half * sin(angle) * (pointsUp ? 1 : -1)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - reach, y: rect.midY + rise / 2))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY - rise / 2))
        path.addLine(to: CGPoint(x: rect.midX + reach, y: rect.midY + rise / 2))
        return path
    }
}

enum ReaderBoundaryPullLayout {
    /// Clearly visible early in the pull, so the bend reads as feedback
    /// rather than the bar fading in only once it is fully formed.
    static func opacity(progress: CGFloat) -> Double {
        0.55 + 0.4 * Double(min(1, max(0, progress) * 3))
    }

    /// Distance from the screen edge to the arrow's centre. The arrow rides in
    /// the middle of the revealed gap, but never closer to the edge than the
    /// safe area allows, so the Dynamic Island or home indicator cannot hide it.
    static func edgeOffset(distance: CGFloat, safeInset: CGFloat) -> CGFloat {
        let minimum = safeInset > 0 ? safeInset + 10 : 20
        return min(max(distance / 2, minimum), max(minimum, 96))
    }
}

/// Sits in the rubber-band gap revealed past a section or chapter edge. The
/// arrow points the way the reader is pulling and forms completely once the
/// pull is far enough to move on.
struct ReaderBoundaryPullIndicator: View {
    let model: ReaderBoundaryPullModel
    var ink: Color = .white
    /// The screen's top safe-area inset. The bottom only needs to clear the
    /// home indicator, which the 20-point minimum already does.
    var topInset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            if let pull = model.pull {
                let progress = pull.progress
                let offset = ReaderBoundaryPullLayout.edgeOffset(
                    distance: pull.distance,
                    safeInset: pull.next ? 0 : topInset
                )
                ReaderBoundaryArrowShape(bend: progress, pointsUp: pull.next)
                    .stroke(
                        ink.opacity(ReaderBoundaryPullLayout.opacity(progress: progress)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 46, height: 20)
                    // A soft contrasting edge keeps it legible if it overlaps text.
                    .shadow(color: shadow, radius: 2.5)
                    .scaleEffect(pull.isArmed ? 1.12 : 1)
                    .animation(.snappy(duration: 0.18), value: pull.isArmed)
                    .position(
                        x: proxy.size.width / 2,
                        y: pull.next ? proxy.size.height - offset : offset
                    )
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.1), value: model.pull == nil)
        .sensoryFeedback(.impact(weight: .light), trigger: model.pull?.isArmed ?? false) { old, new in
            !old && new
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var shadow: Color {
        UIColor(ink).isLight ? .black.opacity(0.55) : .white.opacity(0.6)
    }
}

private extension UIColor {
    var isLight: Bool {
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        guard getWhite(&white, alpha: &alpha) else { return true }
        return white > 0.5
    }
}
