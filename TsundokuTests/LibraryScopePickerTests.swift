import Testing
@testable import Tsundoku

struct LibraryScopePickerTests {
    @Test func keepsTheSharedPhoneAndPadOrder() {
        #expect(LibraryCatalogScope.allCases.map(\.title) == [
            "Series",
            "Collections",
            "Readlists"
        ])
    }
}
