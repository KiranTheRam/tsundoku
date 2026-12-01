import SwiftUI

/// The page (manga) and section (EPUB) slider in the readers' bottom panel.
/// iOS 26's system slider handle cannot be resized, so this draws a smaller
/// handle on a thin track. It keeps the system slider's behaviour: a drag
/// must start on the handle (inside a 44-point target), so a tap on the
/// track never jumps, and VoiceOver and UI tests see a standard slider.
struct ReaderPageSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let label: String
    /// A new whole-number value while dragging.
    let onChange: (Double) -> Void
    /// `true` when a drag on the handle starts, `false` when it ends or is
    /// cancelled.
    let onEditingChanged: (Bool) -> Void

    @State private var grabOffset: CGFloat?
    @State private var ignoresTouch = false
    @GestureState private var isTouching = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let midY = proxy.size.height / 2
            let center = ReaderPageSliderGeometry.thumbCenter(value: value, range: range, width: width)
            let thumb = ReaderPageSliderGeometry.thumbSize
            let track = ReaderPageSliderGeometry.trackHeight
            ZStack {
                Capsule()
                    .fill(.white.opacity(0.28))
                    .frame(width: width, height: track)
                    .position(x: width / 2, y: midY)
                Capsule()
                    .fill(.tint)
                    .frame(width: center, height: track)
                    .position(x: center / 2, y: midY)
                Capsule()
                    .fill(.white)
                    .frame(width: thumb.width, height: thumb.height)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .scaleEffect(grabOffset == nil ? 1 : 1.15)
                    .animation(.snappy(duration: 0.15), value: grabOffset == nil)
                    .position(x: center, y: midY)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, touching, _ in touching = true }
                    .onChanged { drag in
                        if grabOffset == nil, !ignoresTouch {
                            let offset = drag.startLocation.x - center
                            if ReaderPageSliderGeometry.grabs(offset: offset) {
                                grabOffset = offset
                                onEditingChanged(true)
                            } else {
                                ignoresTouch = true
                            }
                        }
                        guard let grabOffset else { return }
                        let newValue = ReaderPageSliderGeometry.value(
                            thumbCenter: drag.location.x - grabOffset,
                            range: range,
                            width: width
                        )
                        if newValue != value { onChange(newValue) }
                    }
            )
        }
        .frame(height: ReaderPageSliderGeometry.height)
        .flipsForRightToLeftLayoutDirection(true)
        // @GestureState resets on both end and cancellation, so a system
        // interruption still ends the scrub.
        .onChange(of: isTouching) { _, touching in
            guard !touching else { return }
            if grabOffset != nil {
                grabOffset = nil
                onEditingChanged(false)
            }
            ignoresTouch = false
        }
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { value }, set: { newValue in
                    onEditingChanged(true)
                    onChange(newValue.rounded())
                    onEditingChanged(false)
                }),
                in: range,
                step: 1
            ) {
                Text(label)
            }
        }
    }
}

enum ReaderPageSliderGeometry {
    /// About three quarters of iOS 26's 37 × 24-point slider handle.
    static let thumbSize = CGSize(width: 28, height: 18)
    static let trackHeight: CGFloat = 4
    /// The system slider's height, so the panel keeps its size.
    static let height: CGFloat = 31
    /// A drag starting within this distance of the handle's centre grabs it
    /// (a 44-point target around the smaller handle).
    static let grabRadius: CGFloat = 22

    static func thumbCenter(value: Double, range: ClosedRange<Double>, width: CGFloat) -> CGFloat {
        let travel = max(0, width - thumbSize.width)
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span : 0
        return thumbSize.width / 2 + travel * CGFloat(fraction)
    }

    /// The whole-number value whose handle centre is nearest `thumbCenter`.
    static func value(thumbCenter: CGFloat, range: ClosedRange<Double>, width: CGFloat) -> Double {
        let travel = width - thumbSize.width
        guard travel > 0 else { return range.lowerBound }
        let fraction = min(max((thumbCenter - thumbSize.width / 2) / travel, 0), 1)
        let span = range.upperBound - range.lowerBound
        return (range.lowerBound + span * Double(fraction)).rounded()
    }

    static func grabs(offset: CGFloat) -> Bool {
        abs(offset) <= grabRadius
    }
}
