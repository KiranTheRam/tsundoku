import SwiftUI
import Testing
import UIKit
@testable import Tsundoku

@MainActor
struct AppThemeDesignTests {
    @Test func inheritedColorsFollowTheReaderSheetAppearance() {
        for theme in AppThemeID.allCases where theme != .defaultTheme {
            let ink = UIColor(theme.adaptiveInk)
            let accent = UIColor(theme.adaptiveAccent)
            for scheme in [ColorScheme.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
                let palette = theme.design(for: scheme)
                #expect(ink.resolvedColor(with: traits) == UIColor(palette.ink).resolvedColor(with: traits))
                #expect(accent.resolvedColor(with: traits) == UIColor(palette.accent).resolvedColor(with: traits))
            }
        }
    }

    @Test func themesUseTheirOwnBackgroundTextures() {
        for scheme in [ColorScheme.light, .dark] {
            #expect(AppThemeID.defaultTheme.design(for: scheme).backgroundTexture == .none)
            #expect(AppThemeID.spectrum.design(for: scheme).backgroundTexture == .none)
            #expect(AppThemeID.screentone.design(for: scheme).backgroundTexture == .halftone)
            #expect(AppThemeID.kissa.design(for: scheme).backgroundTexture == .paperGrain)
            #expect(AppThemeID.tide.design(for: scheme).backgroundTexture == .waves)
            #expect(AppThemeID.circuit.design(for: scheme).backgroundTexture == .grid)
            #expect(AppThemeID.lantern.design(for: scheme).backgroundTexture == .diamonds)
            #expect(AppThemeID.wisteria.design(for: scheme).backgroundTexture == .none)
            for theme in AppThemeID.allCases {
                let design = theme.design(for: scheme)
                // Textures must stay a whisper behind content.
                #expect(design.textureOpacity >= 0 && design.textureOpacity <= 0.15)
                #expect((design.backgroundTexture == .none) == (design.textureOpacity == 0))
            }
        }
    }

    @Test func textureTilesAreCachedAndSeamlessSized() throws {
        #expect(ThemeTextureTiles.tile(for: .none) == nil)
        let grain = try #require(ThemeTextureTiles.tile(for: .paperGrain))
        #expect(grain === ThemeTextureTiles.tile(for: .paperGrain))
        #expect(grain.size.width == grain.size.height)
        let halftone = try #require(ThemeTextureTiles.tile(for: .halftone))
        #expect(halftone.size == CGSize(width: 6, height: 6))
    }

    @Test(arguments: [AppThemeID.tide, .circuit, .lantern, .wisteria])
    func newThemesKeepTextAndBadgesLegible(theme: AppThemeID) throws {
        for scheme in [ColorScheme.light, .dark] {
            let design = theme.design(for: scheme)
            #expect(design.textureOpacity <= 0.05)
            if design.backgroundTexture != .none {
                let tile = try #require(ThemeTextureTiles.tile(for: design.backgroundTexture))
                #expect(tile === ThemeTextureTiles.tile(for: design.backgroundTexture))
            }
            for background in [design.background, design.groupedBackground, design.surface, design.elevatedSurface] {
                #expect(contrast(design.ink, background) >= 4.5)
                #expect(contrast(design.secondaryInk, background) >= 4.5)
                #expect(contrast(design.accent, background) >= 4.5)
            }
            #expect(contrast(design.accentInk, design.accent) >= 4.5)
            #expect(contrast(design.badgeInk, design.badgeBackground) >= 4.5)
        }
    }

    private func contrast(_ first: Color, _ second: Color) -> Double {
        func luminance(_ color: Color) -> Double {
            let rgb = color.resolve(in: EnvironmentValues())
            return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
        }
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test func defaultThemeKeepsSystemNavigationTitles() {
        for scheme in [ColorScheme.light, .dark] {
            let typography = NavigationTitleTypography(theme: .defaultTheme, colorScheme: scheme)
            #expect(typography.largeTitleAttributes == nil)
            #expect(typography.inlineTitleAttributes == nil)
        }
    }

    @Test func navigationTitlesUseEachThemesDisplayFace() throws {
        let kissa = try #require(NavigationTitleTypography(theme: .kissa, colorScheme: .light).largeTitleAttributes)
        let kissaFont = try #require(kissa[.font] as? UIFont)
        let plainSemibold = UIFont.systemFont(ofSize: kissaFont.pointSize, weight: .semibold)
        #expect(kissaFont.familyName != plainSemibold.familyName)

        let spectrum = try #require(NavigationTitleTypography(theme: .spectrum, colorScheme: .dark).largeTitleAttributes)
        let spectrumFont = try #require(spectrum[.font] as? UIFont)
        let plainHeavy = UIFont.systemFont(ofSize: spectrumFont.pointSize, weight: .heavy)
        #expect(spectrumFont.familyName != plainHeavy.familyName)
        #expect(spectrumFont.familyName != kissaFont.familyName)

        let screentone = try #require(NavigationTitleTypography(theme: .screentone, colorScheme: .light).largeTitleAttributes)
        #expect((screentone[.kern] as? CGFloat ?? 0) < 0)
        #expect(screentone[.foregroundColor] is UIColor)
    }

    @Test func spectrumSettingsAccentIsVividRatherThanSlate() {
        let settings = UIColor(AppThemeID.spectrum.accent(for: .settings, colorScheme: .light))
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        settings.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        #expect(saturation > 0.6)
    }
}
