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
            .tint(design.accent)
            .foregroundStyle(design.ink)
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
