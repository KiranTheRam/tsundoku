import SwiftData
import SwiftUI
import UIKit

struct SeriesDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var series: Series
    @State private var books: [Book] = []
    @State private var bookKind: SeriesBookKind = .volume
    /// Read once and saved when toggled. `@AppStorage` redraws the page on
    /// every UserDefaults write, and each settled reader page writes some
    /// while this page sits beneath the reader.
    @State private var booksDescending = UserDefaults.standard.bool(forKey: SeriesDetailView.booksDescendingKey)
    @State private var trackerLinkDestination: TrackerLinkDestination?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadErrorMessage: String?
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
        "\(series.key.id):\(appState.client(for: series.key.serverID)?.profile.id.description ?? "pending")"
    }

    static let booksDescendingKey = "series.booksDescending"

    init(series: Series, preferredBookID: String? = nil, resumesReading: Bool = false) {
        _series = State(initialValue: series)
        self.preferredBookID = preferredBookID
        self.resumesReading = resumesReading
    }

    var body: some View {
        SeriesDownloads(ids: books.map(\.id)) { records in
            content(downloadRecords: records)
        }
    }

    private func content(downloadRecords: [DownloadRecord]) -> some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let accent = theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
        let downloads = downloadRecords.reduce(into: [String: DownloadRecord]()) {
            $0[$1.id] = $1
        }
        let visibleBooks = visibleBooks
        let orderedBooks = booksDescending ? Array(visibleBooks.reversed()) : visibleBooks
        let firstUnread = SeriesBookOrdering.firstUnread(in: visibleBooks)
        let selectedBooks = SeriesSelectionPolicy.selectedBooks(in: visibleBooks, matching: selectedBookIDs)
        let singleBook = singleBook
        return List {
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
                        if let singleBook {
                            Text(SingleBookPresentation.progressText(for: singleBook))
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("series.singleBook.progress")
                            ThemedLinearProgress(value: singleBook.readingProgress)
                        } else {
                            if SingleBookPresentation.showsBookCount(series: series, loadedBooks: books) {
                                Text("\(series.booksReadCount) of \(series.booksCount) books read")
                                    .foregroundStyle(.secondary)
                            }
                            ThemedLinearProgress(value: series.readingProgress)
                        }
                        if series.libraryContentType != .other {
                            trackerStatusButton
                        }
                        if !series.genres.isEmpty {
                            Text(series.genres.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                let summary = CatalogDescription.plainText(series.summary)
                if !summary.isEmpty { SeriesDescription(text: summary) }
            }
            .themedListRow()

            if let singleBook {
                singleBookSection(singleBook, downloadRecord: downloads[singleBook.id])
                    .themedListRow()
            }

            if singleBook == nil, !isSelecting, let book = SeriesBookOrdering.readingTarget(in: books, selectedKind: bookKind) {
                let started = book.readPage != nil || books.contains(where: \.completed)
                Section(started ? "Continue Reading" : "Start Reading") {
                    Button { presentReader(book) } label: {
                        HStack(spacing: 12) {
                            BookRow(book: book, download: downloads[book.id])
                            Image(systemName: "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("series.continueReading")
                    .accessibilityHint(book.readPage == nil
                        ? "Start \(book.displayTitle)"
                        : "Resume \(book.displayTitle) at your saved position")
                }
                .themedListRow()
            }

            if singleBook == nil {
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
                            selectableRow(book, downloadRecord: downloads[book.id], orderedBooks: orderedBooks)
                        } else {
                            bookRow(book, downloadRecord: downloads[book.id], firstUnread: firstUnread)
                        }
                    }
                } header: {
                    Button {
                        booksDescending.toggle()
                        UserDefaults.standard.set(booksDescending, forKey: Self.booksDescendingKey)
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
    }

    /// Filled star/pin states take the theme accent so they read as "on".
    private var activeToolbarTint: Color {
        appState.appAppearanceSettings.theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
    }

    @ViewBuilder private var seriesToolbarItems: some View {
        if matchingClient != nil, let isInWantToRead {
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
            if !books.isEmpty, singleBook == nil {
                Button("Select books", systemImage: "checklist") { beginSelection() }
                    .accessibilityIdentifier("series.selectBooks")
                Divider()
            }
            if matchingClient != nil, let book = singleBook {
                Button("Mark read", systemImage: "checkmark.circle") { Task { await markRead(book) } }
                Button("Mark unread", systemImage: "circle") { Task { await markUnread(book) } }
                Divider()
            } else if matchingClient != nil {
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
            if let book = singleBook {
                Button("Download", systemImage: "arrow.down.circle") { Task { await download(book) } }
            } else {
                Button("Download unread books", systemImage: "arrow.down.circle") {
                    Task { await download(books.filter { !$0.completed }) }
                }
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

    private func bookRow(_ book: Book, downloadRecord: DownloadRecord?, firstUnread: Book?) -> some View {
        HStack(spacing: 4) {
            Button { presentReader(book) } label: {
                BookRow(book: book, download: downloadRecord, showsReadStatus: false)
            }
            .buttonStyle(.plain)

            Menu {
                bookActions(book, firstUnread: firstUnread)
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
            bookActions(book, firstUnread: firstUnread)
        }
    }

    private func selectableRow(_ book: Book, downloadRecord: DownloadRecord?, orderedBooks: [Book]) -> some View {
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
                BookRow(book: book, download: downloadRecord)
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

    /// Kavita files every book in a series, so a standalone novel is a
    /// series of one. Such a page shows the book itself instead of a list.
    private var singleBook: Book? {
        SingleBookPresentation.book(in: books, isMixed: showsBookKinds)
    }

    private func singleBookSection(_ book: Book, downloadRecord: DownloadRecord?) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Button { presentReader(book) } label: {
                    Label(SingleBookPresentation.readActionTitle(for: book), systemImage: "book.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("series.singleBook.read")
                .accessibilityHint(book.readPage != nil && !book.completed
                    ? "Opens the reader at your saved position" : "Opens the reader")

                HStack(spacing: 8) {
                    Text(BookRow.metadata(for: book, includesNumber: false))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if downloadRecord?.state == .complete {
                        Label("Downloaded", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    } else if downloadRecord == nil {
                        Button { Task { await download(book) } } label: {
                            Label("Download", systemImage: "arrow.down.circle")
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("series.singleBook.download")
                    } else if let downloadRecord,
                              let title = SingleBookPresentation.downloadRetryTitle(for: downloadRecord.state) {
                        // The same resume the Downloads tab offers, so a
                        // paused or failed download can restart from here.
                        Button { appState.downloads.resume(downloadRecord) } label: {
                            Label(title, systemImage: downloadRecord.state == .failed ? "arrow.clockwise" : "play.circle")
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("series.singleBook.resumeDownload")
                    }
                }
                if let downloadRecord, let progress = BookDownloadProgress(record: downloadRecord) {
                    BookDownloadProgressView(progress: progress)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var showsBookKinds: Bool {
        matchingClient != nil && SeriesBookKind.isMixed(books)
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
        if resumesReading, !didAttemptAutomaticResume, let preferredBookID {
            let context = appState.modelContainer.mainContext
            let key = BookKey(serverID: series.key.serverID, remoteID: preferredBookID)
            if let record = DownloadReaderLauncher.completed(key, in: series.key, context: context),
               DownloadReaderLauncher.open(record, appState: appState, modelContext: context) == nil {
                didAttemptAutomaticResume = true
            }
        }
        isLoading = books.isEmpty
        defer {
            if activeLoadID == loadID { isLoading = false }
        }
        let seriesKey = series.key
        guard let client = matchingClient else { return }
        if isInWantToRead == nil {
            isInWantToRead = appState.cachedWantToReadSeriesIDs(for: seriesKey.serverID).contains(seriesKey.remoteID)
        }
        async let wantToReadState = try? await client.isInWantToRead(series)
        do {
            let (refreshedSeries, refreshedPage) = try await client.seriesDetails(id: seriesKey.remoteID)
            guard activeLoadID == loadID,
                  !Task.isCancelled,
                  appState.client(for: seriesKey.serverID) != nil else {
                return
            }
            series = refreshedSeries
            books = SeriesBookOrdering.sorted(refreshedPage)
            cacheBooks()
            cacheSeries()
            resumeIfRequested()
            isLoading = false
            if let liveWantToRead = await wantToReadState, activeLoadID == loadID, !isChangingWantToRead {
                isInWantToRead = liveWantToRead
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
        if let book = SeriesBookOrdering.automaticResumeTarget(in: books, preferredBookID: preferredBookID) {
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
        let ids = selected.map(\.id)
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { ids.contains($0.id) && $0.stateRaw == "complete" })
        let downloaded = Set(((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []).map(\.id))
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
        // Kavita may confirm one batch before a later batch fails.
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
              let client = matchingClient else {
            return
        }
        isChangingSeriesReadStatus = true
        defer { isChangingSeriesReadStatus = false }
        if await progress.setReadStatus(series: series, read: read, client: client) {
            appState.clearReadingProgress(for: series)
            await load()
        }
    }

    /// Every row builds these actions whenever the page redraws, so the
    /// earlier-unread check must not sort the series once per row.
    @ViewBuilder private func bookActions(_ book: Book, firstUnread: Book?) -> some View {
        Button("Mark read", systemImage: "checkmark.circle") { Task { await markRead(book) } }
        Button("Mark unread", systemImage: "circle") { Task { await markUnread(book) } }
        if SeriesBookOrdering.hasUnreadBooks(before: book, firstUnread: firstUnread) {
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

enum SeriesDescriptionReveal {
    // Start long descriptions at the same pace as shorter ones. Once the
    // clipping edge is well below the preview it can cover more ground.
    static func height(preview: CGFloat, full: CGFloat, progress: Double) -> CGFloat {
        guard preview > 0, full > preview else { return full }
        if progress <= 0 { return preview }
        if progress >= 1 { return full }
        return preview * pow(full / preview, CGFloat(progress))
    }
}

private struct SeriesDescription: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var previewHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    var body: some View {
        let overflows = previewHeight > 0 && fullHeight > previewHeight
        VStack(alignment: .leading, spacing: 0) {
            // Lay out the prose once. Animate the clipping edge inside the
            // row instead of asking List to animate between two text layouts.
            Text(text)
                .lineLimit(previewHeight == 0 ? 4 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                .keyframeAnimator(initialValue: 0.0, trigger: expanded) { prose, progress in
                    let fraction = reduceMotion ? (expanded ? 1.0 : 0.0) : progress
                    let height = SeriesDescriptionReveal.height(
                        preview: previewHeight, full: fullHeight, progress: fraction
                    )
                    prose
                        .frame(height: overflows ? height : nil, alignment: .top)
                        .clipped()
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.6),
                                    .init(color: .black.opacity(overflows ? 0.15 + 0.85 * fraction : 1), location: 1)
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        }
                } keyframes: { _ in
                    // A new trigger can start at the animator's initial zero.
                    // Anchor both ends so collapse traverses the reveal in reverse.
                    MoveKeyframe(expanded ? 0.0 : 1.0)
                    CubicKeyframe(expanded ? 1.0 : 0.0, duration: reduceMotion ? 0 : 0.38)
                }
                .contentShape(.rect)
                .onTapGesture { expanded.toggle() }
                .allowsHitTesting(overflows)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("series.description")
                .accessibilityHint(overflows ? (expanded ? "Collapse description" : "Expand description") : "")

            if overflows {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text(expanded ? "Show less" : "Show more")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("series.description.toggle")
            }
        }
        .background {
            Text(text)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
                .hidden()
        }
    }
}

/// How a series of exactly one book is presented.
enum SingleBookPresentation {
    /// The only book, once the series is known to hold just one. Series
    /// mixing volume and chapter files keep their tabs.
    static func book(in books: [Book], isMixed: Bool) -> Book? {
        guard books.count == 1, !isMixed else { return nil }
        return books[0]
    }

    /// Kavita's series lists count every series as one book until its
    /// details load, so a count is shown only when it is known to be real.
    static func showsBookCount(series: Series, loadedBooks: [Book]) -> Bool {
        loadedBooks.count > 1 || (loadedBooks.isEmpty && series.booksCount > 1)
    }

    /// The button that restarts an unfinished download, or nil while it is
    /// queued, running or complete.
    static func downloadRetryTitle(for state: DownloadState) -> String? {
        switch state {
        case .failed: "Retry Download"
        case .paused: "Resume Download"
        case .queued, .downloading, .complete: nil
        }
    }

    static func readActionTitle(for book: Book) -> String {
        if book.completed { return "Read Again" }
        return book.readPage == nil ? "Start Reading" : "Continue Reading"
    }

    static func progressText(for book: Book) -> String {
        let unit = book.contentKind == .epub ? "Section" : "Page"
        if book.completed { return "Read" }
        guard let page = book.readPage else {
            return "Unread · \(book.pageCount) \(unit.lowercased())\(book.pageCount == 1 ? "" : "s")"
        }
        let percent = ReadingProgressPolicy.percentLabel(book.readingProgress)
        return "\(unit) \(page) of \(book.pageCount) · \(percent)"
    }
}

private struct TrackerLinkDestination: Identifiable {
    let id = UUID()
    let service: TrackerService
}

enum SeriesBookOrdering {
    // Only the Series Details button offers to start an unread book.
    static func automaticResumeTarget(in books: [Book], preferredBookID: String?) -> Book? {
        if let preferredBookID, let preferred = books.first(where: { $0.key.remoteID == preferredBookID }) {
            return preferred
        }
        return inProgressBook(in: books)
    }

    static func readingTarget(in books: [Book], selectedKind: SeriesBookKind) -> Book? {
        if let active = inProgressBook(in: books) { return active }
        guard SeriesBookKind.isMixed(books) else { return firstUnread(in: books) }

        // Volume and chapter numbers are independent. Follow the latest completion,
        // using the picker when neither format has a more recent checkpoint.
        let latest = books.lazy.filter(\.completed).max { lhs, rhs in
            let left = lhs.readProgressModifiedAt ?? .distantPast
            let right = rhs.readProgressModifiedAt ?? .distantPast
            if left != right { return left < right }
            return !selectedKind.includes(lhs) && selectedKind.includes(rhs)
        }
        let kind = latest.map { $0.trackerProgressUnit == .volume ? SeriesBookKind.volume : .chapter } ?? selectedKind
        return books.lazy.filter { !$0.completed && kind.includes($0) }.min(by: precedes)
    }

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

    /// The earliest incomplete book in reading order. Rows use it to decide
    /// whether to offer Mark previous as read without sorting per row.
    static func firstUnread(in books: [Book]) -> Book? {
        books.lazy.filter { !$0.completed }.min(by: precedes)
    }

    /// Same answer as `!unreadBooks(before:in:).isEmpty` given the list's
    /// `firstUnread`: an earlier incomplete book exists exactly when the
    /// earliest one is a different book that precedes this one.
    static func hasUnreadBooks(before book: Book, firstUnread: Book?) -> Bool {
        guard let firstUnread, firstUnread.id != book.id else { return false }
        return precedes(firstUnread, book)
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

    func makeUIView(context: Context) -> SeriesSelectionHandleView {
        let view = SeriesSelectionHandleView()
        view.isAccessibilityElement = false
        view.actions = actions
        return view
    }

    func updateUIView(_ view: SeriesSelectionHandleView, context: Context) {
        view.actions = actions
    }

    private var actions: SeriesSelectionHandleView.Actions {
        .init(onTap: onTap, onDrag: onDrag, onFinish: onFinish)
    }
}

/// A selection circle. Taps toggle its row; a drag that starts here selects a
/// range and is tracked by the enclosing list's scroll view, so it continues
/// while the list auto-scrolls the starting row out of view.
final class SeriesSelectionHandleView: UIView {
    struct Actions {
        let onTap: () -> Void
        let onDrag: (CGPoint) -> Void
        let onFinish: () -> Void
    }

    var actions: Actions?
    private let tap = UITapGestureRecognizer()
    private weak var tapDependency: UIGestureRecognizer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        tap.addTarget(self, action: #selector(tapped))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { actions?.onTap() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let scrollView = enclosingScrollView else { return }
        let drag = SeriesSelectionDragController.controller(for: scrollView).recognizer
        if tapDependency !== drag {
            tap.require(toFail: drag)
            tapDependency = drag
        }
    }

    private var enclosingScrollView: UIScrollView? {
        var view = superview
        while let current = view {
            if let scrollView = current as? UIScrollView { return scrollView }
            view = current.superview
        }
        return nil
    }
}

private final class SeriesSelectionDragRecognizer: UIPanGestureRecognizer {
    var controller: SeriesSelectionDragController?
}

/// One per list. Extends a range selection from the circle where the drag
/// began and scrolls the list while the finger rests near its top or bottom.
@MainActor
final class SeriesSelectionDragController: NSObject, UIGestureRecognizerDelegate {
    fileprivate let recognizer = SeriesSelectionDragRecognizer()
    private weak var scrollView: UIScrollView?
    private var candidate: SeriesSelectionHandleView.Actions?
    private var actions: SeriesSelectionHandleView.Actions?
    private var location: CGPoint?
    private var speed: CGFloat = 0
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    static func controller(for scrollView: UIScrollView) -> SeriesSelectionDragController {
        if let existing = scrollView.gestureRecognizers?
            .lazy.compactMap({ ($0 as? SeriesSelectionDragRecognizer)?.controller }).first {
            return existing
        }
        return SeriesSelectionDragController(scrollView: scrollView)
    }

    private init(scrollView: UIScrollView) {
        self.scrollView = scrollView
        super.init()
        recognizer.addTarget(self, action: #selector(dragged(_:)))
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = self
        // The scroll view owns the recognizer, which owns this controller.
        recognizer.controller = self
        scrollView.addGestureRecognizer(recognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== scrollView {
            if let handle = current as? SeriesSelectionHandleView {
                candidate = handle.actions
                return candidate != nil
            }
            view = current.superview
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // A drag starting on a selection circle belongs to selection, not scrolling.
        otherGestureRecognizer === scrollView?.panGestureRecognizer
    }

    @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            actions = candidate
            fallthrough
        case .changed:
            let point = recognizer.location(in: recognizer.view?.window)
            location = point
            actions?.onDrag(point)
            updateAutoscroll(at: point)
        case .ended:
            actions?.onDrag(recognizer.location(in: recognizer.view?.window))
            finish()
        case .cancelled, .failed:
            finish()
        default:
            break
        }
    }

    private func finish() {
        stopAutoscroll()
        actions?.onFinish()
        actions = nil
        candidate = nil
        location = nil
    }

    private func updateAutoscroll(at point: CGPoint) {
        guard let scrollView, let window = scrollView.window else { return }
        let frame = scrollView.convert(scrollView.bounds, to: window)
        speed = SeriesSelectionAutoscroll.speed(
            fingerY: point.y,
            visibleTop: frame.minY + scrollView.adjustedContentInset.top,
            visibleBottom: frame.maxY - scrollView.adjustedContentInset.bottom
        )
        if speed == 0 {
            stopAutoscroll()
        } else if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
            lastTimestamp = nil
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let scrollView, let location else { stopAutoscroll(); return }
        let elapsed = lastTimestamp.map { min(0.05, link.timestamp - $0) } ?? link.duration
        lastTimestamp = link.timestamp
        let minimum = -scrollView.adjustedContentInset.top
        let maximum = max(
            minimum,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        let target = min(maximum, max(minimum, scrollView.contentOffset.y + speed * elapsed))
        guard abs(target - scrollView.contentOffset.y) >= 0.5 else { return }
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: false)
        // The finger rests while rows move beneath it.
        actions?.onDrag(location)
    }

    private func stopAutoscroll() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        speed = 0
    }
}

enum SeriesSelectionAutoscroll {
    /// Distance from the visible top or bottom where scrolling begins.
    static let edgeZone: CGFloat = 72
    /// Points per second with the finger at, or beyond, the visible edge.
    static let maximumSpeed: CGFloat = 1_100

    /// Negative scrolls up, positive scrolls down, zero stays put. Speed
    /// grows as the finger moves deeper into the edge zone.
    static func speed(fingerY: CGFloat, visibleTop: CGFloat, visibleBottom: CGFloat) -> CGFloat {
        guard visibleBottom - visibleTop > edgeZone * 2 else { return 0 }
        let upper = visibleTop + edgeZone
        let lower = visibleBottom - edgeZone
        if fingerY < upper {
            return -maximumSpeed * ramp((upper - fingerY) / edgeZone)
        }
        if fingerY > lower {
            return maximumSpeed * ramp((fingerY - lower) / edgeZone)
        }
        return 0
    }

    private static func ramp(_ depth: CGFloat) -> CGFloat {
        let clamped = min(1, max(0, depth))
        return clamped * clamped
    }
}

private struct BookRow: View {
    let book: Book
    let download: DownloadRecord?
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
                if let download, let progress = BookDownloadProgress(record: download) {
                    BookDownloadProgressView(progress: progress)
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: download.flatMap(BookDownloadProgress.init(record:)) == nil)
            Spacer()
            BookDownloadIndicator(state: download?.state)
            if showsReadStatus { BookReadStatus(book: book) }
        }
        .contentShape(.rect)
        .padding(.vertical, 3)
    }

    private var metadata: String { Self.metadata(for: book) }

    static func metadata(for book: Book, includesNumber: Bool = true) -> String {
        var parts: [String] = []
        if includesNumber, book.number.caseInsensitiveCompare(book.displayTitle) != .orderedSame {
            parts.append("#\(book.number)")
        }
        parts.append("\(book.pageCount) \(book.contentKind == .epub ? "sections" : "pages")")
        if book.sizeBytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: book.sizeBytes, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

}

/// Download progress for an unfinished download, shown beneath its book.
struct BookDownloadProgress: Equatable {
    let state: DownloadState
    let completedPages: Int
    let pageCount: Int
    let hasError: Bool

    init?(record: DownloadRecord) {
        guard record.state != .complete else { return nil }
        state = record.state
        completedPages = max(0, min(record.completedPages, record.pageCount))
        pageCount = max(0, record.pageCount)
        hasError = record.lastError != nil
    }

    init(state: DownloadState, completedPages: Int, pageCount: Int, hasError: Bool = false) {
        self.state = state
        self.completedPages = completedPages
        self.pageCount = pageCount
        self.hasError = hasError
    }

    var fraction: Double {
        pageCount > 0 ? Double(completedPages) / Double(pageCount) : 0
    }

    var label: String {
        let counts = pageCount > 0 ? "\(completedPages) of \(pageCount)" : nil
        switch state {
        case .queued: return completedPages > 0 ? "Queued · \(counts ?? "")" : "Waiting to download"
        case .downloading: return counts.map { "Downloading · \($0)" } ?? "Downloading"
        case .paused: return counts.map { "Paused · \($0)" } ?? "Paused"
        case .failed: return "Download failed"
        case .complete: return "Downloaded"
        }
    }
}

private struct BookDownloadProgressView: View {
    let progress: BookDownloadProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: progress.fraction)
                .progressViewStyle(.linear)
                .tint(tint)
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(progress.label)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(progress.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.label)
        .accessibilityValue(progress.fraction.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityIdentifier("book.downloadProgress")
    }

    /// Active downloads keep the series accent inherited from the page.
    private var tint: Color? {
        switch progress.state {
        case .failed: .red
        case .paused: .orange
        default: nil
        }
    }

    private var symbol: String {
        switch progress.state {
        case .queued: "clock"
        case .downloading: "arrow.down.circle"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        case .complete: "checkmark.circle"
        }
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
        case .queued, .downloading, .paused, .failed, nil:
            // Unfinished downloads show their progress beneath the title.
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

/// Limit progress updates to the books currently on this series screen.
private struct SeriesDownloads<Content: View>: View {
    @Query private var records: [DownloadRecord]
    let content: ([DownloadRecord]) -> Content

    init(ids: [String], @ViewBuilder content: @escaping ([DownloadRecord]) -> Content) {
        _records = Query(filter: #Predicate<DownloadRecord> { ids.contains($0.id) })
        self.content = content
    }

    var body: some View { content(records) }
}
