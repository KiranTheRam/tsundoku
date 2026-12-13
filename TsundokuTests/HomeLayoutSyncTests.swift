import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct HomeLayoutSyncTests {
    private let early = Date(timeIntervalSince1970: 1_800_000_000)
    private var late: Date { early.addingTimeInterval(60) }

    @Test func newestLayoutWinsAndAnUneditedDeviceNeverPublishes() {
        let local = HomeLayoutSyncPolicy.Snapshot(storage: "a", modifiedAt: early)
        let cloud = HomeLayoutSyncPolicy.Snapshot(storage: "b", modifiedAt: late)
        #expect(HomeLayoutSyncPolicy.resolve(local: nil, cloud: nil) == .none)
        #expect(HomeLayoutSyncPolicy.resolve(local: nil, cloud: cloud) == .adopt(cloud))
        #expect(HomeLayoutSyncPolicy.resolve(local: local, cloud: nil) == .publish(local))
        #expect(HomeLayoutSyncPolicy.resolve(local: local, cloud: cloud) == .adopt(cloud))
        let newer = HomeLayoutSyncPolicy.Snapshot(storage: "c", modifiedAt: late.addingTimeInterval(1))
        #expect(HomeLayoutSyncPolicy.resolve(local: newer, cloud: cloud) == .publish(newer))
        #expect(HomeLayoutSyncPolicy.resolve(local: cloud, cloud: cloud) == .none)
    }

    @MainActor
    @Test func layoutMovesBetweenDevicesOnlyWhileSyncIsOn() throws {
        let cloud = HomeLayoutTestCloud()
        let phoneSuite = "HomeLayoutPhone.\(UUID())", padSuite = "HomeLayoutPad.\(UUID())"
        let phoneDefaults = try #require(UserDefaults(suiteName: phoneSuite))
        let padDefaults = try #require(UserDefaults(suiteName: padSuite))
        defer {
            phoneDefaults.removePersistentDomain(forName: phoneSuite)
            padDefaults.removePersistentDomain(forName: padSuite)
        }
        let phone = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                             defaults: phoneDefaults, readerSettingsCloud: cloud)
        let pad = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                           defaults: padDefaults, readerSettingsCloud: cloud)
        #expect(phone.syncsHomeLayout)

        // An unedited device publishes nothing.
        pad.refreshHomeLayout()
        #expect(cloud.values[HomeLayoutSyncPolicy.cloudKey] == nil)

        var layout = HomeLayoutConfiguration.default
        layout.move(.readingStats, to: 0)
        phone.saveHomeLayout(layout.storage)
        pad.refreshHomeLayout()
        #expect(padDefaults.string(forKey: HomeLayoutConfiguration.storageKey) == layout.storage)

        // With sync off on the iPad, its edits stay there and it ignores the phone's.
        pad.setHomeLayoutSync(false)
        pad.saveHomeLayout(HomeLayoutConfiguration.default.storage)
        layout.setVisible(false, .readingStats)
        phone.saveHomeLayout(layout.storage)
        pad.refreshHomeLayout()
        #expect(padDefaults.string(forKey: HomeLayoutConfiguration.storageKey) == HomeLayoutConfiguration.default.storage)

        // Turning it back on adopts the newer change, the phone's.
        pad.setHomeLayoutSync(true)
        #expect(padDefaults.string(forKey: HomeLayoutConfiguration.storageKey) == layout.storage)
    }
}

private final class HomeLayoutTestCloud: ReaderSettingsCloudStoring {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    func synchronize() -> Bool { true }
}
