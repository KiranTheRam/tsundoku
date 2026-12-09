import SwiftData
import SwiftUI

struct SettingsView: View {
    private enum ResetScope {
        case device
        case synchronizedSetup

        var title: String {
            switch self {
            case .device: "Reset this device?"
            case .synchronizedSetup: "Erase synchronized setup everywhere?"
            }
        }

        var actionTitle: String {
            switch self {
            case .device: "Reset This Device"
            case .synchronizedSetup: "Erase Everywhere"
            }
        }

        var message: String {
            switch self {
            case .device:
                "Downloads, caches, pending work, and device preferences will be erased. Servers and tracker accounts stored in iCloud will restore automatically."
            case .synchronizedSetup:
                "Servers, tracker connections, OAuth configuration, and series links will be removed from iCloud and iCloud Keychain for every device. Reading history and bookmarks are not removed."
            }
        }
    }

    private struct ResetNotice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private static let allLibraries = "__all_libraries__"

    @Environment(AppState.self) private var appState
    @Query private var pending: [PendingProgressRecord]
    @State private var showsConnection = false
    @State private var removeCandidate: ServerProfile?
    @State private var renameCandidate: ServerProfile?
    @State private var serverName = ""
    @State private var renameError: String?
    @State private var libraries: [Library] = []
    @State private var libraryLoadError: String?
    @State private var isRefreshingArtwork = false
    @State private var resetCandidate: ResetScope?
    @State private var resetNotice: ResetNotice?
    @State private var isResetting = false
    @AppStorage("downloadsWiFiOnly") private var downloadsWiFiOnly = false
    @AppStorage(AppTabLayout.keepsTabBarExpandedKey) private var keepsTabBarExpanded = false

    // Split into sections and modifier groups so Xcode 26's type checker
    // (used on GitHub's runners) can handle the view in reasonable time.
    var body: some View {
        settingsWithRenameAlerts
        .confirmationDialog("Remove this server?", isPresented: showsRemoveDialog, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let profile = removeCandidate else { return }
                Task { try? await appState.remove(profile); removeCandidate = nil }
            }
            Button("Cancel", role: .cancel) { removeCandidate = nil }
        }
        .confirmationDialog(
            resetCandidate?.title ?? "Reset Tsundoku?",
            isPresented: showsResetDialog,
            titleVisibility: .visible
        ) {
            if let resetCandidate {
                Button(resetCandidate.actionTitle, role: .destructive) {
                    performReset(resetCandidate)
                }
            }
            Button("Cancel", role: .cancel) { resetCandidate = nil }
        } message: {
            Text(resetCandidate?.message ?? "")
        }
        .alert(item: $resetNotice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    private var settingsWithRenameAlerts: some View {
        settingsForm
        .alert("Rename Server", isPresented: showsRenameAlert) {
            TextField("Server name", text: $serverName)
                .textInputAutocapitalization(.words)
            Button("Save") {
                guard let id = renameCandidate?.id else { return }
                let name = serverName
                Task {
                    do { try await appState.renameServer(id, to: name) }
                    catch { renameError = error.localizedDescription }
                }
            }
            .disabled(serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn’t Rename Server", isPresented: showsRenameError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameError ?? "")
        }
    }

    private var settingsForm: some View {
        Form {
            appearanceSection
            readerDefaultsSection
            serversSection
            librarySection
            iCloudSyncSection
            synchronizationSection
            statisticsSection
            storageSection
            resetSection
            aboutSection
        }
        .themedScrollContent()
        .navigationTitle("Settings")
        .task(id: libraryTaskID) {
            async let librariesTask: Void = loadLibraries()
            async let cloudTask: Void = appState.refreshCloudSyncStatus()
            _ = await (librariesTask, cloudTask)
        }
        .sheet(isPresented: $showsConnection) { NavigationStack { ConnectionView() } }
    }

    private var showsRenameAlert: Binding<Bool> {
        Binding(get: { renameCandidate != nil }, set: { if !$0 { renameCandidate = nil } })
    }

    private var showsRenameError: Binding<Bool> {
        Binding(get: { renameError != nil }, set: { if !$0 { renameError = nil } })
    }

    private var showsRemoveDialog: Binding<Bool> {
        Binding(get: { removeCandidate != nil }, set: { if !$0 { removeCandidate = nil } })
    }

    private var showsResetDialog: Binding<Bool> {
        Binding(get: { resetCandidate != nil }, set: { if !$0 { resetCandidate = nil } })
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            AppThemePicker(selection: themeBinding)

            Picker("Appearance", selection: appearanceBinding) {
                ForEach(AppAppearanceMode.allCases) { appearance in
                    Text(appearance.title).tag(appearance)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.appearance")

            if !AppTabLayout.usesPadTabLayout(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom) {
                Toggle("Keep Tab Bar Expanded", isOn: $keepsTabBarExpanded)
                    .accessibilityHint("Stops the tab bar from shrinking while you scroll")
                    .accessibilityIdentifier("settings.keepTabBarExpanded")
            }
        }
        .themedListRow()
    }

    private var readerDefaultsSection: some View {
        Section {
            NavigationLink {
                ImageReaderDefaultsView()
            } label: {
                Label("Manga & Comics", systemImage: "book.pages")
            }
            NavigationLink {
                EPUBReaderDefaultsView()
            } label: {
                Label("EPUB Books", systemImage: "text.book.closed")
            }
            NavigationLink {
                ReaderRemoteControlsSettingsView()
            } label: {
                Label("Page Turn Controls", systemImage: "gamecontroller")
            }
            .accessibilityIdentifier("settings.pageTurnControls")
        } header: {
            Text("Reader Defaults")
        } footer: {
            Text("While reading, you can save changes for a series or update the defaults.")
        }
        .themedListRow()
    }

    private var serversSection: some View {
        Section {
            ForEach(appState.profiles) { profile in
                serverRow(profile)
            }
            Button("Add server", systemImage: "plus") { showsConnection = true }
        } header: {
            Text("Content Servers")
        } footer: {
            Text("Select the servers to include in Home, Library, Search, and Downloads.")
        }
        .themedListRow()
    }

    private var librarySection: some View {
        Section("Library") {
            if appState.catalogProfiles.count > 1 {
                Picker("Default server", selection: Binding(
                    get: { appState.defaultCatalogServerID },
                    set: { appState.setDefaultCatalogServer($0) }
                )) {
                    Text("All Servers").tag(nil as ServerID?)
                    ForEach(appState.catalogProfiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                .accessibilityIdentifier("settings.defaultServer")
            }
            Picker("Default library", selection: libraryPreference(downloads: false)) {
                Text("All Libraries").tag(Self.allLibraries)
                ForEach(libraries.filter { !$0.unavailable }) { library in
                    Text(library.name).tag(library.id)
                }
            }
            .disabled(librarySettingsProfile == nil)
            .accessibilityIdentifier("settings.defaultLibrary")

            Picker("Downloads library", selection: libraryPreference(downloads: true)) {
                Text("All Libraries").tag(Self.allLibraries)
                ForEach(libraries.filter { !$0.unavailable }) { library in
                    Text(library.name).tag(library.id)
                }
            }
            .disabled(librarySettingsProfile == nil)
            .accessibilityIdentifier("settings.defaultDownloadsLibrary")

            Text("Library and Downloads open on the default server, and each uses its own library setting. Home uses each server’s default library for recent updates.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let libraryLoadError, libraries.isEmpty {
                Label(libraryLoadError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .themedListRow()
    }

    private var iCloudSyncSection: some View {
        Section {
            Toggle("Reader Settings", isOn: Binding(
                get: { appState.syncsReaderSettings },
                set: { appState.setReaderSettingsSync($0) }
            ))
            .accessibilityIdentifier("settings.syncReaderSettings")
            Toggle("Appearance", isOn: Binding(
                get: { appState.syncsAppAppearance },
                set: { appState.setAppAppearanceSync($0) }
            ))
            .accessibilityIdentifier("settings.syncAppearance")
            Toggle("Enabled Servers", isOn: Binding(
                get: { appState.syncsCatalogSelection },
                set: { appState.setCatalogSelectionSync($0) }
            ))
            .accessibilityIdentifier("settings.syncEnabledServers")
        } header: {
            Text("iCloud Settings Sync")
        } footer: {
            Text("Turn on each option on the devices you want to sync. Reader Settings includes Manga & Comics and EPUB defaults, presets, and per-series settings.")
        }
        .themedListRow()
    }

    private var synchronizationSection: some View {
        Section("Synchronization") {
            LabeledContent("Setup") {
                Text(setupSyncTitle)
                    .foregroundStyle(appState.setupSyncStatus == .ready ? .green : .secondary)
            }
            LabeledContent("iCloud metadata") {
                Text(cloudStatusTitle)
                    .foregroundStyle(cloudStatusColor)
            }
            NavigationLink { SyncProblemsView() } label: {
                let problemCount = pending.count { record in
                    record.lastError != nil && !appState.retiredServerIDs.contains(record.serverID)
                }
                LabeledContent("Sync problems", value: "\(problemCount)")
            }
            NavigationLink { TrackerSettingsView() } label: {
                Label("AniList & MyAnimeList", systemImage: "arrow.triangle.2.circlepath")
            }
            DisclosureGroup("About Sync") {
                Text("Your active content server is the source of truth for reading progress.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Reading statistics combine activity from your devices through iCloud.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("settings.aboutSync")
        }
        .themedListRow()
    }

    private var statisticsSection: some View {
        Section("Reading Statistics") {
            LabeledContent("Pages today", value: appState.readingStatistics().pagesToday.formatted())
            LabeledContent("Pages this week", value: appState.readingStatistics().pagesThisWeek.formatted())
            DisclosureGroup("How Reading Is Counted") {
                Text("Counts settled forward reading across your devices. Restores, scrubbing, and moving backward do not add pages. EPUBs use sections because rendered pages vary by device and typography.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("settings.readingStatisticsInfo")
        }
        .themedListRow()
    }

    private var storageSection: some View {
        Section("Storage") {
            Toggle("Downloads on Wi-Fi only", isOn: $downloadsWiFiOnly)
            Picker("Parallel downloads", selection: Binding(
                get: { appState.downloads.parallelDownloadLimit },
                set: { appState.downloads.setParallelDownloadLimit($0) }
            )) {
                ForEach(DownloadQueuePolicy.limits, id: \.self) { Text("\($0)").tag($0) }
            }
            .accessibilityIdentifier("settings.parallelDownloads")
            Text("Books beyond this limit wait in Downloads as queued. Changing the limit updates the current queue.")
                .font(.footnote).foregroundStyle(.secondary)
            Button {
                Task { await refreshCoverArtwork() }
            } label: {
                if isRefreshingArtwork {
                    Label("Refreshing cover artwork…", systemImage: "arrow.clockwise")
                } else {
                    Label("Refresh cover artwork", systemImage: "arrow.clockwise")
                }
            }
            .disabled(isRefreshingArtwork || appState.activeClient == nil)
            .accessibilityIdentifier("settings.refreshCoverArtwork")
            Text("Clears cached covers and fetches current artwork from the active server. Downloads and reading data are not removed.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .themedListRow()
    }

    private var resetSection: some View {
        Section("Reset") {
            Button("Reset This Device", systemImage: "iphone.slash", role: .destructive) {
                resetCandidate = .device
            }
            .disabled(isResetting)
            .accessibilityIdentifier("settings.resetDevice")

            Button("Erase Synced Setup Everywhere", systemImage: "icloud.slash", role: .destructive) {
                resetCandidate = .synchronizedSetup
            }
            .disabled(isResetting)
            .accessibilityIdentifier("settings.eraseSyncedSetup")

            if isResetting {
                HStack {
                    ProgressView()
                    Text("Resetting Tsundoku…")
                }
            }

            DisclosureGroup("Troubleshooting Sync") {
                Text("Use Reset This Device for normal troubleshooting. To test first-time setup syncing, erase synchronized setup once, reset the second device, then configure one device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("settings.syncTroubleshooting")
        }
        .themedListRow()
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Requires", value: "iOS 26 · Kavita 0.9.0.2+")
            Text("HTTP is allowed only for local addresses. Local HTTP exposes credentials and reading activity to the LAN; use HTTPS when possible.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .themedListRow()
    }

    private func serverRow(_ profile: ServerProfile) -> some View {
        let selected = appState.catalogServerIDs.contains(profile.id.description)
        let canToggle = !selected || appState.catalogServerIDs.count > 1
        return HStack {
            VStack(alignment: .leading) {
                Text(profile.name)
                Text(profile.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button {
                serverName = profile.name
                renameCandidate = profile
            } label: {
                Image(systemName: "pencil")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Rename \(profile.name)")
            .accessibilityIdentifier("settings.renameServer.\(profile.name)")

            Button {
                appState.setCatalogServer(profile.id, included: !selected)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canToggle)
            .accessibilityLabel(selected ? "Disable \(profile.name)" : "Enable \(profile.name)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("settings.contentServer.\(profile.name)")
        }
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { removeCandidate = profile }
        }
    }

    private var themeBinding: Binding<AppThemeID> {
        Binding(
            get: { appState.appAppearanceSettings.theme },
            set: { appState.setAppTheme($0) }
        )
    }

    private var appearanceBinding: Binding<AppAppearanceMode> {
        Binding(
            get: { appState.appAppearanceSettings.appearance },
            set: { appState.setAppAppearance($0) }
        )
    }

    private var librarySettingsProfile: ServerProfile? {
        appState.catalogProfiles.first { $0.id == appState.defaultCatalogServerID }
    }

    private var libraryTaskID: String {
        "\(appState.catalogConnectionID):\(librarySettingsProfile?.id.description ?? "none")"
    }

    private func libraryPreference(downloads: Bool) -> Binding<String> {
        Binding {
            guard let id = librarySettingsProfile?.id else { return Self.allLibraries }
            return (downloads ? appState.defaultDownloadsLibraryID(for: id) : appState.defaultLibraryID(for: id))
                ?? Self.allLibraries
        } set: { selection in
            guard let id = librarySettingsProfile?.id else { return }
            let libraryID = selection == Self.allLibraries ? nil : selection
            if downloads { appState.setDefaultDownloadsLibraryID(libraryID, for: id) }
            else { appState.setDefaultLibraryID(libraryID, for: id) }
        }
    }

    private var cloudStatusTitle: String {
        switch appState.cloudSyncStatus {
        case .checking: "Checking…"
        case .available: "Available"
        case .noAccount: "Sign in to iCloud"
        case .restricted: "Restricted"
        case .temporarilyUnavailable: "Temporarily unavailable"
        case .failed: "Unavailable"
        }
    }

    private var setupSyncTitle: String {
        switch appState.setupSyncStatus {
        case .checking: "Checking iCloud…"
        case .waitingForCredentials: "Waiting for Keychain…"
        case .ready: "Up to date"
        case .noSetupFound: "No setup found"
        }
    }

    private var cloudStatusColor: Color {
        appState.cloudSyncStatus == .available ? .green : .secondary
    }

    private func refreshCoverArtwork() async {
        guard !isRefreshingArtwork else { return }
        isRefreshingArtwork = true
        await appState.refreshPosterArtwork()
        isRefreshingArtwork = false
    }

    private func performReset(_ scope: ResetScope) {
        resetCandidate = nil
        isResetting = true
        Task {
            defer { isResetting = false }
            do {
                switch scope {
                case .device:
                    try await appState.resetThisDevice()
                    resetNotice = ResetNotice(
                        title: "Device Reset Complete",
                        message: "Device-only data was erased. Tsundoku is now checking iCloud for your synchronized setup."
                    )
                case .synchronizedSetup:
                    try await appState.eraseSyncedSetupEverywhere()
                    resetNotice = ResetNotice(
                        title: "Synchronized Setup Erased",
                        message: "Server and tracker setup was removed from iCloud and this device was reset. Other devices will update when they next synchronize."
                    )
                }
            } catch {
                resetNotice = ResetNotice(title: "Reset Failed", message: error.localizedDescription)
            }
        }
    }

    private func loadLibraries() async {
        guard let profile = librarySettingsProfile else {
            libraries = []
            return
        }
        libraries = appState.cachedLibraries(for: profile.id)
        libraryLoadError = nil
        guard let client = appState.client(for: profile.id) else { return }
        do {
            let refreshed = try await client.libraries()
            guard !Task.isCancelled, librarySettingsProfile?.id == profile.id else { return }
            libraries = refreshed
            appState.cacheLibraries(refreshed, for: profile.id)
            let ids = Set(refreshed.filter { !$0.unavailable }.map(\.id))
            if let saved = appState.defaultLibraryID(for: profile.id), !ids.contains(saved) {
                appState.setDefaultLibraryID(nil, for: profile.id)
            }
            if let saved = appState.defaultDownloadsLibraryID(for: profile.id), !ids.contains(saved) {
                appState.setDefaultDownloadsLibraryID(nil, for: profile.id)
            }
        } catch {
            guard !Task.isCancelled, librarySettingsProfile?.id == profile.id else { return }
            libraryLoadError = error.localizedDescription
        }
    }

}

private struct ImageReaderDefaultsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Form {
            ImageReaderSettingsSections(preferences: Binding(
                get: { appState.readerPreferences() ?? ReaderPreferences() },
                set: { appState.setReaderPreferences($0) }
            ))
            .themedListRow()

            if appState.readerPreferences() == nil {
                Section {
                    Button("Use These Defaults") { appState.setReaderPreferences(ReaderPreferences()) }
                } footer: {
                    Text("Until you save defaults here, the first title you open sets the reading mode from its series.")
                }
                .themedListRow()
            }
        }
        .themedScrollContent()
        .navigationTitle("Manga & Comics")
        .navigationBarTitleDisplayMode(.inline)
        .task { appState.refreshReaderSettings() }
    }
}

private struct EPUBReaderDefaultsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        EPUBReaderSettingsForm(
            preferences: Binding(
                get: { appState.epubReaderPreferences() },
                set: { appState.setEPUBReaderPreferences($0) }
            )
        )
        .navigationTitle("EPUB Books")
        .navigationBarTitleDisplayMode(.inline)
        .task { appState.refreshReaderSettings() }
    }
}

private struct AppThemePicker: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: AppThemeID

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(AppThemeID.allCases) { theme in
                Button {
                    selection = theme
                } label: {
                    VStack(spacing: 7) {
                        ThemeChoicePreview(
                            theme: theme,
                            colorScheme: colorScheme,
                            isSelected: selection == theme,
                            selectionColor: appState.appAppearanceSettings.theme
                                .accent(for: .settings, colorScheme: colorScheme)
                        )
                        Text(theme.title)
                            .font(.caption2.weight(selection == theme ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.title)
                .accessibilityAddTraits(selection == theme ? .isSelected : [])
                .accessibilityIdentifier("settings.theme.\(theme.rawValue)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("App theme")
    }
}

private struct ThemeChoicePreview: View {
    let theme: AppThemeID
    let colorScheme: ColorScheme
    let isSelected: Bool
    let selectionColor: Color

    var body: some View {
        let design = theme.design(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack(alignment: .topLeading) {
            design.background
            ThemeTextureLayer(design: design)
            VStack(alignment: .leading, spacing: 6) {
                // The theme's display face, weight, and accent, in miniature.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Aa")
                        .font(.system(size: 17, weight: design.displayWeight, design: design.displayDesign))
                        .tracking(design.displayTracking * 0.6)
                        .foregroundStyle(design.ink)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(design.accentInk, selectionColor)
                    } else {
                        Circle().fill(design.accent).frame(width: 7, height: 7)
                    }
                }
                // Two covers using the theme's corner radius and card shadow.
                HStack(spacing: 6) {
                    miniCover(design: design, shade: 0.30)
                    miniCover(design: design, shade: 0.18)
                }
                Capsule()
                    .fill(design.progressTrack)
                    .frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(design.accent).frame(width: proxy.size.width * 0.6)
                        }
                    }
            }
            .padding(8)
        }
        .frame(height: 92)
        .clipShape(shape)
        .overlay {
            shape.stroke(isSelected ? selectionColor : design.hairline, lineWidth: isSelected ? 3 : 1)
        }
        .accessibilityHidden(true)
    }

    private func miniCover(design: AppThemeDesign, shade: Double) -> some View {
        let shadow = design.cardShadow
        let scale: CGFloat = 0.4
        return RoundedRectangle(cornerRadius: design.cardCornerRadius * scale, style: .continuous)
            .fill(design.ink.opacity(shade))
            .frame(width: 22, height: 31)
            .shadow(
                color: shadow.color.opacity(shadow.opacity),
                radius: shadow.radius * scale,
                x: shadow.x * scale,
                y: shadow.y * scale
            )
    }
}

struct SyncProblemsView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \PendingProgressRecord.nextAttemptAt) private var pending: [PendingProgressRecord]

    @State private var isRetrying = false

    private var selectedPending: [PendingProgressRecord] {
        let selected = appState.catalogServerIDs
        return pending.filter { selected.contains($0.serverID) }
    }

    private func retryableClients(at date: Date) -> [ServerClient] {
        let grouped = Dictionary(grouping: selectedPending, by: \.serverID)
        return appState.catalogClients.filter { client in
            guard let items = grouped[client.profile.id.description] else { return false }
            return !items.contains { ($0.rateLimitedUntil ?? .distantPast) > date }
        }
    }

    var body: some View {
        List {
            if let activity = appState.progress.manualRetryActivity {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            ProgressView()
                            Text("Retrying \(activity.processed) of \(activity.total)…")
                        }
                        ProgressView(value: Double(activity.processed), total: Double(max(1, activity.total)))
                        Text("\(activity.providerName) updates are sent one at a time.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("sync.retryActivity")
                }
            } else if let result = appState.progress.manualRetryResult,
                      let profile = appState.catalogProfiles.first(where: { $0.id == result.serverID }) {
                let queued = selectedPending.filter { $0.serverID == result.serverID.description }.count
                Section {
                    Label("\(profile.name) · \(result.cleared) synced · \(queued) queued",
                          systemImage: queued == 0 ? "checkmark.circle" : "clock")
                        .accessibilityIdentifier("sync.retryResult")
                }
            }
            if !selectedPending.isEmpty, appState.catalogClients.isEmpty {
                Label("Connect to your content server to retry these updates.", systemImage: "wifi.exclamationmark")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if selectedPending.isEmpty {
                ContentUnavailableView("Everything is synced", systemImage: "checkmark.icloud")
            } else {
                Section {
                    ForEach(selectedPending) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Book \(item.bookID)").font(.headline)
                            if appState.catalogProfiles.count > 1,
                               let profile = appState.catalogProfiles.first(where: { $0.id.description == item.serverID }) {
                                Text(profile.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(item.lastError ?? "Waiting to sync")
                                .foregroundStyle(item.lastError == nil ? Color.secondary : Color.red)
                            Text("Attempt \(item.attempts + 1) · next \(item.nextAttemptAt.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Retry All sends pending progress to its original server when connected.")
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Sync Problems")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let clients = retryableClients(at: timeline.date)
                    let paused = selectedPending.contains { ($0.rateLimitedUntil ?? .distantPast) > timeline.date }
                    Button {
                        isRetrying = true
                        Task {
                            defer { isRetrying = false }
                            for client in clients {
                                await appState.progress.retryAllManually(client: client)
                            }
                        }
                    } label: {
                        if isRetrying || appState.progress.manualRetryActivity != nil {
                            HStack { ProgressView(); Text("Retrying…") }
                        } else if clients.isEmpty && paused { Text("Paused") }
                        else { Text("Retry All") }
                    }
                    .disabled(clients.isEmpty || isRetrying || appState.progress.manualRetryActivity != nil)
                    .accessibilityIdentifier("sync.retryAll")
                }
            }
        }
    }
}
