import Foundation
import Testing
@testable import Tsundoku

struct ICloudSyncSummaryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func summary(
        cloud: AppState.CloudSyncStatus = .available,
        setup: AppState.SetupSyncStatus = .ready,
        problems: Int = 0,
        isOn: Bool = true,
        lastSyncedAt: Date? = nil
    ) -> ICloudSyncSummary {
        ICloudSyncSummary(cloud: cloud, setup: setup, problemCount: problems, isOn: isOn, lastSyncedAt: lastSyncedAt)
    }

    @Test func healthyStateShowsWhenThisDeviceLastSynced() {
        let value = summary(lastSyncedAt: now.addingTimeInterval(-30))
        #expect(value.title == "iCloud available")
        #expect(value.tone == .ok)
        #expect(value.rowSubtitle(relativeTo: now) == "Synced just now")
        #expect(value.cardDetail(relativeTo: now) == "Last synced just now")
        #expect(summary().rowSubtitle(relativeTo: now) == "On")
        #expect(summary().cardDetail(relativeTo: now) == nil)
    }

    @Test func statisticsAndSetupStillSyncWithEveryOptionOff() {
        let value = summary(isOn: false, lastSyncedAt: now)
        #expect(value.rowSubtitle(relativeTo: now) == "Synced just now")
        #expect(value.cardDetail(relativeTo: now) == "Last synced just now")
    }

    @Test func accountProblemsComeBeforeEverythingElse() {
        let value = summary(cloud: .noAccount, setup: .waitingForCredentials, problems: 3, lastSyncedAt: now)
        #expect(value.title == "Sign in to iCloud")
        #expect(value.tone == .warning)
        #expect(value.rowSubtitle(relativeTo: now) == "Sign in to iCloud")
        #expect(value.cardDetail(relativeTo: now) == nil)
        #expect(value.lastSyncedAt == nil)
        #expect(summary(cloud: .failed("x")).title == "iCloud unavailable")
        #expect(summary(cloud: .restricted).title == "iCloud unavailable")
        #expect(summary(cloud: .checking).tone == .working)
    }

    @Test func stuckProgressThenArrivingSetup() {
        #expect(summary(setup: .checking, problems: 1).title == "1 sync problem")
        #expect(summary(problems: 2).rowSubtitle(relativeTo: now) == "2 sync problems")
        #expect(summary(setup: .waitingForCredentials).title == "Syncing…")
        #expect(summary(setup: .noSetupFound).title == "iCloud available")
    }
}
