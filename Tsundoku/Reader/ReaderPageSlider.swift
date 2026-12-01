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
    let onPreview: (Double?) -> Void
    let onCommit: (Double) -> Void

    @State private var drag: ReaderPageSliderDrag?
    @State private var ignoresTouch = false
    @GestureState private var isTouching = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let midY = proxy.size.height / 2
            let center = ReaderPageSliderGeometry.thumbCenter(value: value, range: range, width: width)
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
                ReaderPageSliderThumb(isGrabbed: drag != nil)
                    .position(x: center, y: midY)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, touching, _ in touching = true }
                    .onChanged { gesture in
                        guard !ignoresTouch else { return }
                        if drag == nil {
                            drag = ReaderPageSliderDrag(startX: gesture.startLocation.x, value: value, range: range, width: width)
                            ignoresTouch = drag == nil
                        }
                        guard let drag else { return }
                        onPreview(drag.target(at: gesture.location.x, range: range, width: width))
                    }
                    .onEnded { gesture in
                        let target = drag?.target(at: gesture.location.x, range: range, width: width)
                        resetDrag()
                        if let target { onCommit(target) }
                    }
            )
        }
        .frame(height: ReaderPageSliderGeometry.height)
        .flipsForRightToLeftLayoutDirection(true)
        // A cancelled gesture resets @GestureState without calling onEnded.
        .onChange(of: isTouching) { _, touching in
            if !touching { resetDrag() }
        }
        .onDisappear(perform: resetDrag)
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { value }, set: { onCommit($0.rounded()) }),
                in: range,
                step: 1
            ) {
                Text(label)
            }
        }
    }

    private func resetDrag() {
        if drag != nil {
            drag = nil
            onPreview(nil)
        }
        ignoresTouch = false
    }
}

/// The handle: white at rest; while grabbed it grows into a Liquid Glass lens
/// over the track, like the system slider's handle. The glass uses the light
/// appearance, which reads as a lens on the dark bar.
private struct ReaderPageSliderThumb: View {
    let isGrabbed: Bool

    var body: some View {
        let size = isGrabbed ? ReaderPageSliderGeometry.grabbedThumbSize : ReaderPageSliderGeometry.thumbSize
        ZStack {
            if isGrabbed {
                Capsule()
                    .fill(.clear)
                    .glassEffect(.clear, in: Capsule())
                    .environment(\.colorScheme, .light)
                    .transition(.opacity)
            } else {
                Capsule()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.snappy(duration: 0.18), value: isGrabbed)
        .allowsHitTesting(false)
    }
}

struct ReaderPageSliderDrag {
    private let offset: CGFloat
    private let startValue: Double

    init?(startX: CGFloat, value: Double, range: ClosedRange<Double>, width: CGFloat) {
        let center = ReaderPageSliderGeometry.thumbCenter(value: value, range: range, width: width)
        let offset = startX - center
        guard ReaderPageSliderGeometry.grabs(offset: offset) else { return nil }
        self.offset = offset
        startValue = value
    }

    func target(at x: CGFloat, range: ClosedRange<Double>, width: CGFloat) -> Double? {
        let target = ReaderPageSliderGeometry.value(thumbCenter: x - offset, range: range, width: width)
        return target == startValue ? nil : target
    }
}

enum ReaderPageSliderGeometry {
    /// About three quarters of iOS 26's 37 × 24-point slider handle.
    static let thumbSize = CGSize(width: 28, height: 18)
    /// The glass lens the handle grows into while it is dragged.
    static let grabbedThumbSize = CGSize(width: 44, height: 28)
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
