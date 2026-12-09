import SwiftUI
import Testing
@testable import Tsundoku

struct AppTabLayoutTests {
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

    @Test func phoneTabBarCanStayExpandedWhilePadAlwaysStaysFixed() {
        #expect(AppTabLayout.minimizeBehavior(usesPadTabLayout: false, keepsExpanded: false) == .onScrollDown)
        #expect(AppTabLayout.minimizeBehavior(usesPadTabLayout: false, keepsExpanded: true) == .never)
        #expect(AppTabLayout.minimizeBehavior(usesPadTabLayout: true, keepsExpanded: false) == .never)
    }

    @Test func padKeepsSearchInsideTheCenteredBar() {
        #expect(AppTabLayout.searchRole(usesPadTabLayout: true) == nil)
        #expect(AppTabLayout.searchRole(usesPadTabLayout: false) != nil)
    }
}
