import Testing
@testable import Tsundoku

struct AppDockLayoutTests {
    @Test func identifiesPadTabLayoutByDeviceIdiom() {
        #expect(AppTabLayout.usesPadTabLayout(userInterfaceIdiom: .pad))
        #expect(!AppTabLayout.usesPadTabLayout(userInterfaceIdiom: .phone))
    }

    @Test func padTabBarUsesCompactPresentationWithoutChangingPhonePresentation() {
        #expect(AppTabLayout.tabBarHorizontalSizeClass(
            contentHorizontalSizeClass: .regular,
            usesPadTabLayout: true
        ) == .compact)
        #expect(AppTabLayout.tabBarHorizontalSizeClass(
            contentHorizontalSizeClass: .regular,
            usesPadTabLayout: false
        ) == .regular)
    }
}
