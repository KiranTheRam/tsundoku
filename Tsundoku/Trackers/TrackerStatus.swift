import Foundation

enum TrackerConnectionPrimaryAction: String, Equatable, Sendable {
    case connect
    case reconnect
    case retry
    case manage
    case none
}

struct TrackerConnectionPresentation: Equatable, Sendable {
    let status: String
    let detail: String?
    let accountName: String?
    let lastSuccessfulCheck: Date?
    let primaryAction: TrackerConnectionPrimaryAction
    let symbol: String

    static func make(service: TrackerService, state: TrackerConnectionState) -> Self {
        switch state {
        case .notConfigured:
            Self(
                status: "Unavailable in this build",
                detail: "Add a public Client ID under Advanced to connect.",
                accountName: nil,
                lastSuccessfulCheck: nil,
                primaryAction: .none,
                symbol: "exclamationmark.triangle"
            )
        case .signedOut:
            Self(
                status: "Signed out",
                detail: nil,
                accountName: nil,
                lastSuccessfulCheck: nil,
                primaryAction: .connect,
                symbol: "person.crop.circle.badge.plus"
            )
        case .checking(let identity):
            Self(
                status: "Checking connection…",
                detail: "Verifying \(service.title) without changing saved links.",
                accountName: identity?.name,
                lastSuccessfulCheck: nil,
                primaryAction: .none,
                symbol: "arrow.trianglehead.2.clockwise.rotate.90"
            )
        case .connecting:
            Self(
                status: "Connecting…",
                detail: "Waiting for \(service.title) authorization.",
                accountName: nil,
                lastSuccessfulCheck: nil,
                primaryAction: .none,
                symbol: "person.crop.circle.badge.clock"
            )
        case .connected(let session):
            Self(
                status: "Connected",
                detail: nil,
                accountName: session.identity.name,
                lastSuccessfulCheck: session.verifiedAt,
                primaryAction: .manage,
                symbol: "checkmark.circle.fill"
            )
        case .reconnectRequired(let identity, let reason):
            Self(
                status: "Reconnect required",
                detail: friendlyReason(reason, fallback: "Reconnect \(service.title) to resume syncing."),
                accountName: identity?.name,
                lastSuccessfulCheck: nil,
                primaryAction: .reconnect,
                symbol: "person.crop.circle.badge.exclamationmark"
            )
        case .temporarilyUnavailable(let identity, _):
            Self(
                status: "Temporarily unavailable",
                detail: "\(service.title) is temporarily unavailable. Content-server progress is safe and tracker updates will retry.",
                accountName: identity?.name,
                lastSuccessfulCheck: nil,
                primaryAction: .retry,
                symbol: "wifi.exclamationmark"
            )
        case .rateLimited(let identity, let retryAt):
            Self(
                status: "Rate limited",
                detail: "\(service.title) paused requests until \(retryAt.formatted(date: .omitted, time: .shortened)). Content-server progress is safe.",
                accountName: identity?.name,
                lastSuccessfulCheck: nil,
                primaryAction: .retry,
                symbol: "clock.badge.exclamationmark"
            )
        }
    }

    private static func friendlyReason(_ reason: String, fallback: String) -> String {
        let normalized = reason.lowercased()
        if normalized.contains("expired") || normalized.contains("revoked")
            || normalized.contains("authorization") || normalized.contains("account") {
            return fallback
        }
        return fallback
    }
}

enum TrackerSeriesLinkStatusKind: String, Equatable, Sendable {
    case notLinked
    case healthy
    case pendingSync
    case needsReview
    case reconnectRequired
    case failed
}

struct TrackerSeriesLinkStatus: Equatable, Sendable {
    let kind: TrackerSeriesLinkStatusKind
    let title: String
    let value: String
    let symbol: String
    let recoveryService: TrackerService?

    var accessibilityLabel: String { "Tracker links" }
    var accessibilityValue: String { value }

    static let notLinked = Self(
        kind: .notLinked,
        title: "Not linked",
        value: "No tracker links",
        symbol: "link.badge.plus",
        recoveryService: nil
    )
}

struct TrackerPendingUpdateSummary: Identifiable, Hashable, Sendable {
    let id: String
    let service: TrackerService
    let title: String
    let detail: String
    let serverID: String?
    let seriesID: String?
    let canOpenSeries: Bool
    let canRetry: Bool
    let needsReconnect: Bool
    let diagnostics: String
    let series: Series?
}

struct TrackerLinkDetail: Identifiable, Hashable, Sendable {
    var id: TrackerService { service }
    let service: TrackerService
    let mediaTitle: String
    let mediaID: Int
    let ruleDescription: String
    let stateDescription: String
}

struct TrackerServiceCounts: Equatable, Sendable {
    let linked: Int
    let pending: Int
    let review: Int
}

struct TrackerSyncNotice: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case succeeded
        case failed
    }

    let id = UUID()
    let state: State
    let title: String
    let detail: String
}

enum TrackerProgressRuleDescription {
    static func describe(_ rule: TrackerProgressRule) -> String {
        switch rule {
        case .chaptersFromBookNumber(let offset):
            offsetDescription("Chapters from item numbers", offset: offset)
        case .chaptersFromCompletedItemCount(let offset):
            offsetDescription("Chapters from completed items", offset: offset)
        case .volumesFromBookNumber(let offset):
            offsetDescription("Volumes from item numbers", offset: offset)
        case .volumesFromCompletedItemCount(let offset):
            offsetDescription("Volumes from completed items", offset: offset)
        case .automatic:
            "Automatic chapter/volume mapping"
        case .manualPerItem:
            "Custom chapter/volume mapping"
        case .disabled:
            "Progress sync disabled"
        case .legacyBookNumber, .legacyCompletedBookCount, .legacyManualPerBook:
            "Older rule needs review"
        }
    }

    private static func offsetDescription(_ value: String, offset: Int) -> String {
        guard offset != 0 else { return value }
        return "\(value) · offset \(offset.formatted(.number.sign(strategy: .always())))"
    }
}
