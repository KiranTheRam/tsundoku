import SwiftUI
import Testing
@testable import Tsundoku

struct AppTabLayoutTests {
    @Test func eachSearchTabVisitRequestsFocusWithoutReapplyingAnOldSystemQuery() {
        var activation = SearchActivation()
        activation.activate(query: "Dune")
        let requested = activation
        #expect(requested.requestedQuery == "Dune")
        activation.activate()
        #expect(activation.id != requested.id)
        #expect(activation.requestedQuery == nil)
        let previous = activation.id
        activation.activate()
        #expect(activation.id != previous)
        activation.activate(query: "")
        #expect(activation.requestedQuery == "")
    }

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

    @Test func expandedTabBarNeverShrinks() {
        #expect(AppTabLayout.minimizeBehavior(keepsExpanded: false) == .onScrollDown)
        #expect(AppTabLayout.minimizeBehavior(keepsExpanded: true) == .never)
    }

    @Test func padStartsExpandedAndPhoneStartsShrinking() {
        #expect(AppTabLayout.keepsExpandedByDefault(usesPadTabLayout: true))
        #expect(!AppTabLayout.keepsExpandedByDefault(usesPadTabLayout: false))
    }

    @Test func onlyAnExpandedPadBarKeepsSearchInside() {
        #expect(AppTabLayout.searchRole(usesPadTabLayout: true, keepsExpanded: true) == nil)
        #expect(AppTabLayout.searchRole(usesPadTabLayout: true, keepsExpanded: false) != nil)
        #expect(AppTabLayout.searchRole(usesPadTabLayout: false, keepsExpanded: true) != nil)
        #expect(AppTabLayout.searchRole(usesPadTabLayout: false, keepsExpanded: false) != nil)
    }
}
