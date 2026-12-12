import Foundation
import Testing
@testable import Tsundoku

struct HomeLayoutTests {
    @Test func emptyOrUnreadableStorageIsTheDefault() {
        #expect(HomeLayoutConfiguration(storage: "") == .default)
        #expect(HomeLayoutConfiguration(storage: "not json") == .default)
        #expect(HomeLayoutConfiguration.default.visibleSections
            == HomeSection.allCases.filter { !HomeSection.hiddenByDefault.contains($0) })
        #expect(!HomeLayoutConfiguration.default.isVisible(.readingCalendar))
        #expect(!HomeLayoutConfiguration.default.isVisible(.readingActivity))
        #expect(HomeLayoutConfiguration.default.storage == "")
    }

    @Test func defaultPutsReadingStatsAfterContinueReading() {
        let order = HomeLayoutConfiguration.default.order
        #expect(order.firstIndex(of: .readingStats) == order.firstIndex(of: .continueReading)! + 1)
    }

    @Test func roundTripsOrderAndHiddenSections() {
        var layout = HomeLayoutConfiguration.default
        layout.move(.recentHistory, to: 0)
        layout.setVisible(false, .downloads)
        let restored = HomeLayoutConfiguration(storage: layout.storage)
        #expect(restored == layout)
        #expect(restored.order.first == .recentHistory)
        #expect(!restored.visibleSections.contains(.downloads))
        #expect(restored.order.contains(.downloads))
    }

    @Test func movingClampsAndKeepsEverySectionOnce() {
        var layout = HomeLayoutConfiguration.default
        layout.move(.pinned, to: 99)
        #expect(layout.order.last == .pinned)
        layout.move(.pinned, to: -5)
        #expect(layout.order.first == .pinned)
        #expect(layout.order.count == HomeSection.allCases.count)
        #expect(Set(layout.order) == Set(HomeSection.allCases))
    }

    @Test func hiddenSectionKeepsItsPlaceWhenShownAgain() {
        var layout = HomeLayoutConfiguration.default
        layout.setVisible(false, .wantToRead)
        layout.setVisible(true, .wantToRead)
        #expect(layout == .default)
    }

    @Test func decodingDropsUnknownAndDuplicateSections() {
        let json = #"{"order":["recentHistory","bogus","recentHistory","pinned"],"hidden":["bogus","pinned"]}"#
        let layout = HomeLayoutConfiguration(storage: json)
        #expect(layout.order.count == HomeSection.allCases.count)
        #expect(layout.order.prefix(2) == [.recentHistory, .pinned])
        #expect(layout.visibleSections.first == .recentHistory)
        #expect(!layout.isVisible(.pinned))
    }

    @Test func sectionsMissingFromAnOlderLayoutGoToTheirDefaultPlace() {
        // A layout saved before Reading Stats existed.
        let json = #"{"order":["continueReading","pinned","downloads","wantToRead","recentlyUpdated","recentHistory"],"hidden":[]}"#
        let layout = HomeLayoutConfiguration(storage: json)
        #expect(layout.order == [
            .continueReading, .readingStats, .readingCalendar, .readingActivity,
            .pinned, .downloads, .wantToRead, .recentlyUpdated, .recentHistory,
        ])
        #expect(layout.isVisible(.readingStats))
        #expect(!layout.isVisible(.readingCalendar))
        #expect(!layout.isVisible(.readingActivity))
    }

    @Test func calendarAndActivityJoinABuild185LayoutSwitchedOff() {
        // Saved by build 185: Reading Stats moved first, Downloads hidden.
        let json = #"{"order":["readingStats","pinned","continueReading","downloads","wantToRead","recentlyUpdated","recentHistory"],"hidden":["downloads"]}"#
        var layout = HomeLayoutConfiguration(storage: json)
        #expect(layout.order.prefix(4) == [.readingStats, .readingCalendar, .readingActivity, .pinned])
        #expect(layout.visibleSections == [.readingStats, .pinned, .continueReading, .wantToRead, .recentlyUpdated, .recentHistory])
        // Once added in the editor they stay added.
        layout.setVisible(true, .readingActivity)
        #expect(HomeLayoutConfiguration(storage: layout.storage).isVisible(.readingActivity))
    }

    @Test func dragTargetsTheNearestSlot() {
        #expect(HomeLayoutDragPolicy.targetIndex(offset: 0, slotHeight: 70, count: 7) == 0)
        #expect(HomeLayoutDragPolicy.targetIndex(offset: 34, slotHeight: 70, count: 7) == 0)
        #expect(HomeLayoutDragPolicy.targetIndex(offset: 36, slotHeight: 70, count: 7) == 1)
        #expect(HomeLayoutDragPolicy.targetIndex(offset: -50, slotHeight: 70, count: 7) == 0)
        #expect(HomeLayoutDragPolicy.targetIndex(offset: 10_000, slotHeight: 70, count: 7) == 6)
        #expect(HomeLayoutDragPolicy.targetIndex(offset: 10, slotHeight: 0, count: 7) == 0)
    }

    @Test func weekBarsScaleToTheGoalOrTallestDay() {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        func bar(_ pages: Int) -> HomeWeekBar {
            HomeWeekBar(date: day.addingTimeInterval(Double(pages)), pages: pages, isToday: false, isFuture: false, initial: "M")
        }
        #expect(HomeWeekBars.fractions([bar(0), bar(50), bar(100)], goal: 0) == [0, 0.5, 1])
        #expect(HomeWeekBars.fractions([bar(50)], goal: 200) == [0.25])
        #expect(HomeWeekBars.fractions([bar(1)], goal: 1000) == [0.08])
    }
}
