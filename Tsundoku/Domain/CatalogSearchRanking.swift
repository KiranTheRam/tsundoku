import Foundation

/// One server's search: series whose titles match, and the series written
/// by people whose names match.
struct CatalogSearchResult: Sendable {
    struct Author: Sendable {
        let name: String
        let series: [Series]
    }

    var titles: [Series]
    var authors: [Author]
}

/// Mixes author matches in with title matches. Every result gets the
/// strength of its best match (`MatchStrength`); stronger matches come
/// first, and equal ones keep the servers' order with title matches ahead.
enum CatalogSearchRanking {
    struct Person: Equatable, Sendable {
        let id: Int
        let name: String
        var aliases: [String] = []
    }

    struct Item: Equatable {
        let series: Series
        /// The matching author, shown on the card.
        let author: String?
    }

    enum MatchStrength: Int, Comparable {
        case exact, prefix, wordPrefix, contains, other

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private static let locale = Locale(identifier: "en_US_POSIX")

    /// Lowercased, without diacritics or punctuation, with single spaces.
    static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ")
            .joined(separator: " ")
    }

    static func strength(of text: String, for query: String) -> MatchStrength {
        let text = folded(text)
        let query = folded(query)
        guard !query.isEmpty, !text.isEmpty else { return .other }
        if text == query { return .exact }
        if text.hasPrefix(query) { return .prefix }
        if text.contains(" " + query) { return .wordPrefix }
        if text.contains(query) { return .contains }
        return .other
    }

    /// The people worth searching: Kavita also matches names with the
    /// spaces and punctuation removed ("oda" finds "Ellis O. Day"), so only
    /// names or aliases that contain the query are kept, strongest first.
    static func authors(_ people: [Person], matching query: String, limit: Int) -> [Person] {
        var seen = Set<Int>()
        return people.enumerated()
            .compactMap { index, person -> (Int, MatchStrength, Person)? in
                guard seen.insert(person.id).inserted else { return nil }
                let best = ([person.name] + person.aliases).map { strength(of: $0, for: query) }.min() ?? .other
                return best == .other ? nil : (index, best, person)
            }
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
            .prefix(limit)
            .map(\.2)
    }

    /// Every server's matches in one list, each series once.
    static func merged(_ results: [CatalogSearchResult], query: String) -> [Item] {
        struct Candidate {
            var item: Item
            var strength: MatchStrength
            var isTitleMatch: Bool
            let order: Int
        }
        var candidates: [SeriesKey: Candidate] = [:]
        var order = 0
        func add(_ series: Series, author: String?, strength: MatchStrength) {
            defer { order += 1 }
            guard var existing = candidates[series.key] else {
                candidates[series.key] = Candidate(
                    item: Item(series: series, author: author), strength: strength,
                    isTitleMatch: author == nil, order: order
                )
                return
            }
            if strength < existing.strength {
                existing.strength = strength
                existing.isTitleMatch = author == nil
            }
            if existing.item.author == nil, let author {
                existing.item = Item(series: existing.item.series, author: author)
            }
            candidates[series.key] = existing
        }
        for result in results {
            for series in result.titles {
                let titles = [series.title, SeriesCatalogOrdering.effectiveTitle(for: series)] + series.alternateTitles
                add(series, author: nil, strength: titles.map { strength(of: $0, for: query) }.min() ?? .other)
            }
        }
        for result in results {
            for author in result.authors {
                let strength = strength(of: author.name, for: query)
                for series in author.series { add(series, author: author.name, strength: strength) }
            }
        }
        return candidates.values.sorted {
            if $0.strength != $1.strength { return $0.strength < $1.strength }
            if $0.isTitleMatch != $1.isTitleMatch { return $0.isTitleMatch }
            return $0.order < $1.order
        }.map(\.item)
    }
}
