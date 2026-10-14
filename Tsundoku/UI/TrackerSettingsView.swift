import SwiftData
import SwiftUI

struct TrackerSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var mutations: [TrackerMutationRecord]
    @Query private var links: [TrackerLinkRecord]
    @Query private var cachedSeries: [CachedSeriesRecord]
    @Query private var cachedBooks: [CachedBookRecord]
    @Query(sort: \TrackerMatchRecord.attemptedAt, order: .reverse) private var matchRecords: [TrackerMatchRecord]
    @State private var serviceDestination: TrackerSettingsDestination?

    private var attentionCounts: TrackerAttentionCounts {
        _ = mutations.count
        let serverID = appState.activeProfile?.id.description
        let updates = appState.trackers.pendingUpdateSummaries()
        let groups = TrackerAttentionBuilder.groups(serverID: serverID, matches: matchRecords, links: links,
            updates: updates,
            series: cachedSeries.filter { $0.serverID == serverID }.compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) },
            books: cachedBooks.filter { $0.serverID == serverID }.compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) })
        return .init(groups: groups, unassigned: updates.filter { $0.serverID == nil })
    }

    var body: some View {
        let attention = attentionCounts
        List {
            ForEach(TrackerService.allCases) { service in
                Section {
                    Button { serviceDestination = .account(service) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            serviceCard(service)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                .padding(.top, 16)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Manage \(service.title) account")
                    .accessibilityIdentifier("tracker.account.\(service.rawValue)")
                } header: {
                    if service == TrackerService.allCases.first { Text("Accounts") }
                }
            }

            Section {
                LabeledContent("Status", value: libraryScanStatus)
                NavigationLink {
                    TrackerAttentionView()
                } label: {
                    HStack {
                        Label("Needs attention", systemImage: "exclamationmark.bubble")
                        Spacer()
                        Text("\(attention.total)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("tracker.needsAttention")
                .accessibilityValue(attentionDescription(attention.total))
            } header: {
                Text("Library matching")
            } footer: {
                Text("Automatic matching supports Kavita Manga libraries. Uncertain matches wait here without interrupting reading.")
            }
        }
        .themedScrollContent()
        .navigationTitle("Trackers")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Scan library again", systemImage: "arrow.clockwise") {
                        Task { await appState.scanTrackerLibrary(force: true) }
                    }
                    .disabled(!canScanLibrary || isScanning || appState.trackers.resolutionActivity != nil)
                }
                .accessibilityIdentifier("tracker.settingsMore")
            }
        }
        .task { await appState.trackers.refreshConnections(force: false) }
        .navigationDestination(item: $serviceDestination) { destination in
            switch destination {
            case .account(let service): TrackerServiceSettingsView(service: service)
            }
        }
    }

    private func serviceCard(_ service: TrackerService) -> some View {
        let presentation = TrackerConnectionPresentation.make(
            service: service,
            state: appState.trackers.connectionState(for: service)
        )
        let counts = appState.trackers.counts(
            for: service,
            serverID: appState.activeProfile?.id.description
        )
        return VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        serviceIcon(service)
                        Text(service.title).font(.title3.weight(.semibold))
                    }
                    connectionDetails(service: service, presentation: presentation)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    serviceIcon(service)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(service.title).font(.title3.weight(.semibold))
                        connectionDetails(service: service, presentation: presentation)
                    }
                    Spacer(minLength: 8)
                }
            }
            if let detail = presentation.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) { serviceCounts(counts) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { serviceCounts(counts) }
                    VStack(alignment: .leading, spacing: 4) { serviceCounts(counts) }
                }
            }

        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func serviceIcon(_ service: TrackerService) -> some View {
        Image(systemName: service.symbol)
            .font(.system(size: 22, weight: .medium))
            .frame(width: 42, height: 42)
            .foregroundStyle(.tint)
            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func connectionDetails(
        service: TrackerService,
        presentation: TrackerConnectionPresentation
    ) -> some View {
        Label(presentation.status, systemImage: presentation.symbol)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        if let accountName = presentation.accountName {
            Text(accountName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let checkedAt = presentation.lastSuccessfulCheck
            ?? appState.trackers.lastSuccessfulConnectionChecks[service] {
            Text("Checked \(checkedAt, style: .relative) ago")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func serviceCounts(_ counts: TrackerServiceCounts) -> some View {
        Label("\(counts.linked) linked", systemImage: "link").font(.subheadline).foregroundStyle(.secondary)
        Label("\(counts.pending) pending", systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
    }

    private func attentionDescription(_ count: Int) -> String {
        "\(count) series \(count == 1 ? "needs" : "need") attention"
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
        return matchRecords.isEmpty ? "Not scanned" : "Idle"
    }

    private var canScanLibrary: Bool {
        guard let profile = appState.activeProfile, profile.kind == .kavita else { return false }
        return appState.cachedLibraries(for: profile.id)
            .contains { !$0.unavailable && $0.contentType == .manga }
            && !appState.trackers.connected.isEmpty
    }
}

private enum TrackerSettingsDestination: Hashable, Identifiable {
    case account(TrackerService)
    var id: String {
        switch self {
        case .account(let service): "account:\(service.rawValue)"
        }
    }
}

struct TrackerServiceSettingsView: View {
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
        .toolbar {
            if canDisconnect {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Disconnect", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                            isConfirmingDisconnect = true
                        }
                    }
                    .accessibilityIdentifier("tracker.accountMore")
                }
            }
        }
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

    private var canDisconnect: Bool {
        switch connectionState {
        case .connected, .reconnectRequired, .temporarilyUnavailable, .rateLimited: true
        default: connectionState.identity != nil
        }
    }

    @ViewBuilder
    private var accountStatus: some View {
        let presentation = TrackerConnectionPresentation.make(service: service, state: connectionState)
        LabeledContent("Status", value: presentation.status)
        if let accountName = presentation.accountName {
            LabeledContent("Account", value: accountName)
        }
        if let checkedAt = presentation.lastSuccessfulCheck
            ?? appState.trackers.lastSuccessfulConnectionChecks[service] {
            LabeledContent("Last checked", value: checkedAt.formatted(date: .abbreviated, time: .shortened))
        }
        if let detail = presentation.detail {
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        switch connectionState {
        case .checking, .connecting:
            HStack(spacing: 10) {
                ProgressView()
                Text(presentation.status)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var accountActions: some View {
        switch connectionState {
        case .signedOut:
            Button("Connect \(service.title)", systemImage: "person.crop.circle.badge.checkmark") {
                connect()
            }
            .accessibilityIdentifier("tracker.connect.\(service.rawValue)")
        case .notConfigured:
            Button("Add Client ID under Advanced", systemImage: "wrench.and.screwdriver") {
                isAdvancedExpanded = true
            }
        case .checking:
            EmptyView()
        case .connecting:
            Button("Cancel", role: .cancel) {
                appState.trackers.cancelConnection(service)
            }
            .accessibilityIdentifier("tracker.cancel.\(service.rawValue)")
        case .connected:
            EmptyView()
        case .reconnectRequired:
            Button("Reconnect \(service.title)", systemImage: "arrow.clockwise.circle") {
                connect()
            }
            .disabled(clientIDResolution.source == .unavailable)
            .accessibilityIdentifier("tracker.reconnect.\(service.rawValue)")
        case .temporarilyUnavailable:
            Button("Retry Connection", systemImage: "arrow.clockwise") { retryConnection() }
        case .rateLimited:
            Button("Retry Connection", systemImage: "arrow.clockwise") { retryConnection() }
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
                appState.trackers.announceManualSuccess(
                    "Connected to \(service.title)",
                    detail: "Verified as \(account)."
                )
            } catch is CancellationError {
                // Closing the provider sheet is a normal user action.
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t connect \(service.title)", error: error)
            }
        }
    }

    private func retryConnection() {
        resultMessage = nil
        Task {
            do {
                let account = try await appState.trackers.testConnection(service)
                resultMessage = "Connected as \(account)."
                appState.trackers.announceManualSuccess(
                    "\(service.title) is available",
                    detail: "Verified as \(account)."
                )
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("\(service.title) is still unavailable", error: error)
            }
        }
    }

    private func disconnect() {
        Task {
            do {
                try await appState.trackers.disconnect(service)
                resultMessage = "Disconnected from \(service.title). Saved series links were kept."
                appState.trackers.announceManualSuccess(
                    "Disconnected from \(service.title)",
                    detail: "Saved series links and pending updates were kept."
                )
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t disconnect \(service.title)", error: error)
            }
        }
    }

    private func removeLinks() {
        Task {
            do {
                try await appState.trackers.removeLinks(for: service)
                resultMessage = "Saved \(service.title) links were removed."
                appState.trackers.announceManualSuccess(
                    "Removed \(service.title) links",
                    detail: "Remote tracker entries were not changed."
                )
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t remove links", error: error)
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

extension TrackerService {
    var symbol: String {
        self == .aniList ? "chart.bar.doc.horizontal" : "list.bullet.rectangle"
    }

    var developerSettingsURL: URL {
        if self == .aniList { return URL(string: "https://anilist.co/settings/developer")! }
        return URL(string: "https://myanimelist.net/apiconfig")!
    }
}
