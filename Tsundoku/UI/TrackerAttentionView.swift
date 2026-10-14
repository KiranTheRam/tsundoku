import SwiftData
import SwiftUI
import UIKit

struct TrackerAttentionView: View {
    @Environment(AppState.self) private var appState
    @Query private var matches: [TrackerMatchRecord]
    @Query private var links: [TrackerLinkRecord]
    @Query private var mutations: [TrackerMutationRecord]
    @Query private var cachedSeries: [CachedSeriesRecord]
    @Query private var cachedBooks: [CachedBookRecord]
    let serviceFilter: TrackerService?
    let seriesID: String?
    @State private var route: TrackerAttentionRoute?
    @State private var mapping: TrackerAttentionMapping?
    @State private var resolutionScope: TrackerResolutionScope?
    @State private var pendingDiscard: TrackerPendingUpdateSummary?

    init(serviceFilter: TrackerService? = nil, seriesID: String? = nil) {
        self.serviceFilter = serviceFilter
        self.seriesID = seriesID
    }

    private var groups: [TrackerAttentionSeries] {
        // Observe mutation records even though the engine supplies their
        // redacted, user-facing summaries.
        _ = mutations.count
        return TrackerAttentionBuilder.groups(serverID: appState.activeProfile?.id.description,
            serviceFilter: serviceFilter, matches: matches, links: links,
            updates: appState.trackers.pendingUpdateSummaries(),
            series: cachedSeries.filter { $0.serverID == appState.activeProfile?.id.description }
                .compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) },
            books: cachedBooks.filter { $0.serverID == appState.activeProfile?.id.description }
                .compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) })
    }

    private var unassignedUpdates: [TrackerPendingUpdateSummary] {
        appState.trackers.pendingUpdateSummaries().filter {
            $0.serverID == nil && (serviceFilter == nil || $0.service == serviceFilter)
        }
    }

    var body: some View {
        let groups = groups
        List {
            resolutionSection(groups)
            if let seriesID {
                if let group = groups.first(where: { $0.seriesID == seriesID }) {
                    seriesDetail(group)
                } else {
                    ContentUnavailableView("Nothing left to resolve", systemImage: "checkmark.circle",
                        description: Text("This series has no remaining tracker tasks in this list."))
                }
            } else {
                if groups.isEmpty && unassignedUpdates.isEmpty {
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
                    let items = groups.filter { $0.category == category }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { group in
                                NavigationLink {
                                    TrackerAttentionView(serviceFilter: serviceFilter, seriesID: group.seriesID)
                                } label: {
                                    TrackerAttentionSeriesRow(group: group)
                                }
                                .accessibilityIdentifier("tracker.attentionSeries.\(group.seriesID)")
                            }
                        } header: {
                            Text("\(category.title) · \(items.count) series")
                        }
                    }
                }
            }
        }
        .themedScrollContent()
        .navigationTitle(seriesID == nil ? "Needs attention" : "Series tracker tasks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if seriesID == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Scan again", systemImage: "arrow.clockwise") {
                            Task { await appState.scanTrackerLibrary(service: serviceFilter, force: true) }
                        }
                        .disabled(appState.trackers.connected.isEmpty || appState.trackers.resolutionActivity != nil)
                    }
                }
            }
        }
        .navigationDestination(item: $route) { route in
            switch route {
            case .match(let id):
                if let record = matches.first(where: { $0.id == id }) {
                    TrackerMatchReviewDetailView(record: record)
                } else { ContentUnavailableView("Review resolved", systemImage: "checkmark.circle") }
            case .progress(let id): TrackerAttentionProgressView(linkID: id)
            case .account(let service): TrackerServiceSettingsView(service: service)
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
            if let activity = appState.trackers.resolutionActivity {
                Section {
                    HStack {
                        ProgressView()
                        Text("Resolving \(activity.processed) of \(activity.total)…")
                    }
                    Text(activity.title).font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: Double(activity.processed), total: Double(max(1, activity.total)))
                }
                .accessibilityIdentifier("tracker.resolutionActivity")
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
                if actionable {
                    Section {
                        Button(seriesID == nil ? "Resolve all for me" : "Resolve for me", systemImage: "wand.and.stars") {
                            resolutionScope = scope
                        }
                        .accessibilityIdentifier("tracker.resolveForMe")
                    } footer: {
                        Text("Choose plausible matches and leave uncertain files unlinked. Conflicting tracker entries are preserved.")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func seriesDetail(_ group: TrackerAttentionSeries) -> some View {
        Section {
            Text(group.title).font(.headline)
            if let series = group.series {
                NavigationLink { SeriesDetailView(series: series) } label: {
                    Label("Open Series", systemImage: "books.vertical")
                }
            } else {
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
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ task: TrackerAttentionTask, group: TrackerAttentionSeries, service: TrackerService) -> some View {
        if case .update(let update) = task.action {
            VStack(alignment: .leading, spacing: 8) {
                taskLabel(task)
                ViewThatFits(in: .horizontal) {
                    HStack { updateActions(update) }
                    VStack(alignment: .leading) { updateActions(update) }
                }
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

    @ViewBuilder
    private func updateActions(_ update: TrackerPendingUpdateSummary) -> some View {
        if update.canRetry {
            Button("Retry now") { Task { await appState.trackers.retryPendingMutation(id: update.id) } }
        } else if !update.needsReconnect && update.seriesID != nil {
            Button("Review link") {
                if let group = groups.first(where: { $0.seriesID == update.seriesID }),
                   let link = links.first(where: {
                       $0.serverID == group.serverID && $0.seriesID == group.seriesID && $0.service == update.service.rawValue
                   }) { openMapping(link.id, group: group, service: update.service) }
            }
        }
        if update.needsReconnect {
            Button("Reconnect") { route = .account(update.service) }
        }
        Menu("More", systemImage: "ellipsis.circle") {
            Button("Copy diagnostics", systemImage: "doc.on.doc") { UIPasteboard.general.string = update.diagnostics }
            Button("Discard pending update", systemImage: "trash", role: .destructive) { pendingDiscard = update }
        }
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
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let series = group.series {
                RemotePosterView(series: series).frame(width: 44, height: 66)
                    .clipShape(.rect(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(group.title).font(.headline)
                ForEach(group.services) { service in
                    if !service.tasks.isEmpty {
                        Text(service.service.title).font(.caption.weight(.semibold))
                        Text(service.tasks.map(\.title).joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private enum TrackerAttentionRoute: Hashable, Identifiable {
    case match(String), progress(String), account(TrackerService)
    var id: String {
        switch self {
        case .match(let id): "match:\(id)"
        case .progress(let id): "progress:\(id)"
        case .account(let service): "account:\(service.rawValue)"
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
