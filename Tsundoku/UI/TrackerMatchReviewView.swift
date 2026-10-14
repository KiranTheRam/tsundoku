import SwiftData
import SwiftUI

struct TrackerMatchReviewView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \TrackerMatchRecord.attemptedAt, order: .reverse) private var records: [TrackerMatchRecord]
    let serviceFilter: TrackerService?

    init(serviceFilter: TrackerService? = nil) {
        self.serviceFilter = serviceFilter
    }

    var body: some View {
        List {
            if reviewRecords.isEmpty, unsuccessfulRecords.isEmpty, ignoredRecords.isEmpty {
                ContentUnavailableView(
                    "No matches to review",
                    systemImage: "checkmark.circle",
                    description: Text("Automatic matches and future uncertain results will appear here.")
                )
                .listRowBackground(Color.clear)
            }

            if !reviewRecords.isEmpty {
                Section("Needs review") {
                    ForEach(reviewRecords) { record in
                        NavigationLink {
                            TrackerMatchReviewDetailView(record: record)
                        } label: {
                            TrackerMatchReviewRow(record: record)
                        }
                        openSeriesLink(for: record)
                    }
                }
            }

            if !unsuccessfulRecords.isEmpty {
                Section("No automatic match") {
                    ForEach(unsuccessfulRecords) { record in
                        NavigationLink {
                            TrackerMatchReviewDetailView(record: record)
                        } label: {
                            TrackerMatchReviewRow(record: record)
                        }
                        openSeriesLink(for: record)
                    }
                }
            }

            if !ignoredRecords.isEmpty {
                Section("Ignored") {
                    ForEach(ignoredRecords) { record in
                        NavigationLink {
                            TrackerMatchReviewDetailView(record: record)
                        } label: {
                            TrackerMatchReviewRow(record: record)
                        }
                        openSeriesLink(for: record)
                    }
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Review Matches")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Scan Again", systemImage: "arrow.clockwise") {
                    Task { await appState.scanTrackerLibrary(force: true) }
                }
            }
        }
    }

    @ViewBuilder
    private func openSeriesLink(for record: TrackerMatchRecord) -> some View {
        if let series = record.series {
            NavigationLink {
                SeriesDetailView(series: series)
            } label: {
                Label("Open Series", systemImage: "books.vertical")
                    .font(.subheadline)
            }
            .accessibilityLabel("Open series: \(record.seriesTitle)")
            .accessibilityIdentifier("tracker.openSeries.\(record.id)")
        }
    }

    private var activeRecords: [TrackerMatchRecord] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
        return records.filter {
            $0.serverID == serverID
                && (serviceFilter == nil || $0.service == serviceFilter?.rawValue)
        }
    }

    private var reviewRecords: [TrackerMatchRecord] {
        activeRecords.filter { $0.outcome.needsReview }
    }

    private var unsuccessfulRecords: [TrackerMatchRecord] {
        activeRecords.filter { $0.outcome == .noMatch || $0.outcome == .temporarilyFailed }
    }

    private var ignoredRecords: [TrackerMatchRecord] {
        activeRecords.filter { $0.outcome == .ignored }
    }
}

private struct TrackerMatchReviewRow: View {
    let record: TrackerMatchRecord

    var body: some View {
        HStack(spacing: 12) {
            if let series = record.series {
                RemotePosterView(series: series)
                    .frame(width: 44, height: 66)
                    .clipShape(.rect(cornerRadius: 6))
            } else {
                Image(systemName: "books.vertical")
                    .frame(width: 44, height: 66)
                    .background(.secondary.opacity(0.12), in: .rect(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(record.seriesTitle).lineLimit(2)
                Text("\(serviceTitle) · \(outcomeTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let candidate = displayedCandidate {
                    Text(candidate.media.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var displayedCandidate: TrackerMatchCandidate? {
        if let matchedMediaID = record.matchedMediaID {
            return record.candidates.first { $0.media.id == matchedMediaID }
        }
        return record.candidates.first
    }

    private var serviceTitle: String {
        TrackerService(rawValue: record.service)?.title ?? record.service
    }

    private var outcomeTitle: String {
        switch record.outcome {
        case .linked: "Linked"
        case .matchFoundNeedsProgressReview: "Progress review"
        case .matchFoundNeedsRuleReview: "Mapping review"
        case .ambiguous: "Choose a match"
        case .noMatch: "No match"
        case .temporarilyFailed: "Try again"
        case .ignored: "Ignored"
        }
    }
}

struct TrackerMatchReviewDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let record: TrackerMatchRecord

    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var resultMessage: String?
    @State private var showsManualSearch = false

    var body: some View {
        Form {
            if let series = record.series {
                Section("Kavita series") {
                    HStack(alignment: .top, spacing: 14) {
                        RemotePosterView(series: series)
                            .frame(width: 72, height: 108)
                            .clipShape(.rect(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(series.title).font(.headline)
                            if !series.alternateTitles.isEmpty {
                                Text(series.alternateTitles.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            metadataLine(
                                year: series.publicationYear,
                                format: "Manga",
                                authors: series.creators,
                                chapters: nil,
                                volumes: series.booksCount
                            )
                        }
                    }
                    NavigationLink {
                        SeriesDetailView(series: series)
                    } label: {
                        Label("Open Series", systemImage: "books.vertical")
                    }
                    .accessibilityIdentifier("tracker.reviewOpenSeries")
                }

                if record.outcome == .matchFoundNeedsProgressReview {
                    progressConflictSection(series: series)
                } else if record.outcome == .matchFoundNeedsRuleReview {
                    progressRuleReviewSection
                } else if record.outcome == .ignored {
                    Section {
                        Button("Reconsider this series", systemImage: "arrow.uturn.backward") {
                            reconsider()
                        }
                        .disabled(isWorking)
                    } footer: {
                        Text("Reconsidering reverses the explicit ignore decision and includes this series in the next scan.")
                    }
                } else {
                    candidateSections
                    Section {
                        Button("Search manually", systemImage: "magnifyingglass") {
                            showsManualSearch = true
                        }
                        Button("No suitable match", systemImage: "eye.slash") {
                            ignore()
                        }
                        .disabled(isWorking)
                    } footer: {
                        Text("Closing this screen keeps the item available. Only “No suitable match” explicitly ignores it.")
                    }
                }
            } else {
                ContentUnavailableView("Series unavailable", systemImage: "books.vertical")
            }

            if let resultMessage {
                Section {
                    Label(resultMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        }
        .themedScrollContent()
        .navigationTitle(service?.title ?? "Match Review")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsManualSearch) {
            if let series = record.series, let service {
                TrackerLinkView(
                    series: series,
                    initialService: service,
                    initialMedia: record.outcome == .matchFoundNeedsRuleReview ? selectedCandidate?.media : nil,
                    allowsServiceSelection: false
                ) { savedService, outcome in
                    guard savedService == service else { return }
                    do {
                        try appState.trackers.recordManualMatchOutcome(recordID: record.id, outcome: outcome)
                        switch outcome {
                        case .linked:
                            resultMessage = "The manual match was linked."
                        case .deferred:
                            resultMessage = "The link was saved. Progress will be checked after a complete live Kavita refresh."
                        case .reviewRequired:
                            resultMessage = "The link was saved for progress review. Nothing was overwritten."
                        case .ruleReviewRequired:
                            resultMessage = "The link was saved. Review its chapter or volume mapping before syncing."
                        }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .alert("Tracker match error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var candidateSections: some View {
        if record.candidates.isEmpty {
            Section {
                ContentUnavailableView(
                    record.outcome == .temporarilyFailed ? "Scan interrupted" : "No candidates found",
                    systemImage: record.outcome == .temporarilyFailed
                        ? "wifi.exclamationmark"
                        : "magnifyingglass"
                )
                if let lastError = record.lastError {
                    Text(lastError).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else {
            Section("Tracker candidates") {
                ForEach(record.candidates) { candidate in
                    candidateRow(candidate)
                }
            }
        }
    }

    private func candidateRow(_ candidate: TrackerMatchCandidate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                TrackerCandidateCover(url: candidate.media.coverURL)
                VStack(alignment: .leading, spacing: 4) {
                    Text(candidate.media.title).font(.headline)
                    let alternateTitles = candidate.media.allTitles.filter { $0 != candidate.media.title }
                    if !alternateTitles.isEmpty {
                        Text(alternateTitles.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    metadataLine(
                        year: candidate.media.year,
                        format: candidate.media.format,
                        authors: candidate.media.authors,
                        chapters: candidate.media.chapterCount,
                        volumes: candidate.media.volumeCount
                    )
                    Text("Confidence \(Int((candidate.score * 100).rounded()))%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(candidate.isStronglyContradicted ? .orange : .secondary)
                }
            }

            if !candidate.signals.isEmpty {
                Text(candidate.signals.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !candidate.contradictions.isEmpty {
                Label(candidate.contradictions.joined(separator: " · "), systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("Use this match") { accept(candidate) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                if let siteURL = candidate.media.siteURL {
                    Link("Open site", destination: siteURL)
                }
            }
        }
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private func progressConflictSection(series: Series) -> some View {
        Section("Progress review") {
            if let reconciliation {
                LabeledContent(
                    "Kavita",
                    value: progressDescription(
                        chapters: reconciliation.desiredChapterProgress,
                        volumes: reconciliation.desiredVolumeProgress,
                        status: reconciliation.desiredStatus
                    )
                )
                if let remote = reconciliation.remoteEntry {
                    LabeledContent(
                        service?.title ?? "Tracker",
                        value: progressDescription(
                            chapters: remote.chapterProgress,
                            volumes: remote.volumeProgress,
                            status: remote.status
                        )
                    )
                }
            }
            Text("The identity match is confident, but the tracker is ahead or its status conflicts. Nothing has been overwritten.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Use Kavita progress", systemImage: "arrow.up.circle") {
                resolveProgressConflict(useProviderProgress: true)
            }
            .disabled(isWorking)
            Button("Keep unlinked", systemImage: "link.badge.minus", role: .destructive) {
                resolveProgressConflict(useProviderProgress: false)
            }
            .disabled(isWorking)
        }
    }

    @ViewBuilder
    private var progressRuleReviewSection: some View {
        Section("Progress mapping") {
            Text("Tsundoku kept the tracker identity, but this Kavita catalog does not have one unambiguous chapter-or-volume shape. Nothing will be sent until you choose a mapping.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Choose progress mapping", systemImage: "arrow.triangle.branch") {
                showsManualSearch = true
            }
            .disabled(selectedCandidate == nil || isWorking)
            if let siteURL = selectedCandidate?.media.siteURL {
                Link("Open tracker entry", destination: siteURL)
            }
        }
    }

    private var service: TrackerService? { TrackerService(rawValue: record.service) }

    private var selectedCandidate: TrackerMatchCandidate? {
        if let matchedMediaID = record.matchedMediaID {
            return record.candidates.first { $0.media.id == matchedMediaID }
        }
        return record.candidates.first
    }

    private var reconciliation: TrackerLinkReconciliation? {
        let id = "\(record.serverID):\(record.seriesID):\(record.service)"
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.id == id })
        guard let link = try? appState.modelContainer.mainContext.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(TrackerLinkReconciliation.self, from: link.reconciliationPayload)
    }

    @ViewBuilder
    private func metadataLine(
        year: Int?,
        format: String?,
        authors: [String],
        chapters: Int?,
        volumes: Int?
    ) -> some View {
        let values = [
            year.map(String.init),
            format?.replacingOccurrences(of: "_", with: " ").capitalized,
            chapters.map { "\($0) chapters" },
            volumes.map { "\($0) volumes" }
        ].compactMap { $0 }
        if !values.isEmpty {
            Text(values.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if !authors.isEmpty {
            Text(authors.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func progressDescription(
        chapters: Int?,
        volumes: Int?,
        status: TrackerListStatus
    ) -> String {
        var parts: [String] = []
        if let chapters { parts.append("\(chapters) chapters") }
        if let volumes { parts.append("\(volumes) volumes") }
        parts.append(status.rawValue.capitalized)
        return parts.joined(separator: " · ")
    }

    private func accept(_ candidate: TrackerMatchCandidate) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let outcome = try await appState.trackers.acceptMatch(
                    recordID: record.id,
                    mediaID: candidate.media.id
                )
                switch outcome {
                case .linked:
                    resultMessage = "Linked to \(candidate.media.title)."
                    dismiss()
                case .reviewRequired:
                    resultMessage = "Identity linked. Review the progress difference before anything is written."
                case .ruleReviewRequired:
                    resultMessage = "Identity linked. Choose whether Kavita items represent chapters or volumes before anything is written."
                case .deferred:
                    resultMessage = "Match saved. A complete live Kavita refresh is required before linking."
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func ignore() {
        do {
            try appState.trackers.ignoreMatch(recordID: record.id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reconsider() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try appState.trackers.reconsiderMatch(recordID: record.id)
                await appState.scanTrackerLibrary(service: service, force: true)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func resolveProgressConflict(useProviderProgress: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await appState.trackers.resolveProgressConflict(
                    recordID: record.id,
                    useProviderProgress: useProviderProgress
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct TrackerCandidateCover: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .empty:
                ProgressView()
            case .failure:
                Image(systemName: "book.closed")
                    .foregroundStyle(.secondary)
            @unknown default:
                EmptyView()
            }
        }
        .frame(width: 56, height: 84)
        .background(.secondary.opacity(0.12))
        .clipShape(.rect(cornerRadius: 7))
    }
}
