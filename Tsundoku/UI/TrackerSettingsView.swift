import SwiftData
import SwiftUI
import UIKit

struct TrackerSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var mutations: [TrackerMutationRecord]
    @Query private var links: [TrackerLinkRecord]
    @Query(sort: \TrackerMatchRecord.attemptedAt, order: .reverse) private var matchRecords: [TrackerMatchRecord]
    @State private var selectedMapping: TrackerMappingDestination?
    @State private var pendingDiscard: TrackerPendingUpdateSummary?

    var body: some View {
        List {
            Section {
                ForEach(TrackerService.allCases) { service in
                    serviceCard(service)
                }
            } header: {
                Text("Accounts")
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
                            selectedMapping = mappingDestination(for: link)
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

            if !pendingUpdates.isEmpty {
                Section {
                    ForEach(pendingUpdates) { update in
                        pendingUpdateRow(update)
                    }
                } header: {
                    Text("Sync activity")
                } footer: {
                    Text("Tracker updates are separate from Kavita and Komga progress. Reading and content-server sync remain available while a tracker is offline.")
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Trackers")
        .task { await appState.trackers.refreshConnections(force: false) }
        .sheet(item: $selectedMapping) { destination in
            TrackerLinkView(
                series: destination.series,
                initialService: destination.service,
                initialMedia: destination.media,
                allowsServiceSelection: false
            )
        }
        .confirmationDialog(
            "Discard pending tracker update?",
            isPresented: Binding(
                get: { pendingDiscard != nil },
                set: { if !$0 { pendingDiscard = nil } }
            ),
            presenting: pendingDiscard
        ) { update in
            Button("Discard Pending Update", role: .destructive) {
                do {
                    try appState.trackers.discardPendingMutation(id: update.id)
                } catch {
                    appState.trackers.announceManualFailure("Couldn’t discard update", error: error)
                }
                pendingDiscard = nil
            }
            Button("Cancel", role: .cancel) { pendingDiscard = nil }
        } message: { update in
            Text("This removes only the queued \(update.service.title) update for \(update.title). It does not change content-server progress or reset the remote tracker entry. Future reading may create a new update.")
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
                        Text(service.title).font(.headline)
                    }
                    connectionDetails(service: service, presentation: presentation)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    serviceIcon(service)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(service.title).font(.headline)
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
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    serviceActions(service: service, presentation: presentation, counts: counts)
                }
            } else {
                HStack {
                    serviceActions(service: service, presentation: presentation, counts: counts)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func serviceIcon(_ service: TrackerService) -> some View {
        Image(systemName: service.symbol)
            .font(.title2)
            .frame(width: 32)
            .foregroundStyle(.tint)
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
        Label("\(counts.linked) linked", systemImage: "link")
        Label("\(counts.pending) pending", systemImage: "clock")
        Label("\(counts.review) review", systemImage: "exclamationmark.bubble")
    }

    @ViewBuilder
    private func serviceActions(
        service: TrackerService,
        presentation: TrackerConnectionPresentation,
        counts: TrackerServiceCounts
    ) -> some View {
        primaryAction(service: service, presentation: presentation)
        if !dynamicTypeSize.isAccessibilitySize { Spacer() }
        if counts.review > 0 {
            NavigationLink("Review \(counts.review)") {
                TrackerMatchReviewView(serviceFilter: service)
            }
        }
    }

    @ViewBuilder
    private func primaryAction(
        service: TrackerService,
        presentation: TrackerConnectionPresentation
    ) -> some View {
        switch presentation.primaryAction {
        case .connect:
            Button("Connect") { connect(service) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("tracker.connect.\(service.rawValue)")
        case .reconnect:
            Button("Reconnect") { connect(service) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("tracker.reconnect.\(service.rawValue)")
        case .retry:
            Button("Retry") { retryConnection(service) }
                .buttonStyle(.borderedProminent)
        case .manage:
            NavigationLink("Manage") { TrackerServiceSettingsView(service: service) }
                .buttonStyle(.bordered)
        case .none:
            NavigationLink("Details") { TrackerServiceSettingsView(service: service) }
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func pendingUpdateRow(_ update: TrackerPendingUpdateSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let series = update.series {
                NavigationLink {
                    SeriesDetailView(series: series)
                } label: {
                    pendingUpdateLabel(update, showsChevron: true)
                }
            } else {
                pendingUpdateLabel(update, showsChevron: false)
            }
            HStack {
                if update.canRetry {
                    Button("Retry now") {
                        Task { await appState.trackers.retryPendingMutation(id: update.id) }
                    }
                }
                if update.needsReconnect {
                    NavigationLink("Reconnect") {
                        TrackerServiceSettingsView(service: update.service)
                    }
                }
                Spacer()
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Copy diagnostics", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = update.diagnostics
                    }
                    Button("Discard pending update", systemImage: "trash", role: .destructive) {
                        pendingDiscard = update
                    }
                }
            }
            .font(.subheadline)
        }
        .padding(.vertical, 3)
    }

    private func pendingUpdateLabel(
        _ update: TrackerPendingUpdateSummary,
        showsChevron: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: update.needsReconnect ? "person.crop.circle.badge.exclamationmark" : "clock.arrow.trianglehead.2.counterclockwise.rotate.90")
                .foregroundStyle(update.needsReconnect ? Color.orange : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(update.title) · \(update.service.title)")
                Text(update.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func connect(_ service: TrackerService) {
        Task {
            do {
                let account = try await appState.trackers.connect(service)
                appState.trackers.announceManualSuccess(
                    "Connected to \(service.title)",
                    detail: "Verified as \(account)."
                )
            } catch is CancellationError {
                return
            } catch {
                appState.trackers.announceManualFailure("Couldn’t connect \(service.title)", error: error)
            }
        }
    }

    private func retryConnection(_ service: TrackerService) {
        Task {
            do {
                let account = try await appState.trackers.testConnection(service)
                appState.trackers.announceManualSuccess(
                    "\(service.title) is available",
                    detail: "Verified as \(account)."
                )
            } catch {
                appState.trackers.announceManualFailure("\(service.title) is still unavailable", error: error)
            }
        }
    }

    private var pendingUpdates: [TrackerPendingUpdateSummary] {
        appState.trackers.pendingUpdateSummaries()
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

    private func mappingDestination(for link: TrackerLinkRecord) -> TrackerMappingDestination? {
        guard let series = series(for: link), let service = TrackerService(rawValue: link.service) else {
            appState.trackers.announceManualFailure(
                "Series unavailable",
                error: TrackerClientError.validation("Refresh the library and try again.")
            )
            return nil
        }
        return TrackerMappingDestination(
            id: link.id,
            series: series,
            service: service,
            media: TrackerMedia(
                id: link.mediaID,
                title: link.mediaTitle,
                alternateTitle: nil,
                total: link.mediaChapterCount,
                chapterCount: link.mediaChapterCount,
                volumeCount: link.mediaVolumeCount
            )
        )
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

private struct TrackerMappingDestination: Identifiable {
    let id: String
    let series: Series
    let service: TrackerService
    let media: TrackerMedia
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
        case .rateLimited:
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
