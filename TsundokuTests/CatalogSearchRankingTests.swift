import Foundation
import Testing
@testable import Tsundoku

struct CatalogSearchRankingTests {
    private let serverID = ServerID()

    private func series(_ id: String, _ title: String, sortTitle: String? = nil, alternates: [String] = []) -> Series {
        Series(
            key: SeriesKey(serverID: serverID, remoteID: id),
            libraryID: "library",
            title: title,
            catalogSortTitle: sortTitle,
            summary: "",
            status: "",
            readingDirection: "RIGHT_TO_LEFT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: nil,
            alternateTitles: alternates
        )
    }

    @Test func kavitaSortNamesIgnoreLeadingArticles() {
        let berserk = series("berserk", "Berserk", sortTitle: "Berserk")
        let apothecary = series("apothecary", "The Apothecary Diaries", sortTitle: "The Apothecary Diaries")
        let tower = series("tower", "Tower of God", sortTitle: "Tower of God")
        let anEnd = series("end", "An End", sortTitle: "An End")

        #expect(SeriesCatalogOrdering.sorted([tower, berserk, apothecary, anEnd]).map(\.key.remoteID)
            == ["apothecary", "berserk", "end", "tower"])
        #expect(SeriesCatalogOrdering.effectiveTitle(for: apothecary) == "Apothecary Diaries")
        // A title that is only an article, or starts with "The" as a word, keeps it.
        #expect(SeriesCatalogOrdering.effectiveTitle("The") == "The")
        #expect(SeriesCatalogOrdering.effectiveTitle("Theater Days") == "Theater Days")
    }

    @Test func matchStrengthPrefersWholeAndLeadingMatches() {
        #expect(CatalogSearchRanking.strength(of: "Eiichirō Oda", for: "eiichiro oda") == .exact)
        #expect(CatalogSearchRanking.strength(of: "One Piece", for: "one") == .prefix)
        #expect(CatalogSearchRanking.strength(of: "Eiichiro Oda", for: "oda") == .wordPrefix)
        #expect(CatalogSearchRanking.strength(of: "Kodansha", for: "oda") == .contains)
        #expect(CatalogSearchRanking.strength(of: "Ellis O. Day", for: "oda") == .other)
    }

    @Test func authorsKeepOnlyNamesThatContainTheQuery() {
        let people: [CatalogSearchRanking.Person] = [
            .init(id: 1, name: "Ellis O. Day"),
            .init(id: 2, name: "Tomohito Oda"),
            .init(id: 3, name: "Oda Eiichiro"),
            .init(id: 2, name: "Tomohito Oda"),
            .init(id: 4, name: "Someone", aliases: ["Odagiri"])
        ]

        let kept = CatalogSearchRanking.authors(people, matching: "oda", limit: 2)
        #expect(kept.map(\.id) == [3, 4])
        #expect(CatalogSearchRanking.authors(people, matching: "oda", limit: 10).map(\.id) == [3, 4, 2])
    }

    @Test func authorMatchesMixWithTitleMatchesByStrength() {
        let onePiece = series("op", "One Piece")
        let odaTitle = series("odd", "Odd Taxi")
        let alternate = series("alt", "Yugami-kun", alternates: ["Something else"])
        let result = CatalogSearchResult(
            titles: [alternate, odaTitle],
            authors: [.init(name: "Eiichiro Oda", series: [onePiece, alternate])]
        )

        let merged = CatalogSearchRanking.merged([result], query: "oda")
        // "Odd Taxi" does not contain "oda"; the author's name starts a word
        // with it, which lifts both of their series, in the servers' order.
        #expect(merged.map(\.series.key.remoteID) == ["alt", "op", "odd"])
        #expect(merged.first?.author == "Eiichiro Oda")
        // A series found both ways appears once and keeps its author.
        #expect(merged.filter { $0.series.key.remoteID == "alt" }.count == 1)
    }

    @Test func titleMatchesComeFirstAtEqualStrength() {
        let titled = series("titled", "Berserk of Gluttony")
        let written = series("written", "Vagabond")
        let result = CatalogSearchResult(
            titles: [titled],
            authors: [.init(name: "Berserk Fan", series: [written])]
        )

        #expect(CatalogSearchRanking.merged([result], query: "berserk").map(\.series.key.remoteID)
            == ["titled", "written"])
    }

    @Test func searchGroupDecodesPeopleWithoutBreakingSeries() throws {
        let json = Data("""
        {"series":[{"seriesId":7}],
         "persons":[{"id":2486,"name":"Eiichiro Oda","roles":[],"aliases":[{"alias":"Oda Eiichiro"}]},
                    {"name":"No id"},
                    {"id":5,"name":"Plain","aliases":["Alias"]}]}
        """.utf8)
        let group = try JSONDecoder().decode(KavitaSearchGroupDTO.self, from: json)
        #expect(group.series?.map(\.seriesId) == [7])
        #expect(group.persons.map(\.id) == [2486, 5])
        #expect(group.persons.first?.aliases == ["Oda Eiichiro"])
        #expect(group.persons.last?.aliases == ["Alias"])

        let odd = try JSONDecoder().decode(KavitaSearchGroupDTO.self, from: Data(#"{"series":[],"persons":{"x":1}}"#.utf8))
        #expect(odd.persons.isEmpty)
    }

    @Test func farMovesGetANewIdentityAndNearMovesGlide() {
        let keys = (0..<10).map { SeriesKey(serverID: serverID, remoteID: "\($0)") }
        let before = keys
        // 0 moves to the end (9 places), 1 and 2 shift by one, the rest stay.
        let after = Array(keys[1...]) + [keys[0]]
        let epochs = LibrarySortAnimation.epochs(from: before, to: after, current: [keys[0]: 2], window: 4)
        #expect(epochs[keys[0]] == 3)
        #expect(epochs[keys[1]] == nil)
        #expect(epochs[keys[9]] == nil)
        // A series new to the order is an insertion either way.
        let added = SeriesKey(serverID: serverID, remoteID: "new")
        #expect(LibrarySortAnimation.epochs(from: before, to: before + [added], current: [:], window: 4)[added] == 1)
    }
}
