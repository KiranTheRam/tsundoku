import Observation
import SwiftData
import SwiftUI

struct TrackerLinkView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let series: Series
    let onSaved: ((TrackerService, TrackerLinkOutcome) -> Void)?
    let allowsServiceSelection: Bool
    @State private var service: TrackerService = .aniList
    @State private var query: String
    @State private var searchState = TrackerSearchState()
    @State private var searchTask: Task<Void, Never>?
    @State private var selected: TrackerMedia?
    @State private var ruleKind = 0
    @State private var offset = 0
    @State private var errorMessage: String?
    @State private var savedMessage: String?
    @State private var isSaving = false

    init(
        series: Series,
        initialService: TrackerService = .aniList,
        allowsServiceSelection: Bool = true,
        onSaved: ((TrackerService, TrackerLinkOutcome) -> Void)? = nil
    ) {
        self.series = series
        self.onSaved = onSaved
        self.allowsServiceSelection = allowsServiceSelection
        _service = State(initialValue: initialService)
        _query = State(initialValue: series.title)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Linked trackers") {
                    ForEach(TrackerService.allCases) { tracker in
                        LabeledContent(tracker.title, value: appState.trackers.linkedMediaTitle(for: series, service: tracker) ?? "Not linked")
                    }
                    Text("Signing in connects the account. Link this series to its matching entry on each tracker once; the links then sync to your other devices.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if allowsServiceSelection {
                    Picker("Service", selection: $service) {
                        ForEach(TrackerService.allCases) { Text($0.title).tag($0) }
                    }
                } else {
                    LabeledContent("Service", value: service.title)
                }
                Section("Find entry") {
                    TextField("Title", text: $query)
                    Button("Search", systemImage: "magnifyingglass") { search() }
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searchState.isSearching)
                    if searchState.isSearching { ProgressView() }
                    ForEach(searchState.results) { media in
                        Button { selected = media } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(media.title)
                                    if let alternate = media.alternateTitle { Text(alternate).font(.caption).foregroundStyle(.secondary) }
                                    let details = [media.year.map(String.init), media.format]
                                        .compactMap { $0 }
                                        .joined(separator: " · ")
                                    if !details.isEmpty {
                                        Text(details).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let total = media.total { Text("\(total)").foregroundStyle(.secondary) }
                                if selected?.id == media.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                if let selected {
                    Section("Progress rule") {
                        Picker("Formula", selection: $ruleKind) {
                            Text("Highest book number").tag(0)
                            Text("Completed book count").tag(1)
                        }
                        Stepper("Offset: \(offset)", value: $offset, in: -100...100)
                        LabeledContent("Preview", value: "\(previewProgress)")
                        Text("\(selected.title) will receive chapter progress \(previewProgress). You can revise this mapping later.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let savedMessage {
                    Section {
                        Label(savedMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
            .themedScrollContent()
            .navigationTitle("Link Tracker")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(selected == nil || isSaving)
                }
            }
            .onChange(of: service) {
                selected = nil
                cancelSearch()
                savedMessage = nil
            }
            .onChange(of: query) {
                selected = nil
                cancelSearch()
            }
            .onDisappear { cancelSearch() }
            .alert("Tracker link error", isPresented: Binding(get: { errorMessage != nil || searchState.errorMessage != nil }, set: { if !$0 { errorMessage = nil; searchState.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? searchState.errorMessage ?? "") }
        }
        .presentationDetents([.large])
    }

    private var rule: TrackerProgressRule {
        ruleKind == 0 ? .bookNumber(offset: offset) : .completedBookCount(offset: offset)
    }

    private var previewProgress: Int {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        })
        let records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        let books = records.compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
            .filter { $0.seriesKey == series.key }
            .map { TrackerBookProgress(bookID: $0.key.remoteID, numberSort: $0.numberSort, completed: $0.completed) }
        return rule.progress(completedBooks: books)
    }

    private func search() {
        guard appState.trackers.connected.contains(service) else {
            errorMessage = "Connect \(service.title) in Settings first."
            return
        }
        selected = nil
        savedMessage = nil
        let requestedService = service
        let requestedQuery = query
        searchTask?.cancel()
        searchTask = Task {
            await searchState.search(service: requestedService, title: requestedQuery) { service, title in
                try await appState.trackers.search(service, title: title)
            }
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchState.reset()
    }

    private func save() {
        guard let selected else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let outcome = try await appState.trackers.link(
                    series: series,
                    service: service,
                    media: selected,
                    rule: rule
                )
                switch outcome {
                case .linked:
                    savedMessage = "\(service.title) linked to \(selected.title)."
                case .deferred:
                    savedMessage = "\(service.title) link saved. Progress will be reconciled after a complete live library refresh."
                case .reviewRequired:
                    savedMessage = "\(service.title) link saved for review because its progress is ahead of or conflicts with the content server. Nothing was overwritten."
                }
                onSaved?(service, outcome)
                self.selected = nil
            } catch { errorMessage = error.localizedDescription }
        }
    }
}


@MainActor @Observable
final class TrackerSearchState {
    private(set) var results: [TrackerMedia] = []
    private(set) var isSearching = false
    var errorMessage: String?
    @ObservationIgnored private var requestID: UUID?

    func reset() {
        requestID = nil
        results = []
        isSearching = false
        errorMessage = nil
    }

    func search(
        service: TrackerService,
        title: String,
        load: (TrackerService, String) async throws -> [TrackerMedia]
    ) async {
        guard !Task.isCancelled else { return }
        let id = UUID()
        requestID = id
        results = []
        errorMessage = nil
        isSearching = true
        defer { if requestID == id { isSearching = false } }
        do {
            let fetched = try await load(service, title)
            guard requestID == id, !Task.isCancelled else { return }
            results = fetched
        } catch {
            guard requestID == id, !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = error.localizedDescription
        }
    }
}
