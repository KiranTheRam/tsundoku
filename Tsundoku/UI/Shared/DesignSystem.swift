import SwiftUI

/// Reader chrome uses these fixed values regardless of the selected app theme.
/// Page artwork can have any luminance, so these controls remain near-black,
/// only slightly translucent.
enum DesignTokens {
    static let readerPanelCornerRadius: CGFloat = 18
    static let readerPanelFillOpacity: Double = 0.9
    static let readerHairlineOpacity: Double = 0.16
    static let readerShadowOpacity: Double = 0.24
    static let floatingShadowRadius: CGFloat = 12
    static let floatingShadowYOffset: CGFloat = 5
}

extension AppThemeID {
    // A reader sheet can force dark appearance inside a light app. Resolve
    // inherited colours against the presenting view's local traits.
    var adaptiveInk: Color {
        guard self != .defaultTheme else { return .primary }
        return Color(uiColor: UIColor { traits in
            UIColor(self.design(for: traits.userInterfaceStyle == .dark ? .dark : .light).ink)
        })
    }

    var adaptiveAccent: Color {
        guard self != .defaultTheme else { return .tsundokuAccent }
        return Color(uiColor: UIColor { traits in
            UIColor(self.design(for: traits.userInterfaceStyle == .dark ? .dark : .light).accent)
        })
    }

    func accent(for destination: AppDestination, colorScheme: ColorScheme) -> Color {
        guard self == .spectrum else { return design(for: colorScheme).accent }
        let dark = colorScheme == .dark
        switch destination {
        case .home: return Color(hex: dark ? 0xFF6B7C : 0xF2385A)
        case .library: return Color(hex: dark ? 0xA78BFA : 0x7C3AED)
        case .search: return Color(hex: dark ? 0xFBBF24 : 0xE07B00)
        case .downloads: return Color(hex: dark ? 0x2DD4BF : 0x009C8C)
        case .settings: return Color(hex: dark ? 0x60A5FA : 0x2563EB)
        }
    }

    func accent(for contentType: LibraryContentType?, colorScheme: ColorScheme) -> Color {
        guard self == .spectrum else { return design(for: colorScheme).accent }
        let dark = colorScheme == .dark
        return contentType == .manga
            ? Color(hex: dark ? 0xFF4FA3 : 0xE01876)
            : Color(hex: dark ? 0xA78BFA : 0x6D3BEF)
    }

    func accentInk(for destination: AppDestination, colorScheme: ColorScheme) -> Color {
        guard self == .spectrum, colorScheme == .light else {
            return design(for: colorScheme).accentInk
        }
        switch destination {
        case .home, .search, .downloads:
            return Color(hex: 0x1A1030)
        case .library, .settings:
            return .white
        }
    }
}

struct AppThemeRoot<Content: View>: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        let settings = appState.appAppearanceSettings
        let design = settings.theme.design(for: colorScheme)
        content()
            .tint(settings.theme.adaptiveAccent)
            .foregroundStyle(settings.theme.adaptiveInk)
            .background(design.background.ignoresSafeArea())
            .preferredColorScheme(settings.appearance.preferredColorScheme)
            .onChange(of: NavigationTitleTypography(theme: settings.theme, colorScheme: colorScheme), initial: true) { _, typography in
                typography.apply()
            }
    }
}

/// Applies each theme's display typography to UIKit navigation-bar titles.
/// SwiftUI has no API for title fonts, so the legacy title attributes are
/// set on the appearance proxy (new bars) and on every live bar (existing
/// screens). Backgrounds and the native scroll-edge effect are untouched.
/// Default keeps the unmodified system titles.
struct NavigationTitleTypography: Equatable {
    let theme: AppThemeID
    let colorScheme: ColorScheme

    var largeTitleAttributes: [NSAttributedString.Key: Any]? {
        attributes(textStyle: .largeTitle)
    }

    var inlineTitleAttributes: [NSAttributedString.Key: Any]? {
        attributes(textStyle: .headline)
    }

    private func attributes(textStyle: UIFont.TextStyle) -> [NSAttributedString.Key: Any]? {
        guard theme != .defaultTheme else { return nil }
        let design = theme.design(for: colorScheme)
        let large = textStyle == .largeTitle
        let weight: UIFont.Weight = large ? design.displayWeight.uiFontWeight : .semibold
        let base = UIFont.preferredFont(forTextStyle: textStyle)
        var font = UIFont.systemFont(ofSize: base.pointSize, weight: weight)
        if let systemDesign = design.displayDesign.uiFontDesign,
           let descriptor = font.fontDescriptor.withDesign(systemDesign) {
            font = UIFont(descriptor: descriptor, size: base.pointSize)
        }
        var result: [NSAttributedString.Key: Any] = [
            .font: font,
            // Resolve per trait so sheets that force a colour scheme
            // (for example reader option panels) still get legible titles.
            .foregroundColor: UIColor { traits in
                UIColor(theme.design(for: traits.userInterfaceStyle == .dark ? .dark : .light).ink)
            },
        ]
        if large, design.displayTracking != 0 {
            result[.kern] = design.displayTracking * 1.4
        }
        return result
    }

    @MainActor
    func apply() {
        let large = largeTitleAttributes
        let inline = inlineTitleAttributes
        let proxy = UINavigationBar.appearance()
        proxy.largeTitleTextAttributes = large
        proxy.titleTextAttributes = inline
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                Self.update(window, large: large, inline: inline)
            }
        }
    }

    @MainActor
    private static func update(
        _ view: UIView,
        large: [NSAttributedString.Key: Any]?,
        inline: [NSAttributedString.Key: Any]?
    ) {
        if let bar = view as? UINavigationBar {
            bar.largeTitleTextAttributes = large
            bar.titleTextAttributes = inline
            bar.setNeedsLayout()
            return
        }
        for subview in view.subviews {
            update(subview, large: large, inline: inline)
        }
    }
}

private extension Font.Weight {
    var uiFontWeight: UIFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .heavy: .heavy
        case .black: .black
        default: .bold
        }
    }
}

private extension Font.Design {
    var uiFontDesign: UIFontDescriptor.SystemDesign? {
        switch self {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: nil
        }
    }
}

private struct DisplayHeaderModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        content
            .font(.title2.weight(design.displayWeight))
            .fontDesign(design.displayDesign)
            .tracking(design.displayTracking)
            .foregroundStyle(design.ink)
            .labelStyle(DisplayHeaderLabelStyle(iconColor: design.accent))
    }
}

/// Section-header symbols carry the theme accent while titles stay in ink,
/// so each theme's colour is visible without tinting whole rows of text.
private struct DisplayHeaderLabelStyle: LabelStyle {
    let iconColor: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(iconColor)
            configuration.title
        }
    }
}

private struct ThemeBackgroundModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let grouped: Bool

    func body(content: Content) -> some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        content.background {
            ZStack {
                (grouped ? design.groupedBackground : design.background).ignoresSafeArea()
                ThemeTextureLayer(design: design).ignoresSafeArea()
            }
        }
    }
}

private struct ThemedScrollContentModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let grouped: Bool

    func body(content: Content) -> some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        content
            .scrollContentBackground(.hidden)
            .background {
                ZStack {
                    (grouped ? design.groupedBackground : design.background).ignoresSafeArea()
                    ThemeTextureLayer(design: design).ignoresSafeArea()
                }
            }
    }
}

private struct ThemedListRowModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        content.listRowBackground(design.surface)
    }
}

private struct ThemedMenuPickerModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.id(ThemedMenuPickerIdentity(theme: appState.appAppearanceSettings.theme, colorScheme: colorScheme))
    }
}

struct ThemedMenuPickerIdentity: Hashable {
    let theme: AppThemeID
    let colorScheme: ColorScheme
}

private struct CardSurfaceModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let requestedCornerRadius: CGFloat?
    let floating: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        let radius = requestedCornerRadius ?? design.panelCornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch design.surfaceStyle {
        case .material:
            decorated(content.background(.regularMaterial, in: shape), shape: shape, design: design)
        case .solid:
            decorated(content.background(design.surface, in: shape), shape: shape, design: design)
        }
    }

    private func decorated<V: View>(_ view: V, shape: RoundedRectangle, design: AppThemeDesign) -> some View {
        let shadow = design.floatingShadow
        return view
            .overlay { shape.stroke(design.hairline, lineWidth: 1) }
            .shadow(
                color: shadow.color.opacity(floating ? shadow.opacity : 0),
                radius: shadow.radius,
                x: shadow.x,
                y: shadow.y
            )
    }
}

private struct CardShadowModifier: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shadow = appState.appAppearanceSettings.theme.design(for: colorScheme).cardShadow
        content.shadow(
            color: shadow.color.opacity(shadow.opacity),
            radius: shadow.radius,
            x: shadow.x,
            y: shadow.y
        )
    }
}

struct ThemedLinearProgress: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let value: Double

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        GeometryReader { proxy in
            let fraction = min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(design.progressTrack)
                Group {
                    if theme.progressFillStyle == .striped {
                        StripedFill(color: design.ink)
                    } else {
                        design.accent
                    }
                }
                .frame(width: proxy.size.width * fraction)
                .clipShape(Capsule())
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct ThemedPlaceholder: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        Group {
            if theme == .screentone {
                HalftoneFill(color: design.ink.opacity(0.34))
                    .background(design.surface)
            } else {
                Rectangle().fill(design.tertiaryInk.opacity(0.22))
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}

extension View {
    func displayHeader() -> some View {
        modifier(DisplayHeaderModifier())
    }

    func appThemeBackground(grouped: Bool = false) -> some View {
        modifier(ThemeBackgroundModifier(grouped: grouped))
    }

    func themedScrollContent(grouped: Bool = true) -> some View {
        modifier(ThemedScrollContentModifier(grouped: grouped))
    }

    func themedListRow() -> some View {
        modifier(ThemedListRowModifier())
    }

    /// Rebuilds a menu-style `Picker` when the theme or light/dark
    /// appearance changes. SwiftUI hosts it in a UIKit button that keeps the
    /// tint it was created with, so without this its value stays in the
    /// previous theme's accent after a theme switch.
    func themedMenuPicker() -> some View {
        modifier(ThemedMenuPickerModifier())
    }

    func cardSurface(cornerRadius: CGFloat? = nil) -> some View {
        modifier(CardSurfaceModifier(requestedCornerRadius: cornerRadius, floating: false))
    }

    func skeletonPulse() -> some View {
        phaseAnimator([1.0, 0.55]) { view, phase in
            view.opacity(phase)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
    }

    func floatingSurface(cornerRadius: CGFloat? = nil, showsShadow: Bool = true) -> some View {
        modifier(CardSurfaceModifier(requestedCornerRadius: cornerRadius, floating: showsShadow))
    }

    func cardShadow() -> some View {
        modifier(CardShadowModifier())
    }
}

/// Press-down feedback for tappable cards; pair with plain content labels.
struct PressableCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// The large title row at the top of each tab's root screen, drawn in the
/// content instead of the navigation bar so no empty bar row sits above it.
/// Optional controls sit on the trailing side, level with the title. Pair
/// with `tabRootNavigation(_:)`, which hides the system bar.
struct TabRootHeader<Trailing: View>: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    /// A little larger than the system's 34-point large title, scaling with
    /// Dynamic Type.
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = TabRootHeaderMetrics.titleSize

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            titleText
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tabRoot.title")
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal)
        .padding(.top, TabRootHeaderMetrics.topPadding)
        .padding(.bottom, TabRootHeaderMetrics.bottomPadding)
    }

    @ViewBuilder private var titleText: some View {
        let theme = appState.appAppearanceSettings.theme
        if theme == .defaultTheme {
            Text(title).font(.system(size: titleSize, weight: .bold))
        } else {
            // Matches `NavigationTitleTypography`'s large titles.
            let design = theme.design(for: colorScheme)
            Text(title)
                .font(.system(size: titleSize, weight: design.displayWeight, design: design.displayDesign))
                .tracking(design.displayTracking * 1.4)
                .foregroundStyle(design.ink)
        }
    }
}

enum TabRootHeaderMetrics {
    static let titleSize: CGFloat = 40
    static let topPadding: CGFloat = 12
    /// How far the content scrolls before the large title has gone and the
    /// small centred title replaces it.
    static let compactTitleThreshold: CGFloat = 56
    static let compactBarHeight: CGFloat = 38
    static let bottomPadding: CGFloat = 10
}

extension View {
    /// A tab's root screen: keeps the title for back buttons and the
    /// accessibility rotor, and hides the navigation bar so the screen's own
    /// `TabRootHeader` is the first thing below the status bar.
    func tabRootNavigation(_ title: String) -> some View {
        modifier(TabRootNavigationModifier(title: title))
    }
}

private struct TabRootNavigationModifier: ViewModifier {
    let title: String
    @State private var statusBarHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                StatusBarScrim(statusBarHeight: statusBarHeight)
                    .ignoresSafeArea(edges: .top)
            }
            // The overlay cannot read the inset itself (it already sits under
            // the status bar), so it comes from the window, re-read whenever
            // the screen's size changes (rotation, split view).
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                statusBarHeight = Self.windowTopInset
            }
    }

    private static var windowTopInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.top ?? 0
    }
}

/// Fades content out under the status bar on screens without a navigation
/// bar, which would otherwise draw the system's soft scroll edge there.
/// Invisible until content scrolls beneath it, because it uses the
/// screen's own background colour.
private struct StatusBarScrim: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let statusBarHeight: CGFloat

    var body: some View {
        let background = appState.appAppearanceSettings.theme.design(for: colorScheme).background
        let height = statusBarHeight + StatusBarScrimMetrics.fadeHeight
        LinearGradient(
            stops: [
                .init(color: background, location: 0),
                .init(color: background, location: statusBarHeight / height),
                .init(color: background.opacity(0), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Shared pull distance for tab roots and pushed screens. SwiftUI's `refreshable` puts its
/// spinner in the navigation bar on these screens, so it stops working once
/// `tabRootNavigation(_:)` hides the bar. Pulling past the threshold and
/// letting go refreshes; easing back first cancels. The spinner holds space
/// above the content until the refresh finishes. Apply to the scroll view.
struct PullToRefreshModifier: ViewModifier {
    let action: () async -> Void
    @State private var pullDistance: CGFloat = 0
    @State private var isArmed = false
    @State private var isRefreshing = false

    func body(content: Content) -> some View {
        content
            .contentMargins(.top, isRefreshing ? PullToRefreshPolicy.refreshingInset : 0, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                PullToRefreshPolicy.pullDistance(
                    contentOffsetY: geometry.contentOffset.y,
                    topInset: geometry.contentInsets.top
                )
            } action: { _, distance in
                // Fires only while the content is pulled past its top, so
                // ordinary scrolling does no work here. Armed only while the
                // finger holds the pull past the threshold; release is judged
                // in the phase change.
                pullDistance = distance
                isArmed = !isRefreshing && PullToRefreshPolicy.isPastThreshold(distance)
            }
            .onScrollPhaseChange { oldPhase, newPhase in
                if newPhase == .interacting {
                    isArmed = false
                } else if oldPhase == .interacting, isArmed {
                    startRefresh()
                }
            }
            .overlay(alignment: .top) {
                if isRefreshing || pullDistance > 0 {
                    ProgressView()
                        .controlSize(.regular)
                        .opacity(isRefreshing ? 1 : PullToRefreshPolicy.progress(pullDistance))
                        .offset(y: isRefreshing
                            ? (PullToRefreshPolicy.refreshingInset - 20) / 2
                            : max(0, pullDistance / 2 - 10))
                        .allowsHitTesting(false)
                        .accessibilityLabel("Refreshing")
                }
            }
    }

    private func startRefresh() {
        isArmed = false
        guard !isRefreshing else { return }
        withAnimation(.snappy) { isRefreshing = true }
        Task {
            await action()
            withAnimation(.snappy) { isRefreshing = false }
        }
    }
}

enum PullToRefreshPolicy {
    static let threshold: CGFloat = 120
    static let refreshingInset: CGFloat = 44

    /// How far the content is pulled down past its resting position.
    static func pullDistance(contentOffsetY: CGFloat, topInset: CGFloat) -> CGFloat {
        max(0, -(contentOffsetY + topInset))
    }

    static func isPastThreshold(_ distance: CGFloat) -> Bool {
        distance >= threshold
    }

    static func progress(_ distance: CGFloat) -> Double {
        min(1, max(0, Double(distance / threshold)))
    }
}

extension View {
    func pullToRefresh(_ action: @escaping () async -> Void) -> some View {
        modifier(PullToRefreshModifier(action: action))
    }
}

/// Shows a small centred title at the top once the screen's large
/// `TabRootHeader` title scrolls away, as the system navigation bar did.
/// Apply to the screen's scroll view (a ScrollView, List or Form).
struct TabRootCompactTitleModifier: ViewModifier {
    let title: String
    var isEnabled = true
    @State private var showsCompactTitle = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                TabRootCompactTitlePolicy.showsCompactTitle(
                    contentOffsetY: geometry.contentOffset.y,
                    topInset: geometry.contentInsets.top
                )
            } action: { _, shows in
                withAnimation(.easeInOut(duration: 0.2)) { showsCompactTitle = shows }
            }
            .overlay(alignment: .top) {
                if isEnabled && showsCompactTitle {
                    TabRootCompactTitle(title: title)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
    }
}

enum TabRootCompactTitlePolicy {
    static func showsCompactTitle(contentOffsetY: CGFloat, topInset: CGFloat) -> Bool {
        contentOffsetY + topInset > TabRootHeaderMetrics.compactTitleThreshold
    }
}

private struct TabRootCompactTitle: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let title: String

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let fade = StatusBarScrimMetrics.fadeHeight
        let height = TabRootHeaderMetrics.compactBarHeight
        Text(title)
            .font(.headline.weight(.semibold))
            .fontDesign(theme == .defaultTheme ? .default : design.displayDesign)
            .foregroundStyle(theme == .defaultTheme ? Color.primary : design.ink)
            .lineLimit(1)
            .padding(.horizontal, 60)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .padding(.bottom, fade)
            .background {
                // Solid behind the title, fading out below it, in the screen's
                // own background colour like the status bar scrim above.
                LinearGradient(
                    stops: [
                        .init(color: design.background, location: 0),
                        .init(color: design.background, location: height / (height + fade)),
                        .init(color: design.background.opacity(0), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum StatusBarScrimMetrics {
    static let fadeHeight: CGFloat = 14
}

extension View {
    func tabRootCompactTitle(_ title: String, isEnabled: Bool = true) -> some View {
        modifier(TabRootCompactTitleModifier(title: title, isEnabled: isEnabled))
    }
}
