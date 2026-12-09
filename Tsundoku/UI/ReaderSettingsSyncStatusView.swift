import SwiftUI

/// Shows what this device, iCloud key-value storage and CloudKit each hold for
/// the Manga & Comics default, so a mismatch between devices can be traced.
struct ReaderSettingsSyncStatusView: View {
    @Environment(AppState.self) private var appState
    @State private var status: ReaderSettingsSyncStatus?
    @State private var confirmsPublish = false

    var body: some View {
        List {
            if let status {
                Section {
                    entryRow("This device", status.thisDevice)
                    entryRow("iCloud key-value", status.keyValueStore, missing: keyValueMissingText(status))
                    entryRow("iCloud records", status.cloudKit, missing: "Not received")
                } header: {
                    Text("Manga & Comics Default")
                } footer: {
                    Text("“Guessed” means the app picked the mode from a book rather than from a saved choice. The newest saved choice wins on every device.")
                }
                .themedListRow()

                Section("Activity") {
                    LabeledContent("Last sent", value: dateText(status.lastSentAt))
                    LabeledContent("Last received", value: dateText(status.lastReceivedAt))
                    LabeledContent("Settings on this device", value: "\(status.settingsCount)")
                }
                .themedListRow()
            }

            Section {
                Button("Check Again", systemImage: "arrow.clockwise") {
                    appState.resumeReaderSettingsSync()
                    reload()
                }
                Button("Use This Device’s Settings Everywhere", systemImage: "icloud.and.arrow.up") {
                    confirmsPublish = true
                }
                .disabled(!appState.syncsReaderSettings)
            } footer: {
                Text("Makes this device’s reader settings the newest copy, so other devices with Reader Settings sync turned on adopt them.")
            }
            .themedListRow()
        }
        .navigationTitle("Reader Settings Sync")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Use this device’s reader settings on all your devices?",
            isPresented: $confirmsPublish,
            titleVisibility: .visible
        ) {
            Button("Use This Device’s Settings") {
                appState.publishReaderSettingsFromThisDevice()
                reload()
            }
        }
        .onAppear(perform: reload)
        .onChange(of: appState.readerSettingsRevision) { _, _ in reload() }
        .refreshable {
            appState.resumeReaderSettingsSync()
            reload()
        }
    }

    private func reload() {
        status = appState.readerSettingsSyncStatus()
    }

    private func keyValueMissingText(_ status: ReaderSettingsSyncStatus) -> String {
        if !status.keyValueStoreAvailable { return "Unavailable" }
        if !status.keyValueStoreReadable { return "Unreadable" }
        return status.keyValueStoreHasData ? "No default saved" : "Nothing received"
    }

    private func entryRow(
        _ title: String,
        _ entry: ReaderSettingsSyncStatus.Entry?,
        missing: String = "None"
    ) -> some View {
        LabeledContent(title) {
            if let entry {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(entry.mode?.title ?? "Unknown")
                    Text(entry.savedAt.map { "Saved \(dateText($0))" } ?? "Guessed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(missing)
            }
        }
    }

    private func dateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? "Never"
    }
}
