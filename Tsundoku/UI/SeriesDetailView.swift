import SwiftData
import SwiftUI
import UIKit

struct SeriesDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var downloadRecords: [DownloadRecord]
    @State private var series: Series
    @State private var books: [Book] = []
    @State private var bookKind: SeriesBookKind = .volume
    @AppStorage("series.booksDescending") private var booksDescending = false
    @State private var trackerLinkDestination: TrackerLinkDestination?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadErrorMessage: String?
    @State private var trackerLinkReminder: String?
    @State private var didAttemptAutomaticResume = false
    @State private var isChangingSeriesReadStatus = false
    @State private var activeLoadID: UUID?
    @State private var isSelecting = false
    @State private var selectedBookIDs: Set<String> = []
    @State private var selectionRowFrames: [String: CGRect] = [:]
    @State private var selectionDrag: SeriesSelectionDrag?
    @State private var isApplyingBulkAction = false
    @State private var isInWantToRead: Bool?
    @State private var isChangingWantToRead = false
    private let preferredBookID: String?
    private let resumesReading: Bool

    private var matchingClient: ServerClient? {
        appState.client(for: series.key.serverID)
    }

    private var detailLoadTaskID: String {
        "\(series.key.id):\(appState.activeClient?.profile.id.description ?? "pending")"
    }

    init(series: Series, preferredBookID: String? = nil, resumesReading: Bool = false) {
        _series = State(initialValue: series)
        let serverID = series.key.serverID.description
        _downloadRecords = Query(filter: #Predicate<DownloadRecord> { $0.serverID == serverID })
        self.preferredBookID = preferredBookID
        self.resumesReading = resumesReading
    }

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let accent = theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
        let downloadStates = downloadRecords.reduce(into: [String: DownloadState]()) {
            $0[$1.id] = $1.state
        }
        let visibleBooks = visibleBooks
        let orderedBooks = booksDescending ? Array(visibleBooks.reversed()) : visibleBooks
        let selectedBooks = SeriesSelectionPolicy.selectedBooks(in: visibleBooks, matching: selectedBookIDs)
        List {
            Section {
                let headerLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                headerLayout {
                    RemotePosterView(series: series)
                        .frame(width: 130, height: 195)
                        .clipShape(.rect(cornerRadius: design.cardCornerRadius))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(series.title).displayHeader()
                        if !series.status.isEmpty { Label(series.status.capitalized, systemImage: "books.vertical") }
                        Text("\(series.booksReadCount) of \(series.booksCount) books read")
                            .foregroundStyle(.secondary)
                        ThemedLinearProgress(value: series.progress)
                        if series.libraryContentType != .other {
                            trackerStatusButton
                        }
                        if !series.genres.isEmpty {
                            Text(series.genres.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                let summary = CatalogDescription.plainText(series.summary)
                if !summary.isEmpty { Text(summary) }
            }
            .themedListRow()

            if !isSelecting, let book = SeriesBookOrdering.inProgressBook(in: books) {
                Section("Continue Reading") {
                    Button { presentReader(book) } label: {
                        HStack(spacing: 12) {
                            BookRow(book: book, downloadState: downloadStates[book.id])
                            Image(systemName: "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("series.continueReading")
                    .accessibilityHint("Resume \(book.displayTitle) at your saved position")
                }
                .themedListRow()
            }

            Section {
                if showsBookKinds {
                    SeriesBookKindPicker(
                        selection: $bookKind,
                        accent: accent,
                        accentInk: theme == .defaultTheme ? .black : design.accentInk
                    )
                    .listRowSeparator(.hidden)
                }
                if isLoading && books.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                if let loadErrorMessage, books.isEmpty, !isLoading {
                    LoadFailureView(title: "Couldn't load books", message: loadErrorMessage) {
                        Task { await load() }
                    }
                    .listRowSeparator(.hidden)
                }
                ForEach(orderedBooks) { book in
                    if isSelecting {
                        selectableRow(book, downloadState: downloadStates[book.id], orderedBooks: orderedBooks)
                    } else {
                        bookRow(book, downloadState: downloadStates[book.id])
                    }
                }
            } header: {
                Button {
                    booksDescending.toggle()
                } label: {
                    Label(booksDescending ? "Descending" : "Ascending",
                          systemImage: booksDescending ? "arrow.down" : "arrow.up")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(design.ink)
                .accessibilityIdentifier("series.sortOrder")
                .accessibilityHint("Reverse the order of books")
                .frame(maxWidth: .infinity, alignment: .trailing)
                // Pull the control toward the card above while keeping its
                // 44-point hit target.
                .padding(.top, -10)
                .textCase(nil)
            }
            .themedListRow()
        }
        .themedScrollContent()
        .tint(accent)
        .navigationTitle(isSelecting ? SeriesSelectionPolicy.title(selectedCount: selectedBooks.count) : series.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSelecting)
        .toolbar {
            if isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { endSelection() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("series.selectDone")
                }
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    seriesToolbarItems
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                selectionActionBar(for: selectedBooks, visibleBooks: visibleBooks)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: isSelecting)
        .task(id: detailLoadTaskID) { await load() }
        .onChange(of: bookKind) { selectedBookIDs = [] }
        .onChange(of: visibleBooks.map(\.id)) { _, visibleIDs in
            selectedBookIDs.formIntersection(visibleIDs)
        }
        .onChange(of: appState.readerDismissalRevision) {
            Task { await load() }
        }
        .sheet(item: $trackerLinkDestination) { destination in
            TrackerLinkView(series: series, initialService: destination.service)
        }
        .alert("Series error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "Unknown error") }
        .alert("Tracker link required", isPresented: Binding(
            get: { trackerLinkReminder != nil },
            set: { if !$0 { trackerLinkReminder = nil } }
        )) {
            Button("Configure") {
                appState.trackers.recordPromptDecision(for: series)
                openTrackerLinks()
            }
            Button("Later", role: .cancel) {
                appState.trackers.recordPromptDecision(for: series)
            }
        } message: {
            Text(trackerLinkReminder ?? "")
        }
    }

    /// Filled star/pin states take the theme accent so they read as "on".
    private var activeToolbarTint: Color {
        appState.appAppearanceSettings.theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
    }

    @ViewBuilder private var seriesToolbarItems: some View {
        if matchingClient?.capabilities.supportsWantToRead == true, let isInWantToRead {
            Button {
                Task { await setWantToRead(!isInWantToRead) }
            } label: {
                Image(systemName: isInWantToRead ? "star.fill" : "star")
                    .foregroundStyle(isInWantToRead ? AnyShapeStyle(activeToolbarTint) : AnyShapeStyle(.primary))
            }
            .disabled(isChangingWantToRead)
            .accessibilityLabel(isInWantToRead ? "Remove from Want to Read" : "Add to Want to Read")
            .accessibilityIdentifier("series.toggleWantToRead")
        }

        Button {
            appState.setPinned(!appState.isPinned(series), series: series)
        } label: {
            Image(systemName: appState.isPinned(series) ? "pin.fill" : "pin")
                .foregroundStyle(appState.isPinned(series) ? AnyShapeStyle(activeToolbarTint) : AnyShapeStyle(.primary))
        }
        .accessibilityLabel(appState.isPinned(series) ? "Unpin series" : "Pin series")
        .accessibilityIdentifier("series.togglePin")

        Menu {
            if !books.isEmpty {
                Button("Select books", systemImage: "checklist") { beginSelection() }
                    .accessibilityIdentifier("series.selectBooks")
                Divider()
            }
            if matchingClient?.capabilities.supportsSeriesReadStatus == true {
                Button("Mark series read", systemImage: "checkmark.circle") {
                    Task { await setSeriesReadStatus(read: true) }
                }
                .disabled(isChangingSeriesReadStatus)
                Button("Mark series unread", systemImage: "circle") {
                    Task { await setSeriesReadStatus(read: false) }
                }
                .disabled(isChangingSeriesReadStatus)
                Divider()
            }
            if series.libraryContentType != .other {
                Button(
                    appState.trackers.linkedServices(for: series).isEmpty
                        ? "Link trackers…"
                        : "Manage tracker links…",
                    systemImage: "link"
                ) { openTrackerLinks() }
            }
            Button("Download unread books", systemImage: "arrow.down.circle") {
                Task { await download(books.filter { !$0.completed }) }
            }
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("Series actions")
            .accessibilityIdentifier("series.actions")
    }

    private var trackerStatusButton: some View {
        let status = appState.trackers.seriesLinkStatus(for: series)
        return Button {
            openTrackerLinks(service: status.recoveryService)
        } label: {
            Label(status.title, systemImage: status.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(trackerStatusColor(status.kind))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.secondary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(status.accessibilityLabel)
        .accessibilityValue(status.accessibilityValue)
        .accessibilityHint("Opens tracker link management")
        .accessibilityIdentifier("series.trackerStatus")
    }

    private func trackerStatusColor(_ kind: TrackerSeriesLinkStatusKind) -> Color {
        switch kind {
        case .notLinked, .healthy: .secondary
        case .pendingSync: .orange
        case .needsReview, .reconnectRequired, .failed: .red
        }
    }

    private func openTrackerLinks(service: TrackerService? = nil) {
        let initialService = service
            ?? appState.trackers.linkedServices(for: series).sorted { $0.rawValue < $1.rawValue }.first
            ?? .aniList
        trackerLinkDestination = TrackerLinkDestination(service: initialService)
    }

    private func bookRow(_ book: Book, downloadState: DownloadState?) -> some View {
        HStack(spacing: 4) {
            Button { presentReader(book) } label: {
                BookRow(book: book, downloadState: downloadState, showsReadStatus: false)
            }
            .buttonStyle(.plain)

            Menu {
                bookActions(book)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Actions for \(book.displayTitle)")
            .accessibilityIdentifier("book.actions.\(book.key.remoteID)")

            BookReadStatus(book: book)
                .frame(minWidth: 24)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if book.completed || book.readPage != nil {
                Button { Task { await markUnread(book) } } label: { Label("Mark unread", systemImage: "circle") }
                    .tint(.orange)
            } else {
                Button { Task { await markRead(book) } } label: { Label("Mark read", systemImage: "checkmark.circle") }
                    .tint(.green)
            }
        }
        .swipeActions(edge: .trailing) {
            Button { Task { await download(book) } } label: { Label("Download", systemImage: "arrow.down.circle") }
                .tint(.blue)
        }
        .contextMenu {
            bookActions(book)
        }
    }

    private func selectableRow(_ book: Book, downloadState: DownloadState?, orderedBooks: [Book]) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        return Button {
            toggleSelection(book.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 44, height: 44)
                    .overlay {
                        SeriesSelectionHandle(
                            onTap: { toggleSelection(book.id) },
                            onDrag: { point in extendSelection(from: book, in: orderedBooks, to: point) },
                            onFinish: { selectionDrag = nil }
                        )
                    }
                    .accessibilityHidden(true)
                BookRow(book: book, downloadState: downloadState)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("book.select.\(book.key.remoteID)")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            selectionRowFrames[book.id] = frame
        }
        .onDisappear { selectionRowFrames[book.id] = nil }
    }

    private func toggleSelection(_ id: String) {
        guard !isApplyingBulkAction else { return }
        if selectedBookIDs.contains(id) { selectedBookIDs.remove(id) } else { selectedBookIDs.insert(id) }
    }

    private func extendSelection(from book: Book, in orderedBooks: [Book], to point: CGPoint) {
        guard !isApplyingBulkAction else { return }
        if selectionDrag == nil {
            selectionDrag = SeriesSelectionDrag(
                anchor: book.id, order: orderedBooks.map(\.id), initialSelection: selectedBookIDs
            )
        }
        guard let selectionDrag,
              let destination = selectionRowFrames.min(by: {
                  abs($0.value.midY - point.y) < abs($1.value.midY - point.y)
              })?.key else { return }
        selectedBookIDs = selectionDrag.selection(through: destination)
    }

    private func selectionActionBar(for selected: [Book], visibleBooks: [Book]) -> some View {
        let allSelected = !visibleBooks.isEmpty && selected.count == visibleBooks.count
        let cornerRadius: CGFloat = 26
        let controls = VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { selectionShortcuts(allSelected: allSelected, visibleBooks: visibleBooks) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 0) { selectionShortcuts(allSelected: allSelected, visibleBooks: visibleBooks) }
            }
            .buttonStyle(.borderless)
            .disabled(visibleBooks.isEmpty || isApplyingBulkAction)

            Divider()

            HStack(spacing: 0) {
                selectionActionButton("Mark read", systemImage: "checkmark.circle", identifier: "series.bulk.markRead") {
                    Task { await setReadStatus(selected, read: true) }
                }
                selectionActionButton("Mark unread", systemImage: "circle", identifier: "series.bulk.markUnread") {
                    Task { await setReadStatus(selected, read: false) }
                }
                selectionActionButton("Download", systemImage: "arrow.down.circle", identifier: "series.bulk.download") {
                    Task { await download(selected) }
                }
            }
            .disabled(selected.isEmpty || isApplyingBulkAction)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: 480)

        return Group {
            if #available(iOS 26, *) {
                controls.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            } else {
                controls.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func selectionShortcuts(allSelected: Bool, visibleBooks: [Book]) -> some View {
        Button(allSelected ? "Deselect All" : "Select All") {
            selectedBookIDs = allSelected ? [] : Set(visibleBooks.map(\.id))
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("series.selectAll")

        Button("Select Unread") {
            selectedBookIDs = SeriesSelectionPolicy.unreadIDs(in: visibleBooks)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("series.selectUnread")
    }

    private func selectionActionButton(
        _ title: String,
        systemImage: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.title3)
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(identifier)
    }

    private var showsBookKinds: Bool {
        matchingClient?.profile.kind == .kavita && SeriesBookKind.isMixed(books)
    }

    private var visibleBooks: [Book] {
        showsBookKinds ? books.filter { bookKind.includes($0) } : books
    }

    private func beginSelection(with book: Book? = nil) {
        selectedBookIDs = book.map { [$0.id] } ?? []
        isSelecting = true
    }

    private func endSelection() {
        isSelecting = false
        selectedBookIDs = []
        selectionDrag = nil
    }

    private func load() async {
        let loadID = UUID()
        activeLoadID = loadID
        loadCachedBooks()
        isLoading = books.isEmpty
        defer {
            if activeLoadID == loadID { isLoading = false }
        }
        let seriesKey = series.key
        guard let client = matchingClient else { return }
        let supportsWantToRead = client.capabilities.supportsWantToRead
        if supportsWantToRead, isInWantToRead == nil {
            isInWantToRead = appState.cachedWantToReadSeriesIDs(for: seriesKey.serverID).contains(seriesKey.remoteID)
        }
        async let wantToReadState = supportsWantToRead ? try? await client.isInWantToRead(series) : nil
        do {
            let (refreshedSeries, refreshedPage) = try await client.seriesDetails(id: seriesKey.remoteID)
            guard activeLoadID == loadID,
                  !Task.isCancelled,
                  appState.client(for: seriesKey.serverID) != nil else {
                return
            }
            if let liveWantToRead = await wantToReadState, activeLoadID == loadID, !isChangingWantToRead {
                isInWantToRead = liveWantToRead
            }
            series = refreshedSeries
            books = SeriesBookOrdering.sorted(refreshedPage)
            cacheBooks()
            cacheSeries()
            resumeIfRequested()
            if appState.activeProfile?.kind != .kavita,
               books.contains(where: { $0.completed || $0.readPage != nil }) {
                switch await appState.trackers.prepareAutomaticTracking(for: series, liveBooks: books) {
                case .noAction:
                    break
                case .needsManualConfiguration(let services):
                    guard activeLoadID == loadID else { return }
                    let names = services.map(\.title).joined(separator: " and ")
                    trackerLinkReminder = "Tsundoku couldn't confidently match \(series.title) on \(names). Configure the tracker match now, or choose Later and use Tracker Settings whenever you're ready."
                }
            }
            guard activeLoadID == loadID else { return }
            await appState.trackers.syncLinkedProgress(for: series, liveBooks: books)
            if activeLoadID == loadID { loadErrorMessage = nil }
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID else { return }
            if books.isEmpty { loadErrorMessage = error.localizedDescription }
        }
    }

    private func resumeIfRequested() {
        guard resumesReading, !didAttemptAutomaticResume else { return }
        didAttemptAutomaticResume = true
        if let preferredBookID,
           let preferred = books.first(where: { $0.key.remoteID == preferredBookID }) {
            presentReader(preferred)
            return
        }
        if let book = SeriesBookOrdering.inProgressBook(in: books) {
            presentReader(book)
        }
    }

    private func presentReader(_ book: Book) {
        appState.presentReader(
            book: book,
            seriesTitle: series.title,
            seriesReadingDirection: series.readingDirection,
            seriesTags: series.tags
        )
    }

    private func download(_ book: Book) async {
        guard let client = appState.client(for: book.key.serverID) else { return }
        do {
            try appState.downloads.enqueue(
                book: book,
                seriesTitle: series.title,
                seriesReadingDirection: series.readingDirection,
                seriesTags: series.tags,
                client: client
            )
        } catch { errorMessage = error.localizedDescription }
    }

    private func download(_ selected: [Book]) async {
        let downloaded = Set(downloadRecords.filter { $0.state == .complete }.map(\.id))
        endSelection()
        for book in selected where !downloaded.contains(book.id) {
            await download(book)
        }
    }

    private func setReadStatus(_ selected: [Book], read: Bool) async {
        guard !selected.isEmpty, !isApplyingBulkAction, let client = matchingClient else { return }
        isApplyingBulkAction = true
        defer { isApplyingBulkAction = false }
        let result: BulkReadStatusResult
        if selected.count == 1 {
            let succeeded = await progress.setReadStatus(book: selected[0], read: read, client: client)
            result = BulkReadStatusResult(succeeded: succeeded, appliedBooks: succeeded ? selected : [])
        } else {
            result = await progress.setReadStatus(books: selected, read: read, client: client)
        }
        result.appliedBooks.forEach(appState.clearReadingProgress(for:))
        if result.succeeded {
            endSelection()
        } else {
            selectedBookIDs.subtract(result.appliedBooks.map(\.id))
        }
        // Reload after a failure too: Komga applies books one at a time, so
        // an error can follow several books that were already updated.
        await load()
    }

    private func markPreviousRead(before book: Book) async {
        await setReadStatus(SeriesBookOrdering.unreadBooks(before: book, in: visibleBooks), read: true)
    }

    private func setWantToRead(_ included: Bool) async {
        guard !isChangingWantToRead, let client = matchingClient else { return }
        isChangingWantToRead = true
        defer { isChangingWantToRead = false }
        let previous = isInWantToRead
        isInWantToRead = included
        do {
            try await appState.setWantToRead(included, series: series, client: client)
        } catch {
            guard ProgressSyncFailurePolicy.shouldReport(error) else { return }
            isInWantToRead = previous
            errorMessage = included
                ? "Couldn't add \(series.title) to Want to Read. \(error.localizedDescription)"
                : "Couldn't remove \(series.title) from Want to Read. \(error.localizedDescription)"
        }
    }

    private func markRead(_ book: Book) async {
        guard let client = appState.client(for: book.key.serverID) else { return }
        if await progress.setReadStatus(book: book, read: true, client: client) {
            appState.clearReadingProgress(for: book)
            await load()
        }
    }

    private func markUnread(_ book: Book) async {
        guard let client = appState.client(for: book.key.serverID) else { return }
        if await progress.setReadStatus(book: book, read: false, client: client) {
            appState.clearReadingProgress(for: book)
            await load()
        }
    }

    private func setSeriesReadStatus(read: Bool) async {
        guard !isChangingSeriesReadStatus,
              let client = matchingClient,
              client.capabilities.supportsSeriesReadStatus else {
            return
        }
        isChangingSeriesReadStatus = true
        defer { isChangingSeriesReadStatus = false }
        if await progress.setReadStatus(series: series, read: read, client: client) {
            appState.clearReadingProgress(for: series)
            await load()
        }
    }

    @ViewBuilder private func bookActions(_ book: Book) -> some View {
        Button("Mark read", systemImage: "checkmark.circle") { Task { await markRead(book) } }
        Button("Mark unread", systemImage: "circle") { Task { await markUnread(book) } }
        if !SeriesBookOrdering.unreadBooks(before: book, in: visibleBooks).isEmpty {
            Button("Mark previous as read", systemImage: "text.badge.checkmark") {
                Task { await markPreviousRead(before: book) }
            }
            .disabled(isApplyingBulkAction)
        }
        Divider()
        Button("Download", systemImage: "arrow.down.circle") { Task { await download(book) } }
        Button("Select", systemImage: "checklist") { beginSelection(with: book) }
    }

    private func cacheBooks() {
        let context = appState.modelContainer.mainContext
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        })
        let existing = (try? context.fetch(descriptor)) ?? []
        var recordsByID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let liveIDs = Set(books.map(\.id))
        for record in existing where !liveIDs.contains(record.id) {
            context.delete(record)
        }
        let cachedAt = Date.now
        for book in books {
            guard let payload = try? JSONEncoder().encode(book) else { continue }
            if let record = recordsByID[book.id] {
                record.serverID = book.key.serverID.description
                record.remoteID = book.key.remoteID
                record.seriesID = book.seriesKey.remoteID
                record.payload = payload
                record.cachedAt = cachedAt
            } else {
                let record = CachedBookRecord(book: book)
                record.cachedAt = cachedAt
                context.insert(record)
                recordsByID[book.id] = record
            }
        }
        try? context.save()
    }

    private func cacheSeries() {
        appState.cacheSeriesForSystemIntegration([series])
    }

    private func loadCachedBooks() {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.serverID == serverID && $0.seriesID == seriesID })
        books = ((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? [])
            .compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
        books = SeriesBookOrdering.sorted(books)
    }
}

private struct TrackerLinkDestination: Identifiable {
    let id = UUID()
    let service: TrackerService
}

enum SeriesBookOrdering {
    static func inProgressBook(in books: [Book]) -> Book? {
        books.reduce(nil) { latest, book in
            guard !book.completed, book.readPage != nil else { return latest }
            guard let latest else { return book }
            let date = book.readProgressModifiedAt ?? .distantPast
            let latestDate = latest.readProgressModifiedAt ?? .distantPast
            if date != latestDate { return date > latestDate ? book : latest }
            return precedes(book, latest) ? book : latest
        }
    }

    /// Books that come before `book` in reading order and are not complete,
    /// regardless of the display order currently chosen on the series page.
    static func unreadBooks(before book: Book, in books: [Book]) -> [Book] {
        sorted(books).filter { !$0.completed && $0.id != book.id && precedes($0, book) }
    }

    static func sorted(_ books: [Book], descending: Bool = false) -> [Book] {
        let ascending = books.sorted(by: precedes)
        return descending ? Array(ascending.reversed()) : ascending
    }

    private static func precedes(_ lhs: Book, _ rhs: Book) -> Bool {
        if lhs.numberSort != rhs.numberSort { return lhs.numberSort < rhs.numberSort }
        let numberOrder = lhs.number.localizedStandardCompare(rhs.number)
        if numberOrder != .orderedSame { return numberOrder == .orderedAscending }
        let titleOrder = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.key.remoteID.localizedStandardCompare(rhs.key.remoteID) == .orderedAscending
    }
}

enum SeriesSelectionPolicy {
    static func selectedBooks(in visibleBooks: [Book], matching selectedIDs: Set<String>) -> [Book] {
        visibleBooks.filter { selectedIDs.contains($0.id) }
    }

    static func title(selectedCount: Int) -> String {
        switch selectedCount {
        case 0: "Select Books"
        case 1: "1 Selected"
        default: "\(selectedCount) Selected"
        }
    }

    static func unreadIDs(in visibleBooks: [Book]) -> Set<String> {
        Set(visibleBooks.lazy.filter { !$0.completed }.map(\.id))
    }
}

struct SeriesSelectionDrag {
    let anchor: String
    let order: [String]
    let initialSelection: Set<String>

    func selection(through destination: String) -> Set<String> {
        guard let start = order.firstIndex(of: anchor),
              let end = order.firstIndex(of: destination) else { return initialSelection }
        let range = order[min(start, end)...max(start, end)]
        return initialSelection.contains(anchor)
            ? initialSelection.subtracting(range)
            : initialSelection.union(range)
    }
}

private struct SeriesSelectionHandle: UIViewRepresentable {
    let onTap: () -> Void
    let onDrag: (CGPoint) -> Void
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(handle: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isAccessibilityElement = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drag(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.handle = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var handle: SeriesSelectionHandle

        init(handle: SeriesSelectionHandle) {
            self.handle = handle
        }

        @objc func tap() { handle.onTap() }

        @objc func drag(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed, .ended:
                handle.onDrag(recognizer.location(in: recognizer.view?.window))
                if recognizer.state == .ended { handle.onFinish() }
            case .cancelled, .failed:
                handle.onFinish()
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // A drag starting on a selection circle belongs to that handle.
            guard let scrollView = otherGestureRecognizer.view as? UIScrollView else { return false }
            return otherGestureRecognizer === scrollView.panGestureRecognizer
        }
    }
}

private struct BookRow: View {
    let book: Book
    let downloadState: DownloadState?
    var showsReadStatus = true

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.displayTitle)
                Text(metadata)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let page = book.readPage, !book.completed {
                    ThemedLinearProgress(value: Double(page) / Double(max(1, book.pageCount)))
                }
            }
            Spacer()
            BookDownloadIndicator(state: downloadState)
            if showsReadStatus { BookReadStatus(book: book) }
        }
        .contentShape(.rect)
        .padding(.vertical, 3)
    }

    private var metadata: String {
        var parts: [String] = []
        if book.number.caseInsensitiveCompare(book.displayTitle) != .orderedSame {
            parts.append("#\(book.number)")
        }
        parts.append("\(book.pageCount) \(book.contentKind == .epub ? "sections" : "pages")")
        parts.append(ByteCountFormatter.string(fromByteCount: book.sizeBytes, countStyle: .file))
        return parts.joined(separator: " · ")
    }

}

private struct BookReadStatus: View {
    let book: Book

    var body: some View {
        Image(systemName: book.completed ? "checkmark.circle.fill" : book.readPage == nil ? "circle" : "circle.lefthalf.filled")
            .foregroundStyle(book.completed ? .green : .secondary)
            .accessibilityLabel(book.completed ? "Read" : book.readPage == nil ? "Unread" : "Reading in progress")
            .accessibilityIdentifier("book.readStatus.\(book.key.remoteID)")
    }
}

private struct BookDownloadIndicator: View {
    let state: DownloadState?

    @ViewBuilder var body: some View {
        switch state {
        case .complete:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Downloaded")
        case .queued, .downloading:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Downloading")
        case .paused:
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel("Download paused")
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Download failed")
        case nil:
            EmptyView()
        }
    }
}

private struct SeriesBookKindPicker: UIViewRepresentable {
    @Binding var selection: SeriesBookKind
    let accent: Color
    let accentInk: Color

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: [String(localized: "Volumes"), String(localized: "Chapters")])
        control.accessibilityIdentifier = "series.bookKind"
        control.addTarget(context.coordinator, action: #selector(Coordinator.selectSegment(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegmentTintColor = UIColor(accent)
        control.setTitleTextAttributes([.foregroundColor: UIColor(accentInk)], for: .selected)
        control.selectedSegmentIndex = selection.rawValue
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: uiView.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    @MainActor
    final class Coordinator {
        var selection: Binding<SeriesBookKind>

        init(selection: Binding<SeriesBookKind>) {
            self.selection = selection
        }

        @objc func selectSegment(_ control: UISegmentedControl) {
            guard let kind = SeriesBookKind(rawValue: control.selectedSegmentIndex) else { return }
            selection.wrappedValue = kind
        }
    }
}

/// Kavita uses whole-volume archives and chapter files as separate readable entries.
enum SeriesBookKind: Int {
    case volume, chapter

    func includes(_ book: Book) -> Bool {
        (book.trackerProgressUnit == .volume) == (self == .volume)
    }

    static func isMixed(_ books: [Book]) -> Bool {
        books.contains { $0.trackerProgressUnit == .volume }
            && books.contains { $0.trackerProgressUnit != .volume }
    }
}
