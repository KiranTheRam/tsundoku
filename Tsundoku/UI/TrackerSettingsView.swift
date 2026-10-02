import SwiftData
import SwiftUI

struct TrackerSettingsView: View {
    @Environment(AppState.self) private var appState
    @Query private var mutations: [TrackerMutationRecord]
    @Query private var links: [TrackerLinkRecord]
    @Query(sort: \TrackerMatchRecord.attemptedAt, order: .reverse) private var matchRecords: [TrackerMatchRecord]
    @State private var selectedMappingLink: TrackerLinkRecord?

    var body: some View {
        List {
            Section {
                ForEach(TrackerService.allCases) { service in
                    NavigationLink {
                        TrackerServiceSettingsView(service: service)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: service.symbol)
                                .font(.title2)
                                .frame(width: 32)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.title)
                                Text(status(for: service))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Connect each tracker in one tap. Tsundoku verifies the account before storing credentials, which remain in Keychain.")
            }

            Section {
                LabeledContent("Status", value: libraryScanStatus)
                LabeledContent("Linked", value: String(matchCounts.linked))
                LabeledContent("Needs review", value: String(matchCounts.needsReview))
                LabeledContent("No match", value: String(matchCounts.noMatch))
                LabeledContent("Failed", value: String(matchCounts.failed))

                if !reviewableMatchRecords.isEmpty {
                    NavigationLink {
                        TrackerMatchReviewView()
                    } label: {
                        HStack {
                            Label("Review matches", systemImage: "rectangle.stack.badge.person.crop")
                            Spacer()
                            if matchCounts.needsReview > 0 {
                                Text("\(matchCounts.needsReview)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.tint, in: Capsule())
                            }
                        }
                    }
                }

                Button("Scan library again", systemImage: "arrow.clockwise") {
                    Task { await appState.scanTrackerLibrary(force: true) }
                }
                .disabled(!canScanLibrary || isScanning)
            } header: {
                Text("Library matching")
            } footer: {
                Text("Automatic matching includes only active Kavita Manga libraries. Uncertain matches wait here quietly and never interrupt reading.")
            }

            if !mappingReviewLinks.isEmpty {
                Section("Progress mappings") {
                    ForEach(mappingReviewLinks) { link in
                        Button {
                            selectedMappingLink = link
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(link.mediaTitle)
                                    Text(link.mappingNotice ?? "Choose a chapter or volume mapping.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !mutations.isEmpty {
                Section("Pending updates") {
                    ForEach(mutations) { mutation in
                        VStack(alignment: .leading) {
                            Text("\(mutation.service) · media \(mutation.mediaID)")
                            Text(mutation.lastError ?? "Queued").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Retry now") { Task { await appState.trackers.retryPending(userInitiated: true) } }
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Trackers")
        .task { await appState.trackers.refreshConnections() }
        .sheet(item: $selectedMappingLink) { link in
            if let series = series(for: link), let service = TrackerService(rawValue: link.service) {
                TrackerLinkView(
                    series: series,
                    initialService: service,
                    initialMedia: TrackerMedia(
                        id: link.mediaID,
                        title: link.mediaTitle,
                        alternateTitle: nil,
                        total: link.mediaChapterCount,
                        chapterCount: link.mediaChapterCount,
                        volumeCount: link.mediaVolumeCount
                    ),
                    allowsServiceSelection: false
                )
            } else {
                ContentUnavailableView(
                    "Series unavailable",
                    systemImage: "books.vertical",
                    description: Text("Refresh the Kavita library and try again.")
                )
            }
        }
    }

    private func status(for service: TrackerService) -> String {
        switch appState.trackers.connectionState(for: service) {
        case .notConnected:
            return appState.trackers.clientIDResolution(for: service).source == .unavailable
                ? "Unavailable in this build"
                : "Not connected"
        case .connecting: return "Connecting…"
        case .connected(let session): return "Connected as \(session.identity.name)"
        case .reconnectRequired: return "Reconnect required"
        case .temporarilyUnavailable: return "Temporarily unavailable"
        }
    }

    private var visibleMatchRecords: [TrackerMatchRecord] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
        return matchRecords.filter { $0.serverID == serverID }
    }

    private var reviewableMatchRecords: [TrackerMatchRecord] {
        visibleMatchRecords.filter { $0.outcome != .linked }
    }

    private var matchCounts: (linked: Int, needsReview: Int, noMatch: Int, failed: Int) {
        visibleMatchRecords.reduce(into: (0, 0, 0, 0)) { counts, record in
            switch record.outcome {
            case .linked: counts.0 += 1
            case .ambiguous, .matchFoundNeedsProgressReview, .matchFoundNeedsRuleReview: counts.1 += 1
            case .noMatch: counts.2 += 1
            case .ignored: break
            case .temporarilyFailed: counts.3 += 1
            }
        }
    }

    private var mappingReviewLinks: [TrackerLinkRecord] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
        return links.filter {
            guard $0.serverID == serverID else { return false }
            return $0.stateRaw == TrackerLinkState.needsRuleReview.rawValue
                || $0.mappingNotice?.contains("does not match the tracker total") == true
        }
        .sorted { $0.mediaTitle.localizedStandardCompare($1.mediaTitle) == .orderedAscending }
    }

    private func series(for link: TrackerLinkRecord) -> Series? {
        let serverID = link.serverID
        let seriesID = link.seriesID
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.remoteID == seriesID
        })
        return (try? appState.modelContainer.mainContext.fetch(descriptor).first)
            .flatMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
    }

    private var isScanning: Bool {
        appState.trackers.libraryScanActivities.values.contains {
            if case .scanning = $0 { return true }
            return false
        }
    }

    private var libraryScanStatus: String {
        let activities = appState.trackers.libraryScanActivities.values
        if let scanning = activities.compactMap({ activity -> (Int, Int)? in
            if case .scanning(let processed, let total) = activity { return (processed, total) }
            return nil
        }).first {
            return "Scanning \(scanning.0) of \(scanning.1)"
        }
        if let until = activities.compactMap({ activity -> Date? in
            if case .rateLimited(let until) = activity { return until }
            return nil
        }).max() {
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if activities.contains(where: {
            if case .failed = $0 { return true }
            return false
        }) {
            return "Needs attention"
        }
        if activities.contains(where: {
            if case .idle(let lastCompletedAt) = $0 { return lastCompletedAt != nil }
            return false
        }) {
            return "Idle"
        }
        return visibleMatchRecords.isEmpty ? "Not scanned" : "Idle"
    }

    private var canScanLibrary: Bool {
        guard let profile = appState.activeProfile, profile.kind == .kavita else { return false }
        return appState.cachedLibraries(for: profile.id)
            .contains { !$0.unavailable && $0.contentType == .manga }
            && !appState.trackers.connected.isEmpty
    }
}

private struct TrackerServiceSettingsView: View {
    @Environment(AppState.self) private var appState
    let service: TrackerService

    @State private var customClientID = ""
    @State private var isAdvancedExpanded = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?
    @State private var isConfirmingDisconnect = false
    @State private var isConfirmingLinkRemoval = false

    var body: some View {
        Form {
            Section("Account") {
                accountStatus
                accountActions

                if let resultMessage {
                    Label(resultMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $isAdvancedExpanded) {
                    Text("Custom OAuth application")
                        .font(.headline)

                    TextField(service == .aniList ? "Client ID (number)" : "Client ID", text: $customClientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(service == .aniList ? .numberPad : .asciiCapable)
                        .accessibilityIdentifier("tracker.clientID.\(service.rawValue)")

                    Button("Use Custom Client ID", systemImage: "square.and.arrow.down") {
                        saveCustomConfiguration()
                    }
                    .disabled(normalizedCustomClientID.isEmpty)

                    if clientIDResolution.source == .manualOverride {
                        Button("Use Tsundoku Default", systemImage: "arrow.uturn.backward") {
                            resetToAppDefault()
                        }
                    }

                    Link("Open \(service.title) developer settings", destination: service.developerSettingsURL)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Registered callback URL")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(TrackerOAuth.callbackURL(for: service).absoluteString)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    Text(configurationHelp)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if appState.trackers.hasLinks(for: service) {
                        Button("Remove Saved Series Links", systemImage: "link.badge.minus", role: .destructive) {
                            isConfirmingLinkRemoval = true
                        }
                    }
                }
            } footer: {
                Text("Reading updates are sent only after the active content server accepts progress. A tracker outage never blocks reading synchronization.")
            }
        }
        .themedScrollContent()
        .navigationTitle(service.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            customClientID = appState.trackers.manualClientIDOverride(for: service)
            await appState.trackers.refreshConnection(service)
        }
        .confirmationDialog("Disconnect from \(service.title)?", isPresented: $isConfirmingDisconnect) {
            Button("Disconnect", role: .destructive) { disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OAuth credentials and account identity will be removed. Saved series links will be kept.")
        }
        .confirmationDialog("Remove saved \(service.title) links?", isPresented: $isConfirmingLinkRemoval) {
            Button("Remove Links", role: .destructive) { removeLinks() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes series mappings and their queued tracker updates. It does not disconnect the account.")
        }
        .alert("Tracker error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var accountStatus: some View {
        switch connectionState {
        case .notConnected:
            LabeledContent("Status", value: "Not connected")
            if clientIDResolution.source == .unavailable {
                Label("This build does not include \(service.title) OAuth configuration. A custom Client ID can be added under Advanced.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .connecting:
            HStack(spacing: 10) {
                ProgressView()
                Text("Connecting to \(service.title)…")
            }
        case .connected(let session):
            LabeledContent("Status", value: "Connected")
            LabeledContent("Account", value: session.identity.name)
        case .reconnectRequired(let identity, let message):
            LabeledContent("Status", value: "Reconnect required")
            if let identity { LabeledContent("Account", value: identity.name) }
            Text(message).font(.footnote).foregroundStyle(.secondary)
        case .temporarilyUnavailable(let identity, let message):
            LabeledContent("Status", value: "Temporarily unavailable")
            if let identity { LabeledContent("Account", value: identity.name) }
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var accountActions: some View {
        switch connectionState {
        case .notConnected:
            Button("Connect \(service.title)", systemImage: "person.crop.circle.badge.checkmark") {
                connect()
            }
            .disabled(clientIDResolution.source == .unavailable)
            .accessibilityIdentifier("tracker.connect.\(service.rawValue)")
        case .connecting:
            Button("Cancel", role: .cancel) {
                appState.trackers.cancelConnection(service)
            }
            .accessibilityIdentifier("tracker.cancel.\(service.rawValue)")
        case .connected:
            Button("Disconnect", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                isConfirmingDisconnect = true
            }
        case .reconnectRequired:
            Button("Reconnect \(service.title)", systemImage: "arrow.clockwise.circle") {
                connect()
            }
            .disabled(clientIDResolution.source == .unavailable)
            .accessibilityIdentifier("tracker.reconnect.\(service.rawValue)")
            Button("Disconnect", role: .destructive) { isConfirmingDisconnect = true }
        case .temporarilyUnavailable:
            Button("Retry Connection", systemImage: "arrow.clockwise") { retryConnection() }
            Button("Disconnect", role: .destructive) { isConfirmingDisconnect = true }
        }
    }

    private var connectionState: TrackerConnectionState {
        appState.trackers.connectionState(for: service)
    }

    private var clientIDResolution: TrackerClientIDResolution {
        appState.trackers.clientIDResolution(for: service)
    }

    private var normalizedCustomClientID: String {
        customClientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var configurationHelp: String {
        if service == .aniList {
            return "Self-built installs may use a custom AniList OAuth application. Register the callback exactly as shown and enter only its numeric public Client ID, never a Client Secret."
        }
        return "Self-built installs may use a custom MyAnimeList OAuth application. Register the callback exactly as shown. Tsundoku uses PKCE and never stores a Client Secret."
    }

    private func saveCustomConfiguration() {
        guard validateCustomClientID() else { return }
        Task {
            await appState.trackers.setClientID(normalizedCustomClientID, for: service)
            resultMessage = "Custom Client ID saved."
        }
    }

    private func resetToAppDefault() {
        Task {
            await appState.trackers.resetClientIDToAppDefault(for: service)
            customClientID = ""
            resultMessage = "Using Tsundoku’s bundled configuration."
        }
    }

    private func connect() {
        resultMessage = nil
        Task {
            do {
                let account = try await appState.trackers.connect(service)
                resultMessage = "Connected as \(account)."
            } catch is CancellationError {
                // Closing the provider sheet is a normal user action.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func retryConnection() {
        resultMessage = nil
        Task {
            do {
                let account = try await appState.trackers.testConnection(service)
                resultMessage = "Connected as \(account)."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func disconnect() {
        Task {
            do {
                try await appState.trackers.disconnect(service)
                resultMessage = "Disconnected from \(service.title). Saved series links were kept."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func removeLinks() {
        Task {
            do {
                try await appState.trackers.removeLinks(for: service)
                resultMessage = "Saved \(service.title) links were removed."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func validateCustomClientID() -> Bool {
        guard !normalizedCustomClientID.isEmpty else {
            errorMessage = "Enter the custom Client ID first."
            return false
        }
        if service == .aniList, !normalizedCustomClientID.allSatisfy(\.isNumber) {
            errorMessage = "AniList’s Client ID is the short number shown in Developer Settings. Do not paste the Client Secret here."
            return false
        }
        return true
    }
}

private extension TrackerService {
    var symbol: String {
        self == .aniList ? "chart.bar.doc.horizontal" : "list.bullet.rectangle"
    }

    var developerSettingsURL: URL {
        if self == .aniList { return URL(string: "https://anilist.co/settings/developer")! }
        return URL(string: "https://myanimelist.net/apiconfig")!
    }
}
