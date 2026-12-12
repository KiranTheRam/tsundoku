import SwiftUI

/// Home's edit mode: every section as a row to drag into place (by its grip,
/// or anywhere after a short press) and switch on or off. Changes apply as
/// they are made.
struct HomeLayoutEditor: View {
    @Binding var layout: HomeLayoutConfiguration
    /// True while a row is being dragged, so Home can stop scrolling.
    @Binding var isDragging: Bool
    /// What each section holds now, such as "6 series", or nil.
    let detail: (HomeSection) -> String?

    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 64
    @State private var dragging: HomeSection?
    @State private var dragStartIndex = 0
    @State private var dragTranslation: CGFloat = 0
    @State private var appeared = false

    private let rowSpacing: CGFloat = 10
    private var slotHeight: CGFloat { rowHeight + rowSpacing }
    static let moveAnimation = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let dropAnimation = Animation.spring(response: 0.38, dampingFraction: 0.78)

    var body: some View {
        let order = layout.order
        let theme = appState.appAppearanceSettings.theme
        let accent = theme.accent(for: .home, colorScheme: colorScheme)
        let design = theme.design(for: colorScheme)
        VStack(alignment: .leading, spacing: 16) {
            Text("Drag sections to reorder them, and switch off the ones you don't want.")
                .font(.subheadline)
                .foregroundStyle(design.secondaryInk)
                .padding(.horizontal)
            ZStack(alignment: .top) {
                // The views keep one fixed order and only their offsets
                // follow `order`: moving a view in the hierarchy mid-drag
                // would cancel its gesture.
                ForEach(HomeSection.allCases) { section in
                    let index = order.firstIndex(of: section) ?? 0
                    row(section, index: index, count: order.count, accent: accent, design: design)
                        .accessibilitySortPriority(Double(order.count - index))
                }
            }
            .frame(height: max(0, CGFloat(order.count) * slotHeight - rowSpacing), alignment: .top)
            .padding(.horizontal)
            Button {
                withAnimation(Self.moveAnimation) { layout = .default }
            } label: {
                Label("Reset to Default", systemImage: "arrow.counterclockwise")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(layout.isDefault)
            .padding(.horizontal)
            .accessibilityIdentifier("home.layout.reset")
        }
        .sensoryFeedback(.selection, trigger: order) { _, _ in dragging != nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: dragging) { _, new in new != nil }
        .onAppear { appeared = true }
        .onDisappear { finishDrag(animated: false) }
    }

    private func row(
        _ section: HomeSection, index: Int, count: Int, accent: Color, design: AppThemeDesign
    ) -> some View {
        let isVisible = layout.isVisible(section)
        let isDragged = dragging == section
        let restingY = CGFloat(index) * slotHeight
        let draggedY = min(
            max(CGFloat(dragStartIndex) * slotHeight + dragTranslation, -slotHeight * 0.4),
            CGFloat(count - 1) * slotHeight + slotHeight * 0.4
        )
        return HStack(spacing: 12) {
            Image(systemName: section.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isVisible ? .white : design.secondaryInk)
                .frame(width: 36, height: 36)
                .background(isVisible ? accent : design.progressTrack, in: .rect(cornerRadius: 10))
                .symbolEffect(.bounce, value: isVisible)
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isVisible ? design.ink : design.secondaryInk)
                Text(isVisible ? (detail(section) ?? section.summary) : "Hidden")
                    .font(.caption)
                    .foregroundStyle(design.secondaryInk)
                    .contentTransition(.opacity)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Move Up") { move(section, by: -1) }
            .accessibilityAction(named: "Move Down") { move(section, by: 1) }
            Spacer(minLength: 0)
            Toggle(section.title, isOn: Binding(
                get: { layout.isVisible(section) },
                set: { visible in withAnimation(.smooth(duration: 0.3)) { layout.setVisible(visible, section) } }
            ))
            .labelsHidden()
            .tint(accent)
            .accessibilityIdentifier("home.layout.toggle.\(section.rawValue)")
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.semibold))
                .foregroundStyle(design.secondaryInk)
                .frame(width: 36, height: rowHeight)
                .contentShape(.rect)
                .highPriorityGesture(handleDrag(section, index: index))
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: rowHeight)
        .cardSurface()
        .opacity(isVisible ? 1 : 0.7)
        .scaleEffect(isDragged ? 1.03 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.22 : 0), radius: isDragged ? 16 : 0, y: isDragged ? 8 : 0)
        .contentShape(.rect)
        .gesture(pressThenDrag(section, index: index))
        .offset(y: isDragged ? draggedY : restingY)
        .zIndex(isDragged ? 1 : 0)
        // Rows enter one after another when editing begins.
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 14)
        .animation(.spring(response: 0.45, dampingFraction: 0.8).delay(Double(index) * 0.03), value: appeared)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isDragged)
    }

    // MARK: Dragging

    private func handleDrag(_ section: HomeSection, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in dragChanged(section, index: index, translation: value.translation.height) }
            .onEnded { _ in finishDrag(animated: true) }
    }

    private func pressThenDrag(_ section: HomeSection, index: Int) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                switch value {
                case .first:
                    break
                case .second(true, let drag):
                    dragChanged(section, index: index, translation: drag?.translation.height ?? 0)
                default:
                    break
                }
            }
            .onEnded { _ in finishDrag(animated: true) }
    }

    private func dragChanged(_ section: HomeSection, index: Int, translation: CGFloat) {
        if dragging != section {
            dragStartIndex = layout.order.firstIndex(of: section) ?? index
            dragging = section
            isDragging = true
        }
        dragTranslation = translation
        let target = HomeLayoutDragPolicy.targetIndex(
            offset: CGFloat(dragStartIndex) * slotHeight + translation,
            slotHeight: slotHeight,
            count: layout.order.count
        )
        if layout.order.firstIndex(of: section) != target {
            withAnimation(Self.moveAnimation) { layout.move(section, to: target) }
        }
    }

    private func finishDrag(animated: Bool) {
        guard dragging != nil else { return }
        let update = {
            dragging = nil
            dragTranslation = 0
        }
        if animated { withAnimation(Self.dropAnimation, update) } else { update() }
        isDragging = false
    }

    private func move(_ section: HomeSection, by delta: Int) {
        guard let index = layout.order.firstIndex(of: section) else { return }
        withAnimation(Self.moveAnimation) { layout.move(section, to: index + delta) }
    }
}
