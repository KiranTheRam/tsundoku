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

enum AppSurfaceStyle {
    case material
    case solid
}

/// A faint, tiled print texture that gives a theme its material character.
enum AppBackgroundTexture: Equatable {
    case none
    /// Warm paper fibres and speckles (Kissa).
    case paperGrain
    /// A 45-degree halftone dot screen like printed manga tone (Screentone).
    case halftone
}

enum AppProgressFillStyle {
    case solid
    case striped
}

struct AppShadowStyle {
    let color: Color
    let opacity: Double
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
}

struct AppThemeDesign {
    let background: Color
    let groupedBackground: Color
    let surface: Color
    let elevatedSurface: Color
    let ink: Color
    let secondaryInk: Color
    let tertiaryInk: Color
    let accent: Color
    let accentInk: Color
    let badgeBackground: Color
    let badgeInk: Color
    let progressTrack: Color
    let hairline: Color
    let surfaceStyle: AppSurfaceStyle
    let cardCornerRadius: CGFloat
    let panelCornerRadius: CGFloat
    let displayDesign: Font.Design
    let displayWeight: Font.Weight
    let displayTracking: CGFloat
    let cardShadow: AppShadowStyle
    let floatingShadow: AppShadowStyle
    var backgroundTexture: AppBackgroundTexture = .none
    var textureOpacity: Double = 0
}

extension AppAppearanceMode {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension AppThemeID {
    var progressFillStyle: AppProgressFillStyle {
        self == .screentone ? .striped : .solid
    }

    var showsProgressToastShadow: Bool {
        self != .screentone
    }

    func design(for colorScheme: ColorScheme) -> AppThemeDesign {
        let dark = colorScheme == .dark
        switch self {
        case .defaultTheme:
            return AppThemeDesign(
                background: Color(uiColor: .systemBackground),
                groupedBackground: Color(uiColor: .systemGroupedBackground),
                surface: Color(uiColor: .secondarySystemBackground),
                elevatedSurface: Color(uiColor: .tertiarySystemBackground),
                ink: .primary,
                secondaryInk: .secondary,
                tertiaryInk: Color(uiColor: .tertiaryLabel),
                accent: Color(.accent),
                accentInk: .white,
                badgeBackground: Color(.accent),
                badgeInk: .white,
                progressTrack: Color.primary.opacity(0.12),
                hairline: Color.primary.opacity(0.08),
                surfaceStyle: .material,
                cardCornerRadius: 12,
                panelCornerRadius: 16,
                displayDesign: .rounded,
                displayWeight: .bold,
                displayTracking: 0,
                cardShadow: AppShadowStyle(color: .black, opacity: 0.12, radius: 3, x: 0, y: 2),
                floatingShadow: AppShadowStyle(color: .black, opacity: 0.16, radius: 12, x: 0, y: 5)
            )
        case .screentone:
            return AppThemeDesign(
                background: dark ? Color(hex: 0x101010) : .white,
                groupedBackground: dark ? Color(hex: 0x070707) : Color(hex: 0xF1F1EC),
                surface: dark ? Color(hex: 0x181818) : .white,
                elevatedSurface: dark ? Color(hex: 0x1F1F1F) : .white,
                ink: dark ? Color(hex: 0xF5F5F0) : .black,
                secondaryInk: dark ? Color(hex: 0xA9A9A3) : Color(hex: 0x4B4B4B),
                tertiaryInk: dark ? Color(hex: 0x6E6E69) : Color(hex: 0x8C8C8C),
                accent: dark ? Color(hex: 0xFF3B41) : Color(hex: 0xDC1C24),
                accentInk: dark ? Color(hex: 0x14100F) : .white,
                badgeBackground: dark ? Color(hex: 0xF5F5F0) : .black,
                badgeInk: dark ? Color(hex: 0x101010) : .white,
                progressTrack: (dark ? Color.white : .black).opacity(dark ? 0.16 : 0.14),
                hairline: (dark ? Color.white : .black).opacity(dark ? 0.20 : 0.18),
                surfaceStyle: .solid,
                cardCornerRadius: 8,
                panelCornerRadius: 10,
                displayDesign: .default,
                displayWeight: .heavy,
                displayTracking: -0.5,
                cardShadow: AppShadowStyle(color: dark ? Color(hex: 0xF5F5F0) : .black, opacity: 1, radius: 0, x: 4, y: 4),
                floatingShadow: AppShadowStyle(color: dark ? Color(hex: 0xF5F5F0) : .black, opacity: 1, radius: 0, x: 4, y: 4),
                backgroundTexture: .halftone,
                textureOpacity: dark ? 0.07 : 0.085
            )
        case .spectrum:
            return AppThemeDesign(
                background: dark ? Color(hex: 0x120E1C) : Color(hex: 0xFBF8FF),
                groupedBackground: dark ? Color(hex: 0x0B0812) : Color(hex: 0xF2ECFB),
                surface: dark ? Color(hex: 0x1E1830) : .white,
                elevatedSurface: dark ? Color(hex: 0x261F3C) : .white,
                ink: dark ? Color(hex: 0xF3EEFF) : Color(hex: 0x1A1030),
                secondaryInk: dark ? Color(hex: 0xADA2C6) : Color(hex: 0x5D5478),
                tertiaryInk: dark ? Color(hex: 0x7A6F94) : Color(hex: 0x928AA8),
                accent: dark ? Color(hex: 0xFF6B7C) : Color(hex: 0xF2385A),
                accentInk: dark ? Color(hex: 0x1A0A10) : .white,
                badgeBackground: dark ? Color(hex: 0xFF4FA3) : Color(hex: 0xE01876),
                badgeInk: dark ? Color(hex: 0x16101F) : .white,
                progressTrack: (dark ? Color.white : Color(hex: 0x260E4A)).opacity(dark ? 0.14 : 0.12),
                hairline: (dark ? Color.white : Color(hex: 0x260E4A)).opacity(dark ? 0.11 : 0.10),
                surfaceStyle: .solid,
                cardCornerRadius: 16,
                panelCornerRadius: 20,
                displayDesign: .rounded,
                displayWeight: .heavy,
                displayTracking: -0.4,
                cardShadow: AppShadowStyle(color: dark ? .black : Color(hex: 0x3C1478), opacity: dark ? 0.50 : 0.16, radius: dark ? 20 : 18, x: 0, y: 6),
                floatingShadow: AppShadowStyle(color: dark ? .black : Color(hex: 0x3C1478), opacity: dark ? 0.60 : 0.20, radius: dark ? 30 : 28, x: 0, y: 10)
            )
        case .kissa:
            return AppThemeDesign(
                background: dark ? Color(hex: 0x1B1712) : Color(hex: 0xEDE3CB),
                groupedBackground: dark ? Color(hex: 0x13100C) : Color(hex: 0xE3D7B9),
                surface: dark ? Color(hex: 0x262119) : Color(hex: 0xF6EFDD),
                elevatedSurface: dark ? Color(hex: 0x2E2820) : Color(hex: 0xFAF5E8),
                ink: dark ? Color(hex: 0xF0E2C4) : Color(hex: 0x2C2820),
                secondaryInk: dark ? Color(hex: 0xAFA189) : Color(hex: 0x6A6152),
                tertiaryInk: dark ? Color(hex: 0x7B7160) : Color(hex: 0x958B77),
                accent: dark ? Color(hex: 0x6FBF9B) : Color(hex: 0x1E5A46),
                accentInk: dark ? Color(hex: 0x13100C) : Color(hex: 0xF6EFDD),
                badgeBackground: dark ? Color(hex: 0x6FBF9B) : Color(hex: 0x1E5A46),
                badgeInk: dark ? Color(hex: 0x13100C) : Color(hex: 0xF6EFDD),
                progressTrack: (dark ? Color(hex: 0xF0E2C4) : Color(hex: 0x3E321C)).opacity(dark ? 0.16 : 0.18),
                hairline: (dark ? Color(hex: 0xF0E2C4) : Color(hex: 0x3E321C)).opacity(dark ? 0.15 : 0.20),
                surfaceStyle: .solid,
                cardCornerRadius: 6,
                panelCornerRadius: 10,
                displayDesign: .serif,
                displayWeight: .semibold,
                displayTracking: 0,
                cardShadow: AppShadowStyle(color: dark ? .black : Color(hex: 0x46371E), opacity: dark ? 0.45 : 0.24, radius: dark ? 8 : 6, x: 0, y: 2),
                floatingShadow: AppShadowStyle(color: dark ? .black : Color(hex: 0x46371E), opacity: dark ? 0.55 : 0.26, radius: dark ? 22 : 18, x: 0, y: 6),
                backgroundTexture: .paperGrain,
                textureOpacity: dark ? 0.10 : 0.12
            )
        }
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

/// Draws a theme's print texture from one small cached tile, so scrolling
/// screens never re-render thousands of marks.
struct ThemeTextureLayer: View {
    let design: AppThemeDesign

    var body: some View {
        if let tile = ThemeTextureTiles.tile(for: design.backgroundTexture) {
            Image(uiImage: tile)
                .renderingMode(.template)
                .resizable(resizingMode: .tile)
                .foregroundStyle(design.ink.opacity(design.textureOpacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

@MainActor
enum ThemeTextureTiles {
    private static var cache: [AppBackgroundTexture: UIImage] = [:]

    static func tile(for texture: AppBackgroundTexture) -> UIImage? {
        guard texture != .none else { return nil }
        if let cached = cache[texture] { return cached }
        let image: UIImage
        switch texture {
        case .none: return nil
        case .paperGrain: image = paperGrainTile()
        case .halftone: image = halftoneTile()
        }
        cache[texture] = image
        return image
    }

    /// Seeded so the grain is identical on every launch and device.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static func paperGrainTile() -> UIImage {
        let side: CGFloat = 180
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let cg = context.cgContext
            var rng = SeededGenerator(state: 0x7453_756E_646F_6B75)
            // Fine speckles of varying density.
            for _ in 0..<900 {
                let x = CGFloat.random(in: 0..<side, using: &rng)
                let y = CGFloat.random(in: 0..<side, using: &rng)
                let r = CGFloat.random(in: 0.25...0.75, using: &rng)
                cg.setFillColor(UIColor(white: 0, alpha: CGFloat.random(in: 0.25...0.9, using: &rng)).cgColor)
                cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            // Short, mostly horizontal pulp fibres.
            cg.setLineCap(.round)
            for _ in 0..<70 {
                let x = CGFloat.random(in: 0..<side, using: &rng)
                let y = CGFloat.random(in: 0..<side, using: &rng)
                let length = CGFloat.random(in: 3...11, using: &rng)
                let angle = CGFloat.random(in: -0.6...0.6, using: &rng)
                cg.setStrokeColor(UIColor(white: 0, alpha: CGFloat.random(in: 0.3...0.8, using: &rng)).cgColor)
                cg.setLineWidth(CGFloat.random(in: 0.3...0.6, using: &rng))
                // Wrap fibres at the tile edges so the pattern is seamless.
                for dx in [-side, 0, side] {
                    for dy in [-side, 0, side] {
                        cg.move(to: CGPoint(x: x + dx, y: y + dy))
                        cg.addLine(to: CGPoint(x: x + dx + cos(angle) * length, y: y + dy + sin(angle) * length))
                    }
                }
                cg.strokePath()
            }
        }
    }

    private static func halftoneTile() -> UIImage {
        // Two staggered rows produce a 45-degree screen that tiles seamlessly.
        let pitch: CGFloat = 6
        let size = CGSize(width: pitch, height: pitch)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            let r: CGFloat = 1.05
            for center in [CGPoint(x: 0, y: 0), CGPoint(x: pitch, y: 0), CGPoint(x: 0, y: pitch),
                           CGPoint(x: pitch, y: pitch), CGPoint(x: pitch / 2, y: pitch / 2)] {
                cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            }
        }
    }
}

struct HalftoneFill: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            for y in stride(from: CGFloat(2), through: size.height, by: 6) {
                for x in stride(from: CGFloat(2), through: size.width, by: 6) {
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)),
                        with: .color(color)
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct StripedFill: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 7
            let stripeWidth: CGFloat = 2
            for offset in stride(
                from: -size.height,
                through: size.width + size.height,
                by: spacing
            ) {
                var path = Path()
                path.move(to: CGPoint(x: offset, y: size.height))
                path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                context.stroke(path, with: .color(color), lineWidth: stripeWidth)
            }
        }
        .accessibilityHidden(true)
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

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
