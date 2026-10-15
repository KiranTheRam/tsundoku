import SwiftUI

struct TrackerResolutionSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let scope: TrackerResolutionScope
    @State private var rememberExclusions = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Use plausible matches. Skip uncertain files. Pause tracker sync when progress conflicts.")
                    Text("Your reading progress stays unchanged. Skipped choices can be reviewed later.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    if appState.trackers.pendingResolutionScope == scope {
                        Text("Continue the remaining batch using your original choices.")
                    } else {
                        Toggle("Skip future unrecognized files", isOn: $rememberExclusions)
                            .accessibilityIdentifier("tracker.rememberExclusions")
                    }
                } footer: {
                    Text("Remember this choice for the series handled in this run. Saved manual file mappings are preserved.")
                }
            }
            .themedScrollContent()
            .navigationTitle("Resolve tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appState.trackers.pendingResolutionScope == scope ? "Resume" : "Resolve") {
                        let engine = appState.trackers
                        let remember = rememberExclusions
                        Task { await engine.resolveAttention(scope: scope, rememberExclusions: remember) }
                        dismiss()
                    }
                    .disabled(appState.trackers.isResolvingAttention)
                    .accessibilityIdentifier("tracker.confirmResolution")
                }
            }
        }
        .presentationDetents([.large])
    }
}
