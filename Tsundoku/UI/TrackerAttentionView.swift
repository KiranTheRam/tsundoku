import CoreData
import SwiftData
import SwiftUI
import UIKit

struct TrackerAttentionView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var serviceFilter: TrackerService?
    let seriesID: String?
    let showsAccounts: Bool
    @State private var expandedCategories: Set<TrackerAttentionCategory> = []
    @State private var route: TrackerAttentionRoute?
    @State private var mapping: TrackerAttentionMapping?
    @State private var resolutionScope: TrackerResolutionScope?
    @State private var pendingDiscard: TrackerPendingUpdateSummary?

    init(serviceFilter: TrackerService? = nil, seriesID: String? = nil, showsAccounts: Bool = false) {
        _serviceFilter = State(initialValue: serviceFilter)
        self.seriesID = seriesID
        self.showsAccounts = showsAccounts
    }

    private var groups: [TrackerAttentionSeries] {
        appState.trackers.attention.snapshot.groups.filter { group in
            group.services.contains { (serviceFilter == nil || $0.service == serviceFilter) && !$0.tasks.isEmpty }
        }
    }

    private var canScanLibrary: Bool {
        guard let profile = appState.activeProfile, profile.kind == .kavita,
              !appState.trackers.connected.isEmpty,
              !appState.trackers.isResolvingAttention else { return false }
        let isScanning = appState.trackers.libraryScanActivities.values.contains {
            if case .scanning = $0 { return true }
            return false
        }
        return !isScanning && appState.cachedLibraries(for: profile.id)
            .contains { !$0.unavailable && $0.contentType == .manga }
    }

    private var unassignedUpdates: [TrackerPendingUpdateSummary] {
        appState.trackers.attention.snapshot.unassigned.filter { serviceFilter == nil || $0.service == serviceFilter }
    }

    private func refreshAttention() async {
        await appState.trackers.attention.refresh(serverID: appState.activeProfile?.id.description,
            updates: appState.trackers.pendingUpdateSummaries())
    }

    private var matches: [TrackerMatchRecord] {
        (try? appState.modelContainer.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())) ?? []
    }
    private var links: [TrackerLinkRecord] {
        TrackerLinkRecord.authoritative((try? appState.modelContainer.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
    }

    var body: some View {
        let groups = groups
        List {
            if showsAccounts { TrackerAccountSections { route = .account($0) } }
            if seriesID == nil { resolutionSection(groups) }
            if let seriesID {
                if let group = groups.first(where: { $0.seriesID == seriesID }) {
                    seriesDetail(group)
                    resolutionSection([group])
                } else if !appState.trackers.attention.hasLoaded {
                    ProgressView("Loading tracker tasks…")
                } else {
                    ContentUnavailableView("Nothing left to resolve", systemImage: "checkmark.circle",
                        description: Text("This series has no remaining tracker tasks in this list."))
                }
            } else {
                if !appState.trackers.attention.hasLoaded && groups.isEmpty {
                    ProgressView("Loading tracker tasks…")
                } else if groups.isEmpty && unassignedUpdates.isEmpty {
                    ContentUnavailableView("No tracker tasks", systemImage: "checkmark.circle",
                        description: Text("Match decisions, file exceptions, and pending updates will appear here, grouped by series."))
                }
                if !unassignedUpdates.isEmpty {
                    Section {
                        ForEach(unassignedUpdates) { update in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(update.service.title) · Series unavailable")
                                Text(update.detail).font(.caption).foregroundStyle(.secondary)
                                updateActions(update)
                            }
                        }
                    } header: { Text("Unassigned updates") } footer: {
                        Text("These saved updates no longer have a series link. Their diagnostics and discard actions remain available.")
                    }
                }
                ForEach(TrackerAttentionCategory.allCases, id: \.rawValue) { category in
                    let items = groups.filter { $0.category(for: serviceFilter) == category }
                        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    if !items.isEmpty {
                        Section {
                            if category == .needsAttention {
                                seriesRows(items)
                            } else {
                                DisclosureGroup(isExpanded: categoryBinding(category)) {
                                    seriesRows(items)
                                } label: {
                                    Text("\(category.title) · \(items.count) series")
                                        .accessibilityIdentifier("tracker.category.\(category == .waiting ? "waiting" : "skipped")")
                                }
                            }
                        } header: {
                            if category == .needsAttention { Text("Needs attention · \(items.count) series") }
                        }
                    }
                }
            }
        }
        .themedScrollContent()
        .navigationTitle(seriesID == nil ? (showsAccounts ? "Trackers" : "Needs attention") : "Series tracking")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if seriesID == nil {
                        Picker("Tracker", selection: $serviceFilter) {
                            Text("All trackers").tag(TrackerService?.none)
                            ForEach(TrackerService.allCases) { service in
                                Text(service.title).tag(TrackerService?.some(service))
                            }
                        }
                        Divider()
                        Button("Scan again", systemImage: "arrow.clockwise") {
                            Task { await appState.scanTrackerLibrary(service: serviceFilter, force: true) }
                        }
                        .disabled(!canScanLibrary)
                    } else if let seriesID, groups.first(where: { $0.seriesID == seriesID })?.series != nil {
                        Button("Open Series", systemImage: "books.vertical") { route = .series(seriesID) }
                    }
                } label: {
                    if seriesID == nil && !dynamicTypeSize.isAccessibilitySize {
                        Text(serviceFilter?.title ?? "All trackers")
                    } else { Image(systemName: "ellipsis") }
                }
                .accessibilityLabel(seriesID == nil ? "Filter trackers and more" : "More")
                .accessibilityValue(serviceFilter?.title ?? "All trackers")
                .accessibilityIdentifier(seriesID == nil ? "tracker.filter" : "tracker.seriesMore")
            }
        }
        .task { if showsAccounts { await appState.trackers.refreshConnections(force: false) } }
        .task(id: appState.activeProfile?.id) { await refreshAttention() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
            .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)) { _ in
                Task { await refreshAttention() }
            }
        .onChange(of: serviceFilter) { expandedCategories = [] }
        .navigationDestination(item: $route) { route in
            switch route {
            case .match(let id):
                if let record = matches.first(where: { $0.id == id }) {
                    TrackerMatchReviewDetailView(record: record)
                } else { ContentUnavailableView("Review resolved", systemImage: "checkmark.circle") }
            case .progress(let id): TrackerAttentionProgressView(linkID: id)
            case .account(let service): TrackerServiceSettingsView(service: service)
            case .series(let id):
                if let series = groups.first(where: { $0.seriesID == id })?.series { SeriesDetailView(series: series) }
                else { ContentUnavailableView("Series unavailable", systemImage: "books.vertical") }
            }
        }
        .sheet(item: $resolutionScope) { scope in
            TrackerResolutionSheet(scope: scope)
        }
        .sheet(item: $mapping) { destination in
            TrackerLinkView(series: destination.series, initialService: destination.service,
                initialMedia: destination.media, allowsServiceSelection: false, focusesOnMapping: true) { _, outcome in
                if let id = destination.matchID {
                    do { try appState.trackers.recordManualMatchOutcome(recordID: id, outcome: outcome) }
                    catch { appState.trackers.announceManualFailure("Couldn’t update review", error: error) }
                }
            }
        }
        .confirmationDialog("Discard pending tracker update?", isPresented: Binding(
            get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
            presenting: pendingDiscard) { update in
            Button("Discard Pending Update", role: .destructive) {
                do { try appState.trackers.discardPendingMutation(id: update.id) }
                catch { appState.trackers.announceManualFailure("Couldn’t discard update", error: error) }
                pendingDiscard = nil
            }
            Button("Cancel", role: .cancel) { pendingDiscard = nil }
        } message: { update in
            Text("This removes only the queued \(update.service.title) update for \(update.title). Content-server progress and the remote entry stay unchanged. Future reading may create another update.")
        }
    }

    @ViewBuilder
    private func resolutionSection(_ groups: [TrackerAttentionSeries]) -> some View {
        if let serverID = appState.activeProfile?.id.description {
            let scope = TrackerResolutionScope(serverID: serverID, service: serviceFilter, seriesID: seriesID)
            if appState.trackers.isResolvingAttention {
                TrackerResolutionActivitySection()
            } else {
                if let report = appState.trackers.resolutionReport, report.scope == scope {
                    Section {
                        Text(report.summary).font(.subheadline)
                            .accessibilityIdentifier("tracker.resolutionResult")
                        ForEach(report.reconnect.sorted { $0.rawValue < $1.rawValue }) { service in
                            Button("Reconnect \(service.title)", systemImage: "person.crop.circle.badge.exclamationmark") {
                                route = .account(service)
                            }
                        }
                    }
                }
                let actionable = groups.contains { group in
                    (seriesID == nil || group.seriesID == seriesID) && group.services.contains { row in
                        (serviceFilter == nil || row.service == serviceFilter)
                            && row.tasks.contains { $0.category == .needsAttention }
                    }
                } || (seriesID == nil && unassignedUpdates.contains { !$0.canRetry })
                let canResume = appState.trackers.pendingResolutionScope == scope
                if actionable || canResume {
                    Section {
                        Button(canResume ? "Resume resolving" : seriesID == nil ? "Resolve all for me" : "Resolve for me", systemImage: "wand.and.stars") {
                            resolutionScope = scope
                        }
                        .accessibilityIdentifier("tracker.resolveForMe")
                    } footer: {
                        Text(canResume ? "Resolution was interrupted. Continue the remaining batch with your saved choices."
                            : "Choose plausible matches and leave uncertain files unlinked. Conflicting tracker entries are preserved.")
                    }
                }
            }
        }
    }

    private func categoryBinding(_ category: TrackerAttentionCategory) -> Binding<Bool> {
        Binding(get: { expandedCategories.contains(category) }, set: { expanded in
            if expanded { expandedCategories.insert(category) } else { expandedCategories.remove(category) }
        })
    }

    @ViewBuilder
    private func seriesRows(_ items: [TrackerAttentionSeries]) -> some View {
        ForEach(items) { group in
            NavigationLink {
                TrackerAttentionView(serviceFilter: serviceFilter, seriesID: group.seriesID)
            } label: {
                TrackerAttentionSeriesRow(group: group, serviceFilter: serviceFilter)
            }
            .accessibilityIdentifier("tracker.attentionSeries.\(group.seriesID)")
        }
    }

    @ViewBuilder
    private func seriesDetail(_ group: TrackerAttentionSeries) -> some View {
        Section {
            Text(group.title).font(.headline)
            if group.series == nil {
                Text("This series is missing from the cache. Refresh its library to restore navigation and mapping.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        ForEach(group.services) { service in
            Section(service.service.title) {
                Text(service.status).font(.subheadline).foregroundStyle(.secondary)
                if service.tasks.isEmpty {
                    Label("No action needed", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                ForEach(service.tasks) { task in
                    taskRow(task, group: group, service: service.service)
                        .disabled(appState.trackers.isResolvingAttention)
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ task: TrackerAttentionTask, group: TrackerAttentionSeries, service: TrackerService) -> some View {
        if case .update(let update) = task.action {
            VStack(alignment: .leading, spacing: 8) {
                taskLabel(task)
                updateActions(update)
            }
        } else if case .refresh = task.action, let series = group.series {
            NavigationLink { SeriesDetailView(series: series) } label: { taskLabel(task) }
        } else {
            Button {
                switch task.action {
                case .match(let id): route = .match(id)
                case .progress(let id): route = .progress(id)
                case .mapping(let id): openMapping(id, group: group, service: service)
                case .refresh: break
                case .update: break
                }
            } label: { taskLabel(task) }
            .buttonStyle(.plain)
            .disabled(group.series == nil && isSeriesAction(task))
            .accessibilityIdentifier("tracker.attentionTask.\(task.id)")
        }
    }

    private func taskLabel(_ task: TrackerAttentionTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(task.title, systemImage: task.category == .needsAttention ? "exclamationmark.circle" : "clock")
                .foregroundStyle(task.category == .needsAttention ? Color.accentColor : Color.secondary)
            if let detail = task.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func updateActions(_ update: TrackerPendingUpdateSummary) -> some View {
        Menu("More", systemImage: "ellipsis.circle") {
            if update.canRetry {
                Button("Retry now", systemImage: "arrow.clockwise") {
                    Task { await appState.trackers.retryPendingMutation(id: update.id) }
                }
            } else if update.needsReconnect {
                Button("Reconnect \(update.service.title)", systemImage: "person.crop.circle") { route = .account(update.service) }
            } else if update.seriesID != nil {
                Button("Review link", systemImage: "slider.horizontal.3") {
                    if let group = groups.first(where: { $0.seriesID == update.seriesID }),
                       let link = links.first(where: {
                           $0.serverID == group.serverID && $0.seriesID == group.seriesID && $0.service == update.service.rawValue
                       }) { openMapping(link.id, group: group, service: update.service) }
                }
            }
            Button("Copy diagnostics", systemImage: "doc.on.doc") { UIPasteboard.general.string = update.diagnostics }
            Button("Discard pending update", systemImage: "trash", role: .destructive) { pendingDiscard = update }
        }
        .accessibilityIdentifier("tracker.updateMore.\(update.id)")
    }

    private func isSeriesAction(_ task: TrackerAttentionTask) -> Bool {
        switch task.action {
        case .mapping, .refresh: true
        default: false
        }
    }

    private func openMapping(_ id: String, group: TrackerAttentionSeries, service: TrackerService) {
        guard let series = group.series, let link = links.first(where: { $0.id == id }) else { return }
        mapping = TrackerAttentionMapping(id: id, series: series, service: service,
            media: TrackerMedia(id: link.mediaID, title: link.mediaTitle, alternateTitle: nil,
                total: link.mediaChapterCount, chapterCount: link.mediaChapterCount, volumeCount: link.mediaVolumeCount),
            matchID: matches.first {
                $0.serverID == group.serverID && $0.seriesID == group.seriesID && $0.service == service.rawValue
            }?.id)
    }
}

private struct TrackerAttentionSeriesRow: View {
    let group: TrackerAttentionSeries
    let serviceFilter: TrackerService?

    private var summary: String {
        let tasks = group.services.filter { serviceFilter == nil || $0.service == serviceFilter }.flatMap(\.tasks)
            .filter { $0.category == group.category(for: serviceFilter) }
        let titles = tasks.map(\.title)
        guard let first = titles.first else { return "No action needed" }
        let more = Set(titles).count - 1
        return more > 0 ? "\(first) · \(more) more" : first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let series = group.series {
                RemotePosterView(series: series).frame(width: 44, height: 66)
                    .clipShape(.rect(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(group.title).font(.headline)
                TrackerAttentionServiceIndicators(services: group.services)
                Text(summary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TrackerAttentionServiceIndicators: View {
    let services: [TrackerAttentionService]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { indicators }
            VStack(alignment: .leading, spacing: 5) { indicators }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var indicators: some View {
        ForEach(services) { service in
            let category = service.tasks.map(\.category).min { $0.rawValue < $1.rawValue }
            Label(service.service.title, systemImage: category == .needsAttention ? "exclamationmark.circle"
                : category == .waiting ? "clock" : category == .ignored ? "minus.circle" : "checkmark.circle")
                .accessibilityLabel("\(service.service.title): \(category?.title ?? "Up to date")")
        }
    }
}

private enum TrackerAttentionRoute: Hashable, Identifiable {
    case match(String), progress(String), account(TrackerService), series(String)
    var id: String {
        switch self {
        case .match(let id): "match:\(id)"
        case .progress(let id): "progress:\(id)"
        case .account(let service): "account:\(service.rawValue)"
        case .series(let id): "series:\(id)"
        }
    }
}

private struct TrackerAttentionMapping: Identifiable {
    let id: String
    let series: Series
    let service: TrackerService
    let media: TrackerMedia
    let matchID: String?
}

private struct TrackerAttentionProgressView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Query private var links: [TrackerLinkRecord]
    let linkID: String
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            if let link = links.first(where: { $0.id == linkID }),
               let comparison = try? JSONDecoder().decode(TrackerLinkReconciliation.self, from: link.reconciliationPayload) {
                Section(link.mediaTitle) {
                    LabeledContent("Content server", value: progress(comparison.desiredChapterProgress,
                        comparison.desiredVolumeProgress, comparison.desiredStatus))
                    if let remote = comparison.remoteEntry {
                        LabeledContent(TrackerService(rawValue: link.service)?.title ?? "Tracker",
                            value: progress(remote.chapterProgress, remote.volumeProgress, remote.status))
                    }
                    Text("The tracker is ahead or its status conflicts. Nothing has been overwritten.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Use content-server progress", systemImage: "arrow.up.circle") { resolve(true) }
                    Button("Keep unlinked", systemImage: "link.badge.minus", role: .destructive) { resolve(false) }
                }
            } else {
                ContentUnavailableView("Comparison unavailable", systemImage: "exclamationmark.circle",
                    description: Text("Open the series to refresh its saved tracker comparison."))
            }
            if isWorking { ProgressView("Resolving progress…") }
        }
        .disabled(isWorking)
        .themedScrollContent()
        .navigationTitle("Progress difference")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t resolve progress", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func progress(_ chapters: Int?, _ volumes: Int?, _ status: TrackerListStatus) -> String {
        [chapters.map { "\($0) chapters" }, volumes.map { "\($0) volumes" }, status.rawValue.capitalized]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func resolve(_ useProviderProgress: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await appState.trackers.resolveLinkedProgressConflict(linkID: linkID, useProviderProgress: useProviderProgress)
                appState.trackers.announceManualSuccess("Progress review saved",
                    detail: useProviderProgress ? "Content-server progress will be used." : "The remote tracker entry was kept unchanged.")
                dismiss()
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
