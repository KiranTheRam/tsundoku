import Testing
@testable import Tsundoku

struct AppNavigationPreferencesTests {
    @Test func libraryScopePickerKeepsTheSharedPhoneAndPadOrder() {
        #expect(LibraryCatalogScope.allCases.map(\.title) == [
            "Series",
            "Collections",
            "Readlists"
        ])
    }
}
