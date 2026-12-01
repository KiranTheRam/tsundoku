import SwiftUI

struct ProgressSyncToast: View {
    @Environment(AppState.self) private var appState
    let notice: ProgressSyncNotice

    var body: some View {
        HStack(spacing: 10) {
            symbol
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .floatingSurface(
            cornerRadius: 999,
            showsShadow: appState.appAppearanceSettings.theme.showsProgressToastShadow
        )
        .overlay { Capsule().stroke(borderColor, lineWidth: 1) }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("progress.syncToast")
    }

    @ViewBuilder private var symbol: some View {
        switch notice.state {
        case .syncing:
            ProgressView().controlSize(.small)
        case .succeeded, .savedOnDevice, .keptServerPosition, .positionUnchanged:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .saveFailed, .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private var title: String {
        switch notice.state {
        case .syncing:
            switch notice.operation {
            case .progress: "Saving reading progress…"
            case .markRead: "Marking as read…"
            case .markUnread: "Marking as unread…"
            }
        case .succeeded:
            switch notice.operation {
            case .progress: "Progress saved to \(notice.providerName)"
            case .markRead: "Marked read in \(notice.providerName)"
            case .markUnread: "Marked unread in \(notice.providerName)"
            }
        case .savedOnDevice:
            "Progress saved on this device"
        case .keptServerPosition:
            "Kept progress from \(notice.providerName)"
        case .positionUnchanged:
            "Reading position unchanged"
        case .saveFailed:
            "Couldn't save reading progress"
        case .failed:
            switch notice.operation {
            case .progress: "Couldn't sync reading progress"
            case .markRead: "Couldn't mark as read"
            case .markUnread: "Couldn't mark as unread"
            }
        }
    }

    private var detail: String {
        let subject: String
        switch notice.operation {
        case .progress(let page): subject = "Page \(page)"
        case .markRead(let title), .markUnread(let title): subject = title
        }
        switch notice.state {
        case .syncing, .succeeded, .savedOnDevice, .keptServerPosition, .positionUnchanged: return subject
        case .saveFailed(let message), .failed(let message): return "\(subject) · \(message)"
        }
    }

    private var isFailure: Bool {
        switch notice.state {
        case .saveFailed, .failed: true
        default: false
        }
    }

    private var foregroundColor: Color { isFailure ? .red : .primary }
    private var borderColor: Color { isFailure ? .red.opacity(0.35) : .primary.opacity(0.1) }
}

struct TrackerSyncToast: View {
    @Environment(AppState.self) private var appState
    let notice: TrackerSyncNotice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.state == .succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(notice.state == .succeeded ? Color.green : Color.red)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.subheadline.weight(.semibold))
                Text(notice.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .floatingSurface(
            cornerRadius: 22,
            showsShadow: appState.appAppearanceSettings.theme.showsProgressToastShadow
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(notice.state == .succeeded ? Color.primary.opacity(0.1) : Color.red.opacity(0.35), lineWidth: 1)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tracker.syncToast")
    }
}

/// Which haptic, if any, a sync notice should fire. Only manual Mark
/// Read/Unread outcomes give feedback; automatic progress saves (including the
/// reader-exit toast) and in-flight states stay silent.
enum ManualSyncFeedback: Equatable {
    case success
    case error

    static func forNotice(operation: ProgressSyncNotice.Operation, state: ProgressSyncNotice.State) -> ManualSyncFeedback? {
        switch operation {
        case .progress:
            return nil
        case .markRead, .markUnread:
            switch state {
            case .syncing, .savedOnDevice, .keptServerPosition, .positionUnchanged: return nil
            case .succeeded: return .success
            case .saveFailed, .failed: return .error
            }
        }
    }
}
