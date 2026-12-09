import SwiftUI
import UIKit

// The app themes' palettes and print textures. Shared with the widget
// extension, so this file must not depend on app state or app assets.

extension Color {
    /// The app accent (Assets.xcassets AccentColor), spelled out because the
    /// widget extension has no asset catalog. Keep the two in step.
    static let tsundokuAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.482, green: 0.576, blue: 1.000, alpha: 1)
            : UIColor(red: 0.274, green: 0.416, blue: 0.980, alpha: 1)
    })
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
                accent: .tsundokuAccent,
                accentInk: .white,
                badgeBackground: .tsundokuAccent,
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

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
