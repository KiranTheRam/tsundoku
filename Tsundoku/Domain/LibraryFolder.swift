import Foundation

enum LibraryGrouping: Int, Hashable, Sendable {
    // Kavita SeriesFilterField
    case author = 17
    case genre = 18

    var title: String { self == .author ? "Author" : "Genre" }
}

struct LibraryFolderEntry: Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let hasPortrait: Bool
}

struct LibraryFolder: Hashable, Identifiable, Sendable {
    struct Portrait: Hashable, Sendable {
        let server: ServerID
        let person: Int
    }

    let id: String
    let name: String
    let grouping: LibraryGrouping
    let libraryID: String?
    var members: [ServerID: Set<Int>] = [:]
    var portraits: [Portrait] = []

    static func merge(_ sources: [(ServerID, [LibraryFolderEntry])], by grouping: LibraryGrouping,
                      libraryID: String?) -> [Self] {
        var folders: [String: Self] = [:]
        for (server, entries) in sources {
            for entry in entries {
                let name = entry.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !name.isEmpty else { continue }
                let key = name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                if folders[key] == nil {
                    folders[key] = Self(id: key, name: name, grouping: grouping, libraryID: libraryID)
                }
                if folders[key]?.members[server, default: []].insert(entry.id).inserted == true,
                   entry.hasPortrait, grouping == .author {
                    folders[key]?.portraits.append(Portrait(server: server, person: entry.id))
                }
            }
        }
        // In the alphabet index's order, so each letter's folders are together.
        return folders.values.map { ($0, LibraryAlphabet.rank(of: $0.name)) }
            .sorted { LibraryAlphabet.compare($0.0.name, rank: $0.1, $1.0.name, rank: $1.1) == .orderedAscending }
            .map(\.0)
    }
}
