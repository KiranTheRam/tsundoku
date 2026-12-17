import Foundation

/// Settings > iCloud Sync > Home Layout: the Home sections' order and
/// visibility (`HomeLayoutConfiguration.storage`) shared through the iCloud
/// key-value store. The newest change wins. A device that never edited its
/// layout has no change time, so it adopts the shared layout and never
/// publishes the default over one.
enum HomeLayoutSyncPolicy {
    static let cloudKey = "homeLayout.v1"

    struct Snapshot: Codable, Equatable {
        /// `HomeLayoutConfiguration.storage`; empty means the default layout.
        var storage: String
        var modifiedAt: Date
    }

    enum Action: Equatable {
        case none
        /// Replace this device's layout with the shared one.
        case adopt(Snapshot)
        /// Send this device's layout to the other devices.
        case publish(Snapshot)
    }

    static func resolve(local: Snapshot?, cloud: Snapshot?) -> Action {
        switch (local, cloud) {
        case (nil, nil):
            return .none
        case (let local?, nil):
            return .publish(local)
        case (nil, let cloud?):
            return .adopt(cloud)
        case (let local?, let cloud?):
            if cloud.modifiedAt > local.modifiedAt {
                return cloud.storage == local.storage ? .none : .adopt(cloud)
            }
            if local.modifiedAt > cloud.modifiedAt { return .publish(local) }
            return .none
        }
    }

    static func decode(_ data: Data?) -> Snapshot? {
        data.flatMap { try? PropertyListDecoder().decode(Snapshot.self, from: $0) }
    }

    static func encode(_ snapshot: Snapshot) -> Data? {
        try? PropertyListEncoder().encode(snapshot)
    }
}
