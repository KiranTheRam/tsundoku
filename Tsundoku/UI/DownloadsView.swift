import SwiftData
import SwiftUI

/// Downloads mirrors the Library: a cover grid of downloaded series, with any
/// unfinished downloads listed above it until they complete, filtered by the
/// same library selector.
struct DownloadsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Query private var records: [DownloadRecord]
    @State private var errorMessage: String?
    @State private var queueExpanded = true
    @State private var isSelecting = false
    @State private var selection: Set<DownloadSelectionID> = []
    @State private var isConfirmingDelete = false
    @State private var headerHeight: CGFloat = 0
    @State private var filter: CatalogLibraryFilter = .all
    @State private var hasConfiguration = false

    var body: some View {
        let visible = visibleRecords
        let queue = DownloadQueuePolicy.ordered(visible.filter { $0.state != .complete })
        let groups = DownloadedSeriesGroup.make(visible)
        let selected = DownloadSelectionPolicy.records(for: selection, queue: queue, groups: groups)
        let index = DownloadedSeriesGroup.alphabetTargets(groups)
        let showsIndex = !index.isEmpty
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: !showsIndex) {
                VStack(spacing: 0) {
                    // Like the Library, the header spans the full width and
                    // only the content below it makes room for the index.
                    VStack(spacing: 0) {
                        TabRootHeader(
                            isSelecting ? DownloadSelectionPolicy.title(selectedCount: selection.count) : "Downloads"
                        ) {
                            selectButton(isEmpty: visible.isEmpty)
                        }
                        header
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    Group {
                        if visible.isEmpty && filter == .all {
                            ContentUnavailableView(
                                "No downloads",
                                systemImage: "arrow.down.circle",
                                description: Text("Download books from a series to read without a connection.")
                            )
                            .frame(minHeight: 350)
                        } else if visible.isEmpty {
                            ContentUnavailableView(
                                "No downloads in \(selectedLibraryName)",
                                systemImage: "books.vertical",
                                description: Text("Downloads from other libraries are under All Libraries.")
                            )
                            .frame(minHeight: 350)
                        } else {
                            if !queue.isEmpty {
                                activeSection(queue)
                            }
                            if !groups.isEmpty {
                                downloadedGrid(groups)
                            }
                        }
                    }
                    .padding(.trailing, showsIndex ? LibraryAlphabetIndex.reservedWidth : 0)
                }
            }
            .tabRootCompactTitle(
                isSelecting ? DownloadSelectionPolicy.title(selectedCount: selection.count) : "Downloads"
            )
            .overlay(alignment: .trailing) {
                if showsIndex {
                    LibraryAlphabetIndex(
                        pendingLetter: nil,
                        availableLetters: Set(index.keys),
                        accessibilityName: "Downloads alphabet index",
                        identifier: "downloads.alphabetIndex"
                    ) { letter in
                        if let id = LibraryAlphabet.target(for: letter, in: index) {
                            proxy.scrollTo(id, anchor: .top)
                        }
                    }
                    .padding(.trailing, LibraryAlphabetIndex.edgePadding)
                    .padding(.top, headerHeight)
                }
            }
        }
        .appThemeBackground()
        .tabRootNavigation("Downloads")
        .navigationDestination(for: DownloadedSeriesRoute.self) { route in
            DownloadedSeriesView(route: route)
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                selectionBar(queue: queue, groups: groups, selected: selected)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: isSelecting)
        .animation(.snappy(duration: 0.25), value: queue.isEmpty)
        .onChange(of: records.map(\.id)) { _, _ in
            // Keep only selections that still exist after downloads finish or
            // are removed elsewhere.
            selection = DownloadSelectionPolicy.pruned(selection, queue: queue, groups: groups)
            if records.isEmpty { endSelection() }
        }
        .onChange(of: filter) { _, filter in
            appState.sessionCatalogFilters[.downloads] = filter
            // Only what the chosen library shows can stay selected.
            selection = DownloadSelectionPolicy.pruned(selection, queue: queue, groups: groups)
        }
        .onChange(of: appState.catalogLibraryConfiguration(downloads: true), initial: true) { previous, configuration in
            filter = CatalogSessionFilterPolicy.filter(
                remembered: appState.sessionCatalogFilters[.downloads],
                previous: hasConfiguration ? previous : nil,
                configuration: configuration
            )
            hasConfiguration = true
        }
        .task(id: appState.catalogConnectionID) { await loadLibraries() }
        .confirmationDialog(
            DownloadSelectionPolicy.deleteTitle(bookCount: selected.count),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Downloads", role: .destructive) { delete(selected) }
                .accessibilityIdentifier("downloads.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(ByteCountFormatter.string(fromByteCount: selected.reduce(0) { $0 + $1.sizeBytes }, countStyle: .file)) will be removed from this device. You can download these books again while connected.")
        }
        .alert("Download error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            appState.downloads.reconnect()
            await appState.downloads.monitorTransferSpeeds()
        }
    }

    private var design: AppThemeDesign {
        appState.appAppearanceSettings.theme.design(for: colorScheme)
    }

    /// Select or Done, level with the title where the Library's catalog
    /// menu sits.
    @ViewBuilder private func selectButton(isEmpty: Bool) -> some View {
        if isSelecting {
            Button("Done") { endSelection() }
                .font(.body.weight(.semibold))
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("downloads.selectDone")
        } else if !isEmpty {
            Button("Select") { isSelecting = true }
                .font(.body.weight(.semibold))
                .buttonStyle(.glass)
                .accessibilityIdentifier("downloads.select")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("On This Device", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                Spacer()
                Text(storageText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("downloads.storage")
            }
            .padding(.horizontal)
            if showsLibrarySelector {
                LibraryServerSelector(
                    profiles: appState.catalogProfiles,
                    libraries: libraries,
                    selection: filter,
                    menuIdentifier: "downloads.serverMenu",
                    select: { filter = $0 }
                ) {
                    Text(selectorCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, 10)
        .padding(.bottom, showsLibrarySelector ? 0 : 12)
        .background(design.surface)
    }

    private func activeSection(_ queue: [DownloadRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { queueExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Downloading · \(queue.count)")
                        .font(.headline)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(queueExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Spacer()
                    DownloadTotalSpeed(speeds: appState.downloads.transferSpeeds)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(queueExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("downloads.queue")

            if queueExpanded {
                ForEach(queue) { record in
                    activeRow(record)
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder
    private func activeRow(_ record: DownloadRecord) -> some View {
        let id = DownloadSelectionID.book(record.id)
        let isSelected = selection.contains(id)
        if isSelecting {
            Button { toggle(id) } label: {
                HStack(spacing: 10) {
                    DownloadSelectionMark(isSelected: isSelected)
                    DownloadRow(record: record, speeds: appState.downloads.transferSpeeds)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .cardSurface()
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("downloads.active.\(record.bookID)")
        } else {
            HStack(spacing: 10) {
                DownloadRow(record: record, speeds: appState.downloads.transferSpeeds)
                transferControl(record)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .cardSurface()
            .contextMenu { transferMenu(record) }
            .accessibilityIdentifier("downloads.active.\(record.bookID)")
        }
    }

    @ViewBuilder
    private func transferControl(_ record: DownloadRecord) -> some View {
        if record.state == .paused || record.state == .failed {
            Button { appState.downloads.resume(record) } label: {
                Image(systemName: "play.circle")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Resume \(record.bookTitle)")
        } else {
            Button { appState.downloads.pause(record) } label: {
                Image(systemName: "pause.circle")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Pause \(record.bookTitle)")
        }
    }

    @ViewBuilder
    private func transferMenu(_ record: DownloadRecord) -> some View {
        if record.state == .paused || record.state == .failed {
            Button("Resume", systemImage: "play") { appState.downloads.resume(record) }
        } else if record.state == .downloading || record.state == .queued {
            Button("Pause", systemImage: "pause") { appState.downloads.pause(record) }
        }
        Button("Remove", systemImage: "trash", role: .destructive) { remove(record) }
    }

    private func downloadedGrid(_ groups: [DownloadedSeriesGroup]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Downloaded")
                .font(.headline)
                .padding(.top, 8)
            LazyVGrid(columns: SeriesGridMetrics.columns, alignment: .leading, spacing: 22) {
                ForEach(groups) { group in
                    let id = DownloadSelectionID.series(group.id)
                    if isSelecting {
                        Button { toggle(id) } label: {
                            DownloadedSeriesCard(group: group, selection: selection.contains(id))
                        }
                        .buttonStyle(PressableCardButtonStyle())
                        .accessibilityAddTraits(selection.contains(id) ? .isSelected : [])
                        .accessibilityIdentifier("downloads.series.\(group.id)")
                        .id(group.id)
                    } else {
                        NavigationLink(value: DownloadedSeriesRoute(id: group.id, title: group.title)) {
                            DownloadedSeriesCard(group: group, selection: nil)
                        }
                        .buttonStyle(PressableCardButtonStyle())
                        .contextMenu {
                            Button("Delete Downloads", systemImage: "trash", role: .destructive) {
                                selection = [id]
                                isConfirmingDelete = true
                            }
                        }
                        .accessibilityIdentifier("downloads.series.\(group.id)")
                        .id(group.id)
                    }
                }
            }
        }
        .padding()
    }

    private func selectionBar(
        queue: [DownloadRecord],
        groups: [DownloadedSeriesGroup],
        selected: [DownloadRecord]
    ) -> some View {
        let all = DownloadSelectionPolicy.allIDs(queue: queue, groups: groups)
        let allSelected = !all.isEmpty && all.isSubset(of: selection)
        return HStack(spacing: 0) {
            Button(allSelected ? "Deselect All" : "Select All") {
                selection = allSelected ? [] : all
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityIdentifier("downloads.selectAll")

            Button(role: .destructive) {
                isConfirmingDelete = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash").font(.title3)
                    Text("Delete").font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
            }
            .foregroundStyle(selected.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("downloads.bulk.delete")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: 480)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    /// What the selector has selected, beside its collapse button.
    private var selectorCaption: String {
        switch filter {
        case .all: appState.catalogProfiles.count > 1 ? "All Servers" : "All Libraries"
        case .server: appState.catalogProfiles.count > 1 ? "All on \(selectedLibraryName)" : "All Libraries"
        case .library: selectedLibraryName
        }
    }

    private var selectedLibraryName: String {
        if let id = filter.libraryID {
            return libraries.first { $0.id == id }?.name ?? "This Library"
        }
        return appState.catalogProfiles.first { $0.id == filter.serverID }?.name ?? "This Server"
    }

    private var libraries: [CatalogLibrary] { appState.catalogLibraries }

    private var showsLibrarySelector: Bool { appState.catalogProfiles.count > 1 || !libraries.isEmpty }

    /// Downloaded and queued content from the selected servers and library.
    private var visibleRecords: [DownloadRecord] {
        let ids = filter.serverID.map { Set([$0.description]) } ?? appState.catalogServerIDs
        let records = records.filter { ids.contains($0.serverID) }
        guard let selectedLibrary = filter.libraryID else { return records }
        let serverID = selectedLibrary.serverID.description
        let missing = DownloadLibraryFilter.seriesWithoutLibrary(records, serverID: serverID)
        return DownloadLibraryFilter.records(
            records, serverID: serverID, libraryID: selectedLibrary.remoteID,
            seriesLibraries: cachedSeriesLibraries(missing)
        )
    }

    /// Library IDs from the catalog cache for series whose downloads were
    /// stored without one.
    private func cachedSeriesLibraries(_ ids: Set<String>) -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        let list = Array(ids)
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { list.contains($0.id) })
        let cached = (try? modelContext.fetch(descriptor)) ?? []
        return Dictionary(cached.map { ($0.id, $0.libraryID) }, uniquingKeysWith: { first, _ in first })
    }

    private func loadLibraries() async {
        let refreshed = await appState.refreshCatalogLibraries()
        if let fallback = filter.fallback(afterRefreshing: refreshed, libraries: libraries) {
            filter = fallback
        }
    }

    private var storageText: String {
        let ids = appState.catalogServerIDs
        let bytes = records.filter { ids.contains($0.serverID) }.reduce(0) { $0 + $1.sizeBytes }
        return bytes > 0 ? "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) stored" : "Nothing stored"
    }

    private func toggle(_ id: DownloadSelectionID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    private func remove(_ record: DownloadRecord) {
        do { try appState.downloads.remove(record) }
        catch { errorMessage = error.localizedDescription }
    }

    private func delete(_ selected: [DownloadRecord]) {
        var failures: [String] = []
        for record in selected {
            do { try appState.downloads.remove(record) }
            catch { failures.append(record.bookTitle) }
        }
        endSelection()
        if !failures.isEmpty {
            errorMessage = "Couldn't remove \(failures.joined(separator: ", "))."
        }
    }
}

/// A downloaded series' books, opened from the Downloads grid.
struct DownloadedSeriesView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var records: [DownloadRecord]
    let route: DownloadedSeriesRoute
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<String> = []
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    var body: some View {
        let available = records.filter { !appState.retiredServerIDs.contains($0.serverID) }
        let group = DownloadedSeriesGroup.make(available).first { $0.id == route.id }
        let books = group?.records ?? []
        let selected = books.filter { selection.contains($0.id) }
        List(selection: $selection) {
            if let group {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        DownloadedSeriesCover(group: group, size: CGSize(width: 96, height: 144))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title).displayHeader()
                            Text(DownloadedSeriesGroup.summary(bookCount: books.count, sizeBytes: group.sizeBytes))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .themedListRow()

                Section("Books") {
                    ForEach(books) { record in
                        bookRow(record)
                            .tag(record.id)
                    }
                }
                .themedListRow()
            }
        }
        .themedScrollContent()
        .environment(\.editMode, $editMode)
        .navigationTitle(editMode.isEditing ? DownloadSelectionPolicy.bookTitle(selectedCount: selection.count) : route.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(editMode.isEditing)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if editMode.isEditing {
                    Button("Done") { endSelection() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("downloads.seriesSelectDone")
                } else if !books.isEmpty {
                    Button("Select") { withAnimation { editMode = .active } }
                        .accessibilityIdentifier("downloads.seriesSelect")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing {
                selectionBar(books: books, selected: selected)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: editMode.isEditing)
        .onChange(of: group == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .onChange(of: books.map(\.id)) { _, ids in
            selection.formIntersection(ids)
        }
        .confirmationDialog(
            DownloadSelectionPolicy.deleteTitle(bookCount: selected.count),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Downloads", role: .destructive) { delete(selected) }
                .accessibilityIdentifier("downloads.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(ByteCountFormatter.string(fromByteCount: selected.reduce(0) { $0 + $1.sizeBytes }, countStyle: .file)) will be removed from this device.")
        }
        .alert("Download error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    @ViewBuilder
    private func bookRow(_ record: DownloadRecord) -> some View {
        let content = HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.bookTitle).foregroundStyle(.primary)
                Text(ByteCountFormatter.string(fromByteCount: record.sizeBytes, countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !editMode.isEditing {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(.rect)

        if editMode.isEditing {
            content
                .accessibilityIdentifier("downloads.book.\(record.bookID)")
        } else {
            Button {
                if let message = DownloadReaderLauncher.open(record, appState: appState, modelContext: modelContext) {
                    errorMessage = message
                }
            } label: { content }
            .buttonStyle(.plain)
            .accessibilityIdentifier("downloads.book.\(record.bookID)")
            .accessibilityHint("Opens the downloaded book")
            .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive) { delete([record]) }
            }
            .contextMenu {
                Button("Remove", systemImage: "trash", role: .destructive) { delete([record]) }
            }
        }
    }

    private func selectionBar(books: [DownloadRecord], selected: [DownloadRecord]) -> some View {
        let allSelected = !books.isEmpty && selected.count == books.count
        return HStack(spacing: 0) {
            Button(allSelected ? "Deselect All" : "Select All") {
                selection = allSelected ? [] : Set(books.map(\.id))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityIdentifier("downloads.seriesSelectAll")

            Button(role: .destructive) {
                isConfirmingDelete = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash").font(.title3)
                    Text("Delete").font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
            }
            .foregroundStyle(selected.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("downloads.seriesBulkDelete")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: 480)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func endSelection() {
        withAnimation { editMode = .inactive }
        selection = []
    }

    private func delete(_ selected: [DownloadRecord]) {
        var failures: [String] = []
        for record in selected {
            do { try appState.downloads.remove(record) }
            catch { failures.append(record.bookTitle) }
        }
        endSelection()
        if !failures.isEmpty {
            errorMessage = "Couldn't remove \(failures.joined(separator: ", "))."
        }
    }
}

struct DownloadedSeriesRoute: Hashable {
    let id: String
    let title: String
}

enum DownloadReaderLauncher {
    /// Opens a downloaded book from its own package. Returns a message when the
    /// download lacks the metadata needed to open it.
    @MainActor
    static func open(_ record: DownloadRecord, appState: AppState, modelContext: ModelContext) -> String? {
        let book: Book?
        if let stored = record.book {
            book = stored
        } else {
            let id = record.id
            let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.id == id })
            book = (try? modelContext.fetch(descriptor).first)
                .flatMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
            if let book {
                record.bookPayload = (try? JSONEncoder().encode(book)) ?? Data()
                try? modelContext.save()
            }
        }
        guard let book else {
            return "This older download is missing its book metadata. Remove it and download it again while connected."
        }
        appState.presentReader(
            book: book,
            seriesTitle: record.seriesTitle,
            seriesReadingDirection: record.seriesReadingDirection,
            seriesTags: record.seriesTags,
            opensDownloadedPackage: true
        )
        return nil
    }
}

enum DownloadSelectionID: Hashable {
    /// An unfinished download, by record ID.
    case book(String)
    /// Every downloaded book in a series group.
    case series(String)
}

enum DownloadSelectionPolicy {
    static func records(
        for selection: Set<DownloadSelectionID>,
        queue: [DownloadRecord],
        groups: [DownloadedSeriesGroup]
    ) -> [DownloadRecord] {
        guard !selection.isEmpty else { return [] }
        let books = queue.filter { selection.contains(.book($0.id)) }
        let series = groups.filter { selection.contains(.series($0.id)) }.flatMap(\.records)
        return books + series
    }

    static func allIDs(queue: [DownloadRecord], groups: [DownloadedSeriesGroup]) -> Set<DownloadSelectionID> {
        Set(queue.map { .book($0.id) } + groups.map { .series($0.id) })
    }

    static func pruned(
        _ selection: Set<DownloadSelectionID>,
        queue: [DownloadRecord],
        groups: [DownloadedSeriesGroup]
    ) -> Set<DownloadSelectionID> {
        selection.intersection(allIDs(queue: queue, groups: groups))
    }

    static func title(selectedCount: Int) -> String {
        switch selectedCount {
        case 0: "Select Downloads"
        case 1: "1 Selected"
        default: "\(selectedCount) Selected"
        }
    }

    static func bookTitle(selectedCount: Int) -> String {
        selectedCount == 0 ? "Select Books" : title(selectedCount: selectedCount)
    }

    static func deleteTitle(bookCount: Int) -> String {
        bookCount == 1 ? "Delete 1 downloaded book?" : "Delete \(bookCount) downloaded books?"
    }
}

private struct DownloadSelectionMark: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(width: 32)
            .accessibilityHidden(true)
    }
}

/// The Library's cover card, captioned with what is stored on this device.
/// Also used by Home's Downloads row.
struct DownloadedSeriesCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let group: DownloadedSeriesGroup
    /// Nil outside selection mode.
    let selection: Bool?

    var body: some View {
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                DownloadedSeriesCover(group: group, size: proxy.size)
                    .cardShadow()
                    .opacity(selection == false ? 0.6 : 1)
                    .overlay(alignment: .topTrailing) {
                        if let selection {
                            Image(systemName: selection ? "checkmark.circle.fill" : "circle")
                                .font(.title2.weight(.semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, selection ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
                                .shadow(color: .black.opacity(0.45), radius: 2)
                                .padding(7)
                        } else {
                            Text("\(group.records.count)")
                                .font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 4)
                                .background(design.badgeBackground, in: Capsule())
                                .foregroundStyle(design.badgeInk)
                                .padding(7)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .aspectRatio(SeriesCardMetrics.coverAspectRatio, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.headline)
                    .lineLimit(2, reservesSpace: true)
                if appState.catalogProfiles.count > 1,
                   let name = appState.catalogProfiles.first(where: { $0.id.description == group.records.first?.serverID })?.name {
                    Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(DownloadedSeriesGroup.summary(bookCount: group.records.count, sizeBytes: group.sizeBytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

private struct DownloadedSeriesCover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let group: DownloadedSeriesGroup
    let size: CGSize

    var body: some View {
        let radius = appState.appAppearanceSettings.theme.design(for: colorScheme).cardCornerRadius
        Group {
            if let series = group.posterSeries {
                RemotePosterView(series: series)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
        }
        // Size before clipping: a filled cover wider than 2:3 would otherwise
        // overflow the card.
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: radius))
        .contentShape(.rect(cornerRadius: radius))
    }
}

/// Reads the once-a-second speed sample in its own view, so only this text
/// redraws each second rather than the whole Downloads screen.
private struct DownloadTotalSpeed: View {
    let speeds: DownloadTransferSpeeds

    var body: some View {
        Text(DownloadSpeedSnapshot.formatted(speeds.snapshot.totalMegabitsPerSecond))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("downloads.totalSpeed")
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    let speeds: DownloadTransferSpeeds

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 5) {
                Text(record.seriesTitle).font(.headline)
                Text(record.bookTitle).font(.subheadline).foregroundStyle(.secondary)
                ThemedLinearProgress(value: Double(record.completedPages) / Double(max(1, record.pageCount)))
                HStack {
                    Text(record.state.rawValue.capitalized)
                    Spacer()
                    Text("\(record.completedPages)/\(record.pageCount)")
                }.font(.caption).foregroundStyle(.secondary)
                if record.state == .downloading {
                    Text(DownloadSpeedSnapshot.formatted(speeds.snapshot.megabitsPerSecond(for: record.id)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("downloads.speed.\(record.bookID)")
                }
                if let error = record.lastError { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
            }
        }
        .padding(.vertical, 3)
    }

    private var symbol: String {
        switch record.state {
        case .complete: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        case .queued: "clock.fill"
        case .downloading: "arrow.down.circle.fill"
        }
    }
    private var color: Color { record.state == .failed ? .red : record.state == .complete ? .green : .blue }
}

/// Which downloads belong to a library on the active server.
enum DownloadLibraryFilter {
    /// Use the book’s library when available, then fall back to its cached series.
    static func libraryID(of book: Book?, seriesLibraries: [String: String]) -> String? {
        guard let book else { return nil }
        if let id = book.remoteContext.libraryID, !id.isEmpty { return id }
        return seriesLibraries[book.seriesKey.id]
    }

    static func records(
        _ records: [DownloadRecord],
        serverID: String,
        libraryID: String,
        seriesLibraries: [String: String]
    ) -> [DownloadRecord] {
        records.filter { record in
            guard record.serverID == serverID else { return false }
            let book = DownloadedBookCache.shared.book(for: record)
            return Self.libraryID(of: book, seriesLibraries: seriesLibraries) == libraryID
        }
    }

    /// Series on this server whose downloaded books carry no library ID.
    static func seriesWithoutLibrary(_ records: [DownloadRecord], serverID: String) -> Set<String> {
        Set(records.compactMap { record in
            guard record.serverID == serverID,
                  let book = DownloadedBookCache.shared.book(for: record),
                  book.remoteContext.libraryID?.isEmpty ?? true else { return nil }
            return book.seriesKey.id
        })
    }
}

/// Downloads keep their book as JSON. Home and Downloads group every
/// download each time they redraw, so each payload is decoded once and reused
/// until it changes.
final class DownloadedBookCache: @unchecked Sendable {
    static let shared = DownloadedBookCache()
    private let lock = NSLock()
    private var entries: [String: (payload: Data, book: Book?)] = [:]

    func book(for record: DownloadRecord) -> Book? {
        let id = record.id
        let payload = record.bookPayload
        lock.lock()
        defer { lock.unlock() }
        if let entry = entries[id], entry.payload == payload { return entry.book }
        let book = try? JSONDecoder().decode(Book.self, from: payload)
        entries[id] = (payload, book)
        return book
    }
}

/// Server and provider series identities keep equally named series separate.
/// Decode owned metadata once per projection rather than in sort comparisons.
struct DownloadedSeriesGroup: Identifiable {
    let id: String
    let title: String
    let records: [DownloadRecord]
    /// Nil for legacy downloads stored before books carried their metadata.
    var seriesKey: SeriesKey? = nil
    var sizeBytes: Int64 { records.reduce(0) { $0 + $1.sizeBytes } }
    /// When the most recent book in the group finished downloading.
    var latestUpdate: Date { records.map(\.updatedAt).max() ?? .distantPast }

    /// Enough of a series for its cached or server cover artwork, and to stand
    /// in on Home when the series is missing from the catalog cache. Book
    /// counts are unknown here; zero keeps the unread badge hidden.
    var posterSeries: Series? {
        seriesKey.map { key in
            Series(
                key: key, libraryID: "", title: title, summary: "", status: "",
                readingDirection: records.first?.seriesReadingDirection ?? "",
                genres: [], tags: [], booksCount: 0, booksReadCount: 0,
                booksInProgressCount: 0, lastModified: nil
            )
        }
    }

    /// Home lists the most recently downloaded series first.
    static func recentFirst(_ groups: [Self]) -> [Self] {
        groups.sorted {
            $0.latestUpdate != $1.latestUpdate ? $0.latestUpdate > $1.latestUpdate : $0.id < $1.id
        }
    }

    static func summary(bookCount: Int, sizeBytes: Int64) -> String {
        "\(bookCount) \(bookCount == 1 ? "book" : "books") · \(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file))"
    }

    static func make(_ records: [DownloadRecord]) -> [Self] {
        let entries = records.filter { $0.state == .complete }.map { record in
            (record: record, book: DownloadedBookCache.shared.book(for: record))
        }
        let grouped = Dictionary(grouping: entries) { entry in
            let identity = entry.book.map { "series:" + $0.seriesKey.remoteID }
                ?? "legacy-title:" + entry.record.seriesTitle
            return entry.record.serverID + "|" + identity
        }
        return grouped.map { id, entries in
            let sorted = entries.sorted { left, right in
                if let a = left.book?.numberSort, let b = right.book?.numberSort, a != b { return a < b }
                let order = left.record.bookTitle.localizedStandardCompare(right.record.bookTitle)
                return order == .orderedSame ? left.record.id < right.record.id : order == .orderedAscending
            }
            return Self(
                id: id,
                title: sorted[0].record.seriesTitle,
                records: sorted.map(\.record),
                seriesKey: sorted.lazy.compactMap(\.book?.seriesKey).first
            )
        }.sorted {
            let order = $0.sortTitle.localizedStandardCompare($1.sortTitle)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// Sorted like the Library, ignoring a leading "The", "A" or "An".
    var sortTitle: String { SeriesCatalogOrdering.effectiveTitle(title) }

    /// The first downloaded series for each letter of the alphabet index.
    static func alphabetTargets(_ groups: [Self]) -> [String: String] {
        LibraryAlphabet.targets(in: groups, title: \.sortTitle, id: \.id)
    }
}
