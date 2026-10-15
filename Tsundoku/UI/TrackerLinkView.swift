import Observation
import SwiftData
import SwiftUI

struct TrackerLinkView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let series: Series
    let onSaved: ((TrackerService, TrackerLinkOutcome) -> Void)?
    let allowsServiceSelection: Bool
    let focusesOnMapping: Bool
    @State private var service: TrackerService = .aniList
    @State private var query: String
    @State private var searchState = TrackerSearchState()
    @State private var searchTask: Task<Void, Never>?
    @State private var selected: TrackerMedia?
    @State private var mappingKind: TrackerLinkMappingKind = .automatic
    @State private var formula: TrackerLinkFormula = .bookNumber
    @State private var offset = 0
    @State private var customMappings: [String: TrackerManualItemProgress] = [:]
    @State private var automaticallyExcludeUnrecognizedFiles = false
    @State private var didLoadRule = false
    @State private var errorMessage: String?
    @State private var savedMessage: String?
    @State private var isSaving = false
    @State private var isLoadingMedia = false
    @State private var mediaNotice: String?
    @State private var mediaRequestID: UUID?
    @State private var isRecoveringConnection = false
    @State private var pendingUnlink: TrackerLinkDetail?
    @State private var isChoosingEntry = false
    @State private var isAdvancedExpanded = false

    init(
        series: Series,
        initialService: TrackerService = .aniList,
        initialMedia: TrackerMedia? = nil,
        allowsServiceSelection: Bool = true,
        focusesOnMapping: Bool = false,
        onSaved: ((TrackerService, TrackerLinkOutcome) -> Void)? = nil
    ) {
        self.series = series
        self.onSaved = onSaved
        self.allowsServiceSelection = allowsServiceSelection
        self.focusesOnMapping = focusesOnMapping
        _service = State(initialValue: initialService)
        _query = State(initialValue: series.title)
        _selected = State(initialValue: initialMedia)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if allowsServiceSelection {
                        Picker("Tracker", selection: $service) {
                            ForEach(TrackerService.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("tracker.linkService")
                    }
                    Text(selected?.title ?? series.title).font(.headline)
                    if let selected, selected.title != series.title {
                        Text("For \(series.title)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let detail = linkDetails.first(where: { $0.service == service }), selected?.id == detail.mediaID {
                        Text(detail.stateDescription).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    if !allowsServiceSelection { Text(service.title) }
                }
                if !appState.trackers.connectionState(for: service).isConnected {
                    connectionRecoverySection
                }
                if isChoosingEntry || (selected == nil && !focusesOnMapping) {
                    entrySearchSection
                }
                if let selected {
                    progressMappingSection(for: selected)
                    advancedMappingSection(for: selected)
                }
                if let savedMessage {
                    Section {
                        Label(savedMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
            .themedScrollContent()
            .disabled(isSaving)
            .overlay {
                if isSaving {
                    ProgressView("Saving link…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityIdentifier("tracker.linkSaving")
                }
            }
            .navigationTitle(focusesOnMapping ? "Progress mapping" : linkDetails.isEmpty ? "Link tracker" : "Manage trackers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if selected != nil || linkDetails.contains(where: { $0.service == service }) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("More", systemImage: "ellipsis") {
                            Button("Change match", systemImage: "magnifyingglass") {
                                isChoosingEntry = true
                                selected = nil
                                searchState.reset()
                            }
                            if let detail = linkDetails.first(where: { $0.service == service }) {
                                Button("Unlink \(service.title)", systemImage: "link.badge.minus", role: .destructive) {
                                    pendingUnlink = detail
                                }
                            }
                        }
                        .disabled(isSaving)
                        .accessibilityIdentifier("tracker.linkMore")
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        if isSaving {
                            ProgressView()
                                .accessibilityLabel("Saving link")
                        } else {
                            Text("Save")
                        }
                    }
                        .disabled(
                            selected == nil
                                || isSaving
                                || isLoadingMedia
                                || (mappingKind != .disabled && !previewEvaluation.canPublish)
                        )
                }
            }
            .onChange(of: service) {
                selected = nil
                didLoadRule = false
                cancelSearch()
                savedMessage = nil
                isChoosingEntry = false
                isAdvancedExpanded = false
                loadRuleSuggestionIfNeeded()
            }
            .onChange(of: query) {
                selected = nil
                cancelSearch()
            }
            .onAppear { loadRuleSuggestionIfNeeded() }
            .task(id: selected.map { "\(service.rawValue):\($0.id)" }) {
                await refreshSelectedMedia()
            }
            .onDisappear { cancelSearch() }
            .alert("Tracker link error", isPresented: Binding(get: { errorMessage != nil || searchState.errorMessage != nil }, set: { if !$0 { errorMessage = nil; searchState.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? searchState.errorMessage ?? "") }
            .confirmationDialog(
                "Unlink from tracker?",
                isPresented: Binding(
                    get: { pendingUnlink != nil },
                    set: { if !$0 { pendingUnlink = nil } }
                ),
                presenting: pendingUnlink
            ) { detail in
                Button("Unlink \(detail.service.title)", role: .destructive) {
                    unlink(detail.service)
                }
                Button("Cancel", role: .cancel) { pendingUnlink = nil }
            } message: { detail in
                Text("Removes this \(detail.service.title) link and its pending updates. Your tracker entry, reading progress, and other links are kept.")
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isSaving)
        .overlay(alignment: .top) {
            if let notice = appState.trackers.syncNotice {
                TrackerSyncToast(notice: notice)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: appState.trackers.syncNotice)
    }

    @ViewBuilder
    private var entrySearchSection: some View {
        Section("Find entry") {
            TextField("Title", text: $query)
            Button("Search", systemImage: "magnifyingglass") { search() }
                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searchState.isSearching)
            if searchState.isSearching { ProgressView() }
            ForEach(searchState.results) { media in
                Button { selected = media; isChoosingEntry = false } label: {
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
    }

    @ViewBuilder
    private var connectionRecoverySection: some View {
        let presentation = TrackerConnectionPresentation.make(
            service: service,
            state: appState.trackers.connectionState(for: service)
        )
        Section("Connection") {
            Label(presentation.status, systemImage: presentation.symbol)
            if let detail = presentation.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            switch presentation.primaryAction {
            case .connect:
                Button("Connect \(service.title)") { recoverConnection(connect: true) }
                    .disabled(isRecoveringConnection)
            case .reconnect:
                Button("Reconnect \(service.title)") { recoverConnection(connect: true) }
                    .disabled(isRecoveringConnection)
            case .retry:
                Button("Retry connection") { recoverConnection(connect: false) }
                    .disabled(isRecoveringConnection)
            case .manage, .none:
                EmptyView()
            }
        }
    }

    private var rule: TrackerProgressRule {
        switch (mappingKind, formula) {
        case (.chapter, .bookNumber): .chaptersFromBookNumber(offset: offset)
        case (.chapter, .completedItemCount): .chaptersFromCompletedItemCount(offset: offset)
        case (.volume, .bookNumber): .volumesFromBookNumber(offset: offset)
        case (.volume, .completedItemCount): .volumesFromCompletedItemCount(offset: offset)
        case (.automatic, _): .automatic(overrides: customMappings)
        case (.custom, _): .manualPerItem(customMappings.filter { $0.value.hasKnownDimension })
        case (.disabled, _): .disabled
        }
    }

    @ViewBuilder
    private func progressMappingSection(for media: TrackerMedia) -> some View {
        Section("Progress sync") {
            if isLoadingMedia { ProgressView("Checking tracker totals…") }
            if let mediaNotice {
                Text(mediaNotice).font(.footnote).foregroundStyle(.secondary)
                Button("Retry tracker lookup") { Task { await refreshSelectedMedia() } }
                    .disabled(isLoadingMedia)
            }
            LabeledContent("Mapping", value: mappingKind.title)
            LabeledContent("Preview", value: previewDescription(for: media))
            if let notice = previewEvaluation.notice {
                Label(notice, systemImage: previewEvaluation.canPublish ? "info.circle" : "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(previewEvaluation.canPublish ? Color.secondary : Color.orange)
            }
            if mappingKind == .automatic && unresolvedFileCount(for: media) > 0 {
                fileExceptionsLink(for: media)
            }
        }
    }

    @ViewBuilder
    private func advancedMappingSection(for media: TrackerMedia) -> some View {
        Section {
            DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                Picker("Mapping", selection: $mappingKind) {
                    ForEach(TrackerLinkMappingKind.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("tracker.mappingKind")
                if mappingKind == .automatic {
                    if unresolvedFileCount(for: media) == 0 { fileExceptionsLink(for: media) }
                    Toggle("Skip future unrecognized files", isOn: $automaticallyExcludeUnrecognizedFiles)
                        .accessibilityIdentifier("tracker.skipFutureFiles")
                    Text("Completed files update their detected chapter or volume. Saved exceptions are preserved.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if mappingKind == .chapter || mappingKind == .volume {
                    Picker("Calculate from", selection: $formula) {
                        ForEach(TrackerLinkFormula.allCases) { Text($0.title).tag($0) }
                    }
                    Stepper("Offset: \(offset)", value: $offset, in: -100...100)
                        .accessibilityIdentifier("tracker.mappingOffset")
                } else if mappingKind == .custom {
                    NavigationLink("Edit item mappings") {
                        TrackerManualMappingView(books: cachedBooks, media: media, service: service, mappings: $customMappings)
                    }
                    .disabled(isLoadingMedia)
                    Button("Fill remaining files automatically") { mappingKind = .automatic }
                    Text("Saved manual values are preserved. Automatic mapping fills remaining and new files.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } label: {
                Text("Advanced").accessibilityIdentifier("tracker.mappingAdvanced")
            }
        }
    }

    private func fileExceptionsLink(for media: TrackerMedia) -> some View {
        NavigationLink("Review files and exceptions") {
            TrackerAutomaticMappingView(books: cachedBooks, media: media, service: service, overrides: $customMappings)
        }
        .disabled(isLoadingMedia)
        .accessibilityIdentifier("tracker.fileExceptions")
    }

    private func unresolvedFileCount(for media: TrackerMedia) -> Int {
        cachedBooks.filter {
            if case .unrecognized = TrackerAutomaticMapping.resolve(TrackerBookProgress(book: $0), overrides: customMappings,
                chapterTotal: media.chapterCount, volumeTotal: media.volumeCount) { return true }
            return false
        }.count
    }

    private var cachedBooks: [Book] {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        })
        let records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        return records.compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
            .filter { $0.seriesKey == series.key }
            .sorted {
                if $0.numberSort != $1.numberSort { return $0.numberSort < $1.numberSort }
                return $0.key.remoteID.localizedStandardCompare($1.key.remoteID) == .orderedAscending
            }
    }

    private var linkDetails: [TrackerLinkDetail] {
        appState.trackers.linkDetails(for: series)
    }

    private var previewEvaluation: TrackerProgressEvaluation {
        TrackerProgressCalculator.evaluate(
            rule: rule,
            books: cachedBooks.map {
                TrackerBookProgress(book: $0)
            },
            trackerChapterTotal: selected?.chapterCount,
            trackerVolumeTotal: selected?.volumeCount
        )
    }

    private func previewDescription(for media: TrackerMedia) -> String {
        guard let desired = previewEvaluation.desiredState else {
            return mappingKind == .disabled ? "No progress will be sent" : "Mapping needs values"
        }
        var values: [String] = []
        if let chapters = desired.chapterProgress { values.append("\(chapters) chapters") }
        else { values.append("chapters unchanged") }
        if let volumes = desired.volumeProgress { values.append("\(volumes) volumes") }
        else { values.append("volumes unchanged") }
        values.append(desired.status == .completed ? "Completed" : "Current")
        return "\(media.title): " + values.joined(separator: " · ")
    }

    private func loadRuleSuggestionIfNeeded() {
        guard !didLoadRule else { return }
        didLoadRule = true
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let serviceRaw = service.rawValue
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID && $0.service == serviceRaw
        })
        if let record = TrackerLinkRecord.authoritative((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []).first,
           let stored = try? JSONDecoder().decode(TrackerProgressRule.self, from: record.encodedRule) {
            automaticallyExcludeUnrecognizedFiles = record.automaticallyExcludeUnrecognizedFiles
            apply(stored.resolvingLegacyIntent(using: cachedBooks.map {
                TrackerBookProgress(book: $0)
            }) ?? stored)
            if record.progressSyncPaused { mappingKind = .disabled }
            if selected == nil {
                selected = TrackerMedia(
                    id: record.mediaID,
                    title: record.mediaTitle,
                    alternateTitle: nil,
                    total: record.mediaChapterCount,
                    chapterCount: record.mediaChapterCount,
                    volumeCount: record.mediaVolumeCount
                )
            }
            return
        }
        mappingKind = .automatic
        customMappings = [:]
        automaticallyExcludeUnrecognizedFiles = false
    }

    private func apply(_ rule: TrackerProgressRule) {
        switch rule {
        case .chaptersFromBookNumber(let value):
            mappingKind = .chapter; formula = .bookNumber; offset = value
        case .chaptersFromCompletedItemCount(let value):
            mappingKind = .chapter; formula = .completedItemCount; offset = value
        case .volumesFromBookNumber(let value):
            mappingKind = .volume; formula = .bookNumber; offset = value
        case .volumesFromCompletedItemCount(let value):
            mappingKind = .volume; formula = .completedItemCount; offset = value
        case .automatic(let overrides):
            mappingKind = .automatic; customMappings = overrides
        case .manualPerItem(let values):
            mappingKind = values.isEmpty ? .automatic : .custom; customMappings = values
        case .disabled:
            mappingKind = .disabled
        case .legacyBookNumber(let value):
            formula = .bookNumber; offset = value
        case .legacyCompletedBookCount(let value):
            formula = .completedItemCount; offset = value
        case .legacyManualPerBook(let values):
            mappingKind = .custom
            customMappings = values.mapValues { TrackerManualItemProgress(chapterProgress: $0) }
        }
    }

    private func search() {
        guard appState.trackers.connected.contains(service) else {
            errorMessage = "Connect \(service.title) below to search without leaving this series."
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

    private func refreshSelectedMedia() async {
        guard let requested = selected else {
            mediaRequestID = nil
            isLoadingMedia = false
            mediaNotice = nil
            return
        }
        let requestedService = service
        let requestID = UUID()
        mediaRequestID = requestID
        isLoadingMedia = true
        mediaNotice = nil
        defer {
            if mediaRequestID == requestID {
                isLoadingMedia = false
                mediaRequestID = nil
            }
        }
        do {
            let media = try await appState.trackers.media(requestedService, mediaID: requested.id)
            guard !Task.isCancelled, mediaRequestID == requestID,
                  selected?.id == requested.id, service == requestedService else { return }
            selected = media
        } catch {
            guard !Task.isCancelled, mediaRequestID == requestID,
                  selected?.id == requested.id, service == requestedService else { return }
            mediaNotice = "Couldn’t refresh tracker totals. Showing the last known values. \(error.localizedDescription)"
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchState.reset()
    }

    private func save() {
        guard let selected, !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let outcome = try await appState.trackers.link(
                    series: series,
                    service: service,
                    media: selected,
                    rule: rule,
                    automaticallyExcludeUnrecognizedFiles: automaticallyExcludeUnrecognizedFiles
                )
                onSaved?(service, outcome)
                appState.trackers.announceManualLink(
                    service: service,
                    title: selected.title,
                    outcome: outcome
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t link \(service.title)", error: error)
            }
        }
    }

    private func recoverConnection(connect: Bool) {
        guard !isRecoveringConnection else { return }
        isRecoveringConnection = true
        Task {
            defer { isRecoveringConnection = false }
            do {
                let account = connect
                    ? try await appState.trackers.connect(service)
                    : try await appState.trackers.testConnection(service)
                appState.trackers.announceManualSuccess(
                    "Connected to \(service.title)",
                    detail: "Verified as \(account)."
                )
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t connect \(service.title)", error: error)
            }
        }
    }

    private func unlink(_ service: TrackerService) {
        Task {
            do {
                try await appState.trackers.unlink(series: series, service: service)
                savedMessage = "\(service.title) was unlinked. Its remote entry was not changed."
                selected = nil
                isChoosingEntry = true
                didLoadRule = false
                loadRuleSuggestionIfNeeded()
            } catch {
                errorMessage = error.localizedDescription
                appState.trackers.announceManualFailure("Couldn’t unlink \(service.title)", error: error)
            }
            pendingUnlink = nil
        }
    }
}

private enum TrackerLinkMappingKind: String, CaseIterable, Identifiable {
    case automatic, volume, chapter, custom, disabled

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic from file numbers"
        case .volume: "Each item is a volume"
        case .chapter: "Each item is a chapter"
        case .custom: "Custom mapping"
        case .disabled: "Do not sync progress"
        }
    }
}

private enum TrackerLinkFormula: String, CaseIterable, Identifiable {
    case bookNumber, completedItemCount

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bookNumber: "Trust item numbers"
        case .completedItemCount: "Count completed items"
        }
    }
}

struct TrackerAutomaticMappingView: View {
    let books: [Book]
    let media: TrackerMedia
    let service: TrackerService
    @Binding var overrides: [String: TrackerManualItemProgress]

    var body: some View {
        Form {
            Section {
                Text("Files with no automatic match appear first. Standard files are already mapped. Open a file to change its value or leave it unlinked.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(TrackerAutomaticMapping.prioritizingUnrecognized(
                books, progress: { TrackerBookProgress(book: $0) }, overrides: overrides,
                chapterTotal: media.chapterCount, volumeTotal: media.volumeCount
            )) { book in
                let resolution = TrackerAutomaticMapping.resolve(
                    TrackerBookProgress(book: book), overrides: overrides,
                    chapterTotal: media.chapterCount, volumeTotal: media.volumeCount
                )
                NavigationLink {
                    TrackerMappingExceptionView(book: book, media: media, service: service, overrides: $overrides)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.displayTitle)
                        Text(resolution.description)
                            .font(.subheadline)
                            .foregroundStyle(resolution.mapping == nil ? Color.secondary : Color.accentColor)
                        Text(overrides[book.key.remoteID] == nil ? "Automatic" : "Your choice")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("tracker.mappingFile.\(book.key.remoteID)")
            }
        }
        .themedScrollContent()
        .navigationTitle("Files and Exceptions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TrackerMappingExceptionView: View {
    @FocusState private var focusedField: String?
    let book: Book
    let media: TrackerMedia
    let service: TrackerService
    @Binding var overrides: [String: TrackerManualItemProgress]
    @State private var isChoosingValue = false

    private enum Mode: String, CaseIterable, Identifiable {
        case automatic, manual, excluded
        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: "Automatic"
            case .manual: "Choose tracker value"
            case .excluded: "Do not link this file"
            }
        }
    }

    private var detected: TrackerAutomaticMapping.Resolution {
        TrackerAutomaticMapping.resolve(TrackerBookProgress(book: book),
            chapterTotal: media.chapterCount, volumeTotal: media.volumeCount)
    }

    private var mode: Binding<Mode> {
        Binding(
            get: {
                if isChoosingValue { return .manual }
                guard let value = overrides[book.key.remoteID] else { return .automatic }
                return value.hasKnownDimension ? .manual : .excluded
            },
            set: { value in
                isChoosingValue = value == .manual
                switch value {
                case .automatic: overrides.removeValue(forKey: book.key.remoteID)
                case .excluded: overrides[book.key.remoteID] = TrackerManualItemProgress()
                case .manual:
                    if let detectedValue = detected.mapping {
                        overrides[book.key.remoteID] = detectedValue
                    }
                }
            }
        )
    }

    private var mapping: Binding<TrackerManualItemProgress> {
        Binding(get: { overrides[book.key.remoteID] ?? TrackerManualItemProgress() },
                set: { overrides[book.key.remoteID] = $0 })
    }

    var body: some View {
        Form {
            Section {
                Text(book.displayTitle).font(.headline)
                if let fileName = book.trackerFileName { Text(fileName).font(.caption).foregroundStyle(.secondary) }
                Picker("File mapping", selection: mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                LabeledContent("Detected", value: detected.description)
            }
            if mode.wrappedValue == .manual {
                TrackerManualMappingRow(book: book, media: media, service: service, mapping: mapping, focusedField: $focusedField)
                Text("Choose the chapter or volume this file represents. Chapters and volumes are independent. Use Do not link this file for extras with no suitable value.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if mode.wrappedValue == .excluded {
                Text("This file will not affect tracker progress or prevent completion. It remains available to read in Kavita.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .themedScrollContent()
        .navigationTitle("File Exception")
        .navigationBarTitleDisplayMode(.inline)
        .trackerMappingKeyboard(focusedField: $focusedField)
    }
}

private struct TrackerManualMappingView: View {
    @FocusState private var focusedField: String?
    let books: [Book]
    let media: TrackerMedia
    let service: TrackerService
    @Binding var mappings: [String: TrackerManualItemProgress]

    var body: some View {
        Form {
            if books.isEmpty {
                ContentUnavailableView(
                    "No items available",
                    systemImage: "books.vertical",
                    description: Text("Refresh this Kavita series before creating a custom mapping.")
                )
            } else {
                ForEach(books) { book in
                    TrackerManualMappingRow(
                        book: book,
                        media: media,
                        service: service,
                        mapping: mappingBinding(for: book),
                        focusedField: $focusedField
                    )
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Custom Mapping")
        .navigationBarTitleDisplayMode(.inline)
        .trackerMappingKeyboard(focusedField: $focusedField)
    }

    private func mappingBinding(for book: Book) -> Binding<TrackerManualItemProgress> {
        let id = book.key.remoteID
        return Binding(
            get: { mappings[id] ?? TrackerManualItemProgress() },
            set: { value in
                if value.hasKnownDimension { mappings[id] = value }
                else { mappings.removeValue(forKey: id) }
            }
        )
    }
}

private struct TrackerManualMappingRow: View {
    let book: Book
    let media: TrackerMedia
    let service: TrackerService
    @Binding var mapping: TrackerManualItemProgress
    @FocusState.Binding var focusedField: String?

    var body: some View {
        Section {
            trackerValueLink(unit: .chapter, value: $mapping.chapterProgress, total: media.chapterCount)
            if TrackerProgressOptions(total: media.chapterCount).numbers == nil {
                Toggle("Set chapter number", isOn: chapterEnabled)
            }
            if mapping.chapterProgress != nil, TrackerProgressOptions(total: media.chapterCount).numbers == nil {
                TextField("Chapter", value: chapterValue, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Tracker chapter number")
                    .focused($focusedField, equals: "\(book.key.remoteID):chapter")
            }
            trackerValueLink(unit: .volume, value: $mapping.volumeProgress, total: media.volumeCount)
            if TrackerProgressOptions(total: media.volumeCount).numbers == nil {
                Toggle("Set volume number", isOn: volumeEnabled)
            }
            if mapping.volumeProgress != nil, TrackerProgressOptions(total: media.volumeCount).numbers == nil {
                TextField("Volume", value: volumeValue, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Tracker volume number")
                    .focused($focusedField, equals: "\(book.key.remoteID):volume")
            }
        } header: {
            Text(book.displayTitle)
        } footer: {
            Text("\(service.title) reports chapter and volume totals, without individual titles for chapters or extras. Unknown totals cannot be checked against the tracker.")
        }
    }

    private func trackerValueLink(unit: TrackerProgressUnit, value: Binding<Int?>, total: Int?) -> some View {
        NavigationLink {
            TrackerProgressValuePicker(media: media, service: service, unit: unit, total: total, value: value)
        } label: {
            LabeledContent(unit == .chapter ? "Chapter" : "Volume", value: value.wrappedValue.map(String.init) ?? "Unchanged")
        }
        .accessibilityIdentifier(unit == .chapter ? "tracker.chooseChapter" : "tracker.chooseVolume")
    }

    private var suggestedValue: Int { book.numberSort.isFinite && book.numberSort > 0 && book.numberSort <= 100_000 ? Int(book.numberSort.rounded(.down)) : 1 }
    private var chapterEnabled: Binding<Bool> {
        Binding(
            get: { mapping.chapterProgress != nil },
            set: { mapping.chapterProgress = $0 ? (mapping.chapterProgress ?? suggestedValue) : nil }
        )
    }
    private var volumeEnabled: Binding<Bool> {
        Binding(
            get: { mapping.volumeProgress != nil },
            set: { mapping.volumeProgress = $0 ? (mapping.volumeProgress ?? suggestedValue) : nil }
        )
    }
    private var chapterValue: Binding<Int> {
        Binding(get: { mapping.chapterProgress ?? 0 }, set: { mapping.chapterProgress = $0 })
    }
    private var volumeValue: Binding<Int> {
        Binding(get: { mapping.volumeProgress ?? 0 }, set: { mapping.volumeProgress = $0 })
    }
}


private extension View {
    func trackerMappingKeyboard(focusedField: FocusState<String?>.Binding) -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField.wrappedValue != nil {
                    Spacer()
                    Button("Done") { focusedField.wrappedValue = nil }
                        .accessibilityIdentifier("tracker.mappingKeyboardDone")
                }
            }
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
