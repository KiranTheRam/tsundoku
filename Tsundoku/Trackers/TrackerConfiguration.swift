import Foundation

enum TrackerClientIDSource: Equatable, Sendable {
    case manualOverride
    case bundled
    case unavailable
}

struct TrackerClientIDResolution: Equatable, Sendable {
    let value: String?
    let source: TrackerClientIDSource
}

struct TrackerClientIDConfiguration: Equatable, Sendable {
    private let bundledValues: [TrackerService: String]

    init(infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        bundledValues = Dictionary(uniqueKeysWithValues: TrackerService.allCases.compactMap { service in
            let key = service == .aniList ? "AniListClientID" : "MALClientID"
            guard let value = Self.normalized(infoDictionary[key] as? String),
                  !Self.isKnownTestPlaceholder(value) else { return nil }
            return (service, value)
        })
    }

    init(aniList: String?, myAnimeList: String?) {
        bundledValues = Dictionary(uniqueKeysWithValues: [
            (TrackerService.aniList, Self.normalized(aniList)),
            (TrackerService.myAnimeList, Self.normalized(myAnimeList))
        ].compactMap { service, value in
            guard let value, !Self.isKnownTestPlaceholder(value) else { return nil }
            return (service, value)
        })
    }

    func resolve(service: TrackerService, manualOverride: String?) -> TrackerClientIDResolution {
        if let override = Self.normalized(manualOverride), !Self.isKnownTestPlaceholder(override) {
            return TrackerClientIDResolution(value: override, source: .manualOverride)
        }
        if let bundled = bundledValues[service] {
            return TrackerClientIDResolution(value: bundled, source: .bundled)
        }
        return TrackerClientIDResolution(value: nil, source: .unavailable)
    }

    func bundledClientID(for service: TrackerService) -> String? {
        bundledValues[service]
    }

    static func releasePreflightError(aniList: String?, myAnimeList: String?) -> String? {
        var missing: [String] = []
        if normalized(aniList).map(isKnownTestPlaceholder) != false { missing.append("ANILIST_CLIENT_ID") }
        if normalized(myAnimeList).map(isKnownTestPlaceholder) != false { missing.append("MAL_CLIENT_ID") }
        guard !missing.isEmpty else { return nil }
        return "Release OAuth configuration is missing: \(missing.joined(separator: ", ")). Add the public client IDs to Config/Personal.xcconfig before archiving."
    }

    static func isKnownTestPlaceholder(_ value: String) -> Bool {
        ["anilist-id", "mal-id"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              !normalized.contains("$("),
              !normalized.hasPrefix("YOUR_") else { return nil }
        return normalized
    }
}
