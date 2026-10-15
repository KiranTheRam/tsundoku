import SwiftUI

/// Lives inside each tab's navigation stack, above its native tab bar. Reading
/// activity is observed only here, so progress does not invalidate the app shell.
struct TrackerResolutionProgressInset: ViewModifier {
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            TrackerResolutionProgressView()
        }
    }
}

struct TrackerResolutionProgressView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if appState.presentedReader == nil, let activity = appState.trackers.resolutionActivity {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { spinner(activity); Text(dynamicTypeSize.isAccessibilitySize ? "Trackers" : "Resolving trackers"); count(activity) }
                VStack(spacing: 4) {
                    Text("Resolving trackers")
                    HStack(spacing: 8) { spinner(activity); count(activity) }
                }
            }
            .font(.caption)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resolving trackers")
            .accessibilityValue(activity.total == 0 ? "Preparing" : "\(activity.processed) of \(activity.total) series")
            .accessibilityIdentifier("tracker.globalResolutionProgress")
        }
    }

    @ViewBuilder private func spinner(_ activity: TrackerResolutionActivity) -> some View {
        if activity.total == 0 { ProgressView().controlSize(.small) }
        else {
            ProgressView(value: Double(activity.processed), total: Double(max(1, activity.total)))
                .progressViewStyle(.circular).controlSize(.small)
        }
    }

    @ViewBuilder private func count(_ activity: TrackerResolutionActivity) -> some View {
        if activity.total == 0 { Text("Preparing…").foregroundStyle(.secondary) }
        else { Text("\(activity.processed)/\(activity.total)").monospacedDigit().foregroundStyle(.secondary) }
    }
}

struct TrackerResolutionActivitySection: View {
    @Environment(AppState.self) private var appState
    var body: some View {
        if let activity = appState.trackers.resolutionActivity {
            Section {
                HStack {
                    ProgressView()
                    Text(activity.total == 0 ? "Preparing…" : "Resolving \(activity.processed) of \(activity.total)…")
                }
                Text(activity.title).font(.caption).foregroundStyle(.secondary)
                if activity.total > 0 {
                    ProgressView(value: Double(activity.processed), total: Double(activity.total))
                }
            }
            .accessibilityIdentifier("tracker.resolutionActivity")
        }
    }
}
