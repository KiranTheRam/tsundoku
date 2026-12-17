import Testing
@testable import Tsundoku

struct LibraryScopePickerTests {
    @Test func keepsTheSharedPhoneAndPadOrder() {
        #expect(LibraryCatalogScope.allCases.map(\.title) == [
            "Series",
            "Authors",
            "Genres",
            "Collections",
            "Readlists"
        ])
    }

    @Test func folderScopesKeepLibrarySelection() {
        #expect(LibraryCatalogScope.authors.grouping == .author)
        #expect(LibraryCatalogScope.genres.grouping == .genre)
        #expect(LibraryCatalogScope.series.grouping == nil)
    }

    @Test func writerNamesUseSurnamesForTheAlphabetIndex() {
        #expect(AuthorCatalogItem.sortName("Mary Shelley") == "Shelley Mary")
        #expect(AuthorCatalogItem.sortName("Shelley, Mary") == "Shelley Mary")
        #expect(AuthorCatalogItem.sortName("Robert Downey, Jr.") == "Downey Robert")
        let imported = AuthorCatalogItem.displayName("Alex Smith [123]")
        #expect(imported == "Alex Smith")
        #expect(AuthorCatalogItem.sortName(imported) == "Smith Alex")
        #expect(AuthorCatalogItem.sortName("CLAMP") == "CLAMP")
        #expect(LibraryAlphabet.letter(for: AuthorCatalogItem.sortName("Sam Éclair")) == "E")
    }
}
