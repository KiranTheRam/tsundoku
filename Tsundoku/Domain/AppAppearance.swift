import Foundation

// Shared with the widget extension, which draws its widgets in the theme
// the app publishes (`TsundokuSharedStore.saveAppearance`).

enum AppThemeID: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case defaultTheme = "default"
    case screentone
    case spectrum
    case kissa
    case tide
    case circuit
    case lantern
    case wisteria

    var id: String { rawValue }

    var title: String {
        switch self {
        case .defaultTheme: "Default"
        case .screentone: "Screentone"
        case .spectrum: "Spectrum"
        case .kissa: "Kissa"
        case .tide: "Tide"
        case .circuit: "Circuit"
        case .lantern: "Lantern"
        case .wisteria: "Wisteria"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct AppAppearanceSettings: Codable, Equatable, Sendable {
    var version = 1
    var theme: AppThemeID = .defaultTheme
    var appearance: AppAppearanceMode = .system

    init(
        theme: AppThemeID = .defaultTheme,
        appearance: AppAppearanceMode = .system
    ) {
        self.theme = theme
        self.appearance = appearance
    }

    private enum CodingKeys: String, CodingKey {
        case version, theme, appearance
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        theme = try values.decodeIfPresent(AppThemeID.self, forKey: .theme) ?? .defaultTheme
        appearance = try values.decodeIfPresent(AppAppearanceMode.self, forKey: .appearance) ?? .system
    }
}
