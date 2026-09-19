import Testing
@testable import Tsundoku

struct AppNavigationPreferencesTests {
    @Test func libraryScopeAccessoryAppearsOnlyAtPadLibraryRoot() {
        #expect(AppTabLayout.showsLibraryScopeAccessory(
            selection: .library,
            libraryPathIsEmpty: true,
            usesPadTabLayout: true
        ))
        #expect(!AppTabLayout.showsLibraryScopeAccessory(
            selection: .library,
            libraryPathIsEmpty: false,
            usesPadTabLayout: true
        ))
        #expect(!AppTabLayout.showsLibraryScopeAccessory(
            selection: .home,
            libraryPathIsEmpty: true,
            usesPadTabLayout: true
        ))
        #expect(!AppTabLayout.showsLibraryScopeAccessory(
            selection: .library,
            libraryPathIsEmpty: true,
            usesPadTabLayout: false
        ))
    }
}
