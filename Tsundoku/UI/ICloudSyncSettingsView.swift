import SwiftData
import SwiftUI

/// The one-line iCloud status shown on the Settings row and the iCloud Sync
/// page's status card. Account problems come first, then stuck reading
/// progress, then setup still arriving, then the normal state.
struct ICloudSyncSummary: Equatable {
    enum Tone: Equatable {
        case ok
        case working
        case warning
    }

    let title: String
    let tone: Tone
    /// When this device last synced with iCloud, for the normal state.
    let lastSyncedAt: Date?
    let isOn: Bool

    init(
        cloud: AppState.CloudSyncStatus,
        setup: AppState.SetupSyncStatus,
        problemCount: Int,
        isOn: Bool,
        lastSyncedAt: Date?
    ) {
        let state = Self.state(cloud: cloud, setup: setup, problemCount: problemCount)
        title = state.title
        tone = state.tone
        self.isOn = isOn
        self.lastSyncedAt = state.tone == .ok ? lastSyncedAt : nil
    }

    private static func state(
        cloud: AppState.CloudSyncStatus, setup: AppState.SetupSyncStatus, problemCount: Int
    ) -> (title: String, tone: Tone) {
        switch cloud {
        case .noAccount: return ("Sign in to iCloud", .warning)
        case .restricted, .failed: return ("iCloud unavailable", .warning)
        case .temporarilyUnavailable: return ("iCloud temporarily unavailable", .warning)
        case .checking: return ("Checking iCloud…", .working)
        case .available: break
        }
        if problemCount > 0 {
            return (problemCount == 1 ? "1 sync problem" : "\(problemCount) sync problems", .warning)
        }
        if setup == .checking || setup == .waitingForCredentials { return ("Syncing…", .working) }
        return ("iCloud available", .ok)
    }

    /// The Settings row's subtitle, such as "Synced 2 minutes ago".
    /// Statistics and setup always sync, so the time shows even with every
    /// optional switch off.
    func rowSubtitle(relativeTo now: Date = .now) -> String {
        guard tone == .ok else { return title }
        guard let lastSyncedAt else { return "On" }
        return "Synced \(Self.relative(lastSyncedAt, now: now))"
    }

    /// The status card's second line, such as "Last synced 2 minutes ago".
    func cardDetail(relativeTo now: Date = .now) -> String? {
        guard tone == .ok, let lastSyncedAt else { return nil }
        return "Last synced \(Self.relative(lastSyncedAt, now: now))"
    }

    private static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    /// Pending progress writes that failed, ignoring servers that were removed.
    static func problemCount(_ pending: [PendingProgressRecord], retiredServerIDs: Set<String>) -> Int {
        pending.count { $0.lastError != nil && !retiredServerIDs.contains($0.serverID) }
    }
}

extension AppState {
    var iCloudSyncIsOn: Bool { syncsReaderSettings || syncsAppAppearance || syncsCatalogSelection || syncsHomeLayout }

    /// The last Sync Now or automatic check, or reader settings moving
    /// between devices, whichever is newest.
    var iCloudLastSyncedAt: Date? {
        let reader = syncsReaderSettings ? [readerSettingsLastSentAt, readerSettingsLastReceivedAt] : []
        return (reader + [lastCloudSyncAt]).compactMap { $0 }.max()
    }

    func iCloudSyncSummary(problemCount: Int) -> ICloudSyncSummary {
        ICloudSyncSummary(
            cloud: cloudSyncStatus,
            setup: setupSyncStatus,
            problemCount: problemCount,
            isOn: iCloudSyncIsOn,
            lastSyncedAt: iCloudLastSyncedAt
        )
    }
}

extension ICloudSyncSummary.Tone {
    var color: Color {
        switch self {
        case .ok: .green
        case .working: .secondary
        case .warning: .orange
        }
    }

    var systemImage: String {
        switch self {
        case .ok: "checkmark.icloud"
        case .working: "arrow.triangle.2.circlepath.icloud"
        case .warning: "exclamationmark.icloud"
        }
    }
}

/// The Settings row that opens the iCloud Sync page.
struct ICloudSyncSettingsRow: View {
    @Environment(AppState.self) private var appState
    @Query private var pending: [PendingProgressRecord]

    var body: some View {
        let summary = appState.iCloudSyncSummary(
            problemCount: ICloudSyncSummary.problemCount(pending, retiredServerIDs: appState.retiredServerIDs)
        )
        NavigationLink {
            ICloudSyncSettingsView()
        } label: {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iCloud Sync")
                        Text(summary.rowSubtitle(relativeTo: context.date))
                            .font(.caption)
                            .foregroundStyle(summary.tone == .warning ? Color.orange : Color.secondary)
                    }
                } icon: {
                    Image(systemName: "icloud")
                }
            }
        }
        .accessibilityIdentifier("settings.iCloudSync")
    }
}

struct ICloudSyncSettingsView: View {
    @Environment(AppState.self) private var appState
    @Query private var pending: [PendingProgressRecord]
    @State private var details: ReaderSettingsSyncStatus?
    @State private var confirmsSendReaderSettings = false
    @State private var confirmsErase = false
    @State private var isErasing = false
    @State private var eraseResult: EraseResult?

    private struct EraseResult: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private var problemCount: Int {
        ICloudSyncSummary.problemCount(pending, retiredServerIDs: appState.retiredServerIDs)
    }

    var body: some View {
        List {
            statusSection
            togglesSection
            if problemCount > 0 { problemsSection }
            troubleshootingSection
        }
        .themedScrollContent()
        .navigationTitle("iCloud Sync")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .pullToRefresh { await refresh() }
        .onChange(of: appState.readerSettingsRevision) { _, _ in reloadDetails() }
        .confirmationDialog(
            "Send this device’s reader settings to all your devices?",
            isPresented: $confirmsSendReaderSettings,
            titleVisibility: .visible
        ) {
            Button("Send Reader Settings") {
                appState.publishReaderSettingsFromThisDevice()
                reloadDetails()
            }
        } message: {
            Text("Other devices with Reader Settings sync turned on replace their reader settings with this device’s.")
        }
        .confirmationDialog(
            "Erase synchronized setup everywhere?",
            isPresented: $confirmsErase,
            titleVisibility: .visible
        ) {
            Button("Erase Everywhere", role: .destructive, action: erase)
        } message: {
            Text("Servers, tracker connections, OAuth configuration, and series links will be removed from iCloud and iCloud Keychain for every device. Reading history and bookmarks are not removed.")
        }
        .alert(item: $eraseResult) { result in
            Alert(title: Text(result.title), message: Text(result.message), dismissButton: .default(Text("OK")))
        }
    }

    private var statusSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let summary = appState.iCloudSyncSummary(problemCount: problemCount)
                HStack(spacing: 14) {
                    Image(systemName: summary.tone.systemImage)
                        .font(.title2)
                        .foregroundStyle(summary.tone.color)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.title).font(.headline)
                        if let detail = summary.cardDetail(relativeTo: context.date) {
                            Text(detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("iCloudSync.status")
            }
            Button {
                Task {
                    await appState.requestCloudSync()
                    reloadDetails()
                }
            } label: {
                HStack {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath.icloud")
                    Spacer()
                    if appState.requestingCloudSync { ProgressView() }
                }
            }
            .disabled(appState.requestingCloudSync || isErasing)
            .accessibilityIdentifier("iCloudSync.syncNow")
            if let message = appState.cloudSyncMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text("Reading statistics and setup sync automatically. Sync Now also syncs the options turned on below, and finishes even if you leave this page.")
        }
        .themedListRow()
    }

    private var togglesSection: some View {
        Section {
            syncToggle(
                "Reader Settings",
                detail: "Defaults, presets and per-series settings",
                isOn: Binding(get: { appState.syncsReaderSettings }, set: { appState.setReaderSettingsSync($0) }),
                identifier: "settings.syncReaderSettings"
            )
            syncToggle(
                "Appearance",
                detail: "Theme and Light/Dark mode",
                isOn: Binding(get: { appState.syncsAppAppearance }, set: { appState.setAppAppearanceSync($0) }),
                identifier: "settings.syncAppearance"
            )
            syncToggle(
                "Home Layout",
                detail: "Which Home sections show, and their order",
                isOn: Binding(get: { appState.syncsHomeLayout }, set: { appState.setHomeLayoutSync($0) }),
                identifier: "settings.syncHomeLayout"
            )
            syncToggle(
                "Enabled Servers",
                detail: "Which servers appear in Home, Library and Search",
                isOn: Binding(get: { appState.syncsCatalogSelection }, set: { appState.setCatalogSelectionSync($0) }),
                identifier: "settings.syncEnabledServers"
            )
        } header: {
            Text("Sync on This Device")
        } footer: {
            Text("Turn an option on for each device that should share it. Your Kavita server keeps your reading progress, not iCloud.")
        }
        .themedListRow()
    }

    private func syncToggle(
        _ title: String, detail: String, isOn: Binding<Bool>, identifier: String
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private var problemsSection: some View {
        Section("Reading Progress") {
            NavigationLink { SyncProblemsView() } label: {
                LabeledContent("Sync problems", value: "\(problemCount)")
                    .foregroundStyle(.orange)
            }
            .accessibilityIdentifier("settings.syncProblems")
        }
        .themedListRow()
    }

    private var troubleshootingSection: some View {
        Section {
            Button("Send This Device’s Reader Settings to All Devices", systemImage: "icloud.and.arrow.up") {
                confirmsSendReaderSettings = true
            }
            .disabled(!appState.syncsReaderSettings)
            .accessibilityIdentifier("iCloudSync.sendReaderSettings")

            Button("Erase Synced Setup Everywhere", systemImage: "icloud.slash", role: .destructive) {
                confirmsErase = true
            }
            .disabled(isErasing || appState.requestingCloudSync)
            .accessibilityIdentifier("settings.eraseSyncedSetup")

            if isErasing {
                HStack {
                    ProgressView()
                    Text("Erasing…")
                }
            }

            DisclosureGroup("Sync Details") {
                detailRows.font(.footnote)
            }
            .accessibilityIdentifier("iCloudSync.details")
        } header: {
            Text("Troubleshooting")
        } footer: {
            Text("Use Send when another device keeps older reader settings. Erasing removes servers and tracker setup from every device, so try Reset This Device first.")
        }
        .themedListRow()
    }

    @ViewBuilder private var detailRows: some View {
        if let details {
            detailEntry("This device", details.thisDevice, missing: "None")
            detailEntry("iCloud key-value", details.keyValueStore, missing: keyValueMissingText(details))
            detailEntry("iCloud records", details.cloudKit, missing: "Not received")
            LabeledContent("Last sent", value: dateText(details.lastSentAt))
            LabeledContent("Last received", value: dateText(details.lastReceivedAt))
            LabeledContent("iCloud metadata", value: cloudStatusTitle)
            LabeledContent("Setup", value: setupStatusTitle)
        }
    }

    private func detailEntry(_ title: String, _ entry: ReaderSettingsSyncStatus.Entry?, missing: String) -> some View {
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

    private func keyValueMissingText(_ status: ReaderSettingsSyncStatus) -> String {
        if !status.keyValueStoreAvailable { return "Unavailable" }
        if !status.keyValueStoreReadable { return "Unreadable" }
        return status.keyValueStoreHasData ? "No default saved" : "Nothing received"
    }

    private var cloudStatusTitle: String {
        switch appState.cloudSyncStatus {
        case .checking: "Checking…"
        case .available: "Available"
        case .noAccount: "No account"
        case .restricted: "Restricted"
        case .temporarilyUnavailable: "Temporarily unavailable"
        case .failed: "Unavailable"
        }
    }

    private var setupStatusTitle: String {
        switch appState.setupSyncStatus {
        case .checking: "Checking…"
        case .waitingForCredentials: "Waiting for Keychain"
        case .ready: "Up to date"
        case .noSetupFound: "No setup found"
        }
    }

    private func dateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? "Never"
    }

    private func refresh() async {
        appState.resumeReaderSettingsSync()
        reloadDetails()
        await appState.refreshCloudSyncStatus()
    }

    private func reloadDetails() {
        details = appState.readerSettingsSyncStatus()
    }

    private func erase() {
        isErasing = true
        Task {
            defer { isErasing = false }
            do {
                try await appState.eraseSyncedSetupEverywhere()
                eraseResult = EraseResult(
                    title: "Synchronized Setup Erased",
                    message: "Server and tracker setup was removed from iCloud and this device was reset. Other devices will update when they next synchronize."
                )
            } catch {
                eraseResult = EraseResult(title: "Erase Failed", message: error.localizedDescription)
            }
        }
    }
}
