import SwiftData
import SwiftUI

struct SeriesDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var downloadRecords: [DownloadRecord]
    @State private var series: Series
    @State private var books: [Book] = []
    @AppStorage("series.booksDescending") private var booksDescending = false
    @State private var showsTrackerLink = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadErrorMessage: String?
    @State private var trackerLinkReminder: String?
    @State private var didAttemptAutomaticResume = false
    @State private var isChangingSeriesReadStatus = false
    @State private var activeLoadID: UUID?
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
        let downloadStates = downloadRecords.reduce(into: [String: DownloadState]()) {
            $0[$1.id] = $1.state
        }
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
                        if !series.genres.isEmpty {
                            Text(series.genres.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !series.summary.isEmpty { Text(series.summary) }
            }
            .themedListRow()

            if let book = SeriesBookOrdering.inProgressBook(in: books) {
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
                HStack {
                    Text("Books").font(.headline)
                    Spacer()
                    Button {
                        booksDescending.toggle()
                    } label: {
                        Label(booksDescending ? "Descending" : "Ascending",
                              systemImage: booksDescending ? "arrow.down" : "arrow.up")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("series.sortOrder")
                    .accessibilityHint("Reverse the order of books")
                }
                if isLoading && books.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                if let loadErrorMessage, books.isEmpty, !isLoading {
                    LoadFailureView(title: "Couldn't load books", message: loadErrorMessage) {
                        Task { await load() }
                    }
                    .listRowSeparator(.hidden)
                }
                ForEach(booksDescending ? Array(books.reversed()) : books) { book in
                    HStack(spacing: 4) {
                        Button { presentReader(book) } label: {
                            BookRow(book: book, downloadState: downloadStates[book.id])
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
            }
            .themedListRow()
        }
        .themedScrollContent()
        .tint(theme.accent(for: series.libraryContentType, colorScheme: colorScheme))
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    appState.setPinned(!appState.isPinned(series), series: series)
                } label: {
                    Image(systemName: appState.isPinned(series) ? "pin.fill" : "pin")
                }
                .accessibilityLabel(appState.isPinned(series) ? "Unpin series" : "Pin series")
                .accessibilityIdentifier("series.togglePin")

                Menu {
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
                        Button("Tracker settings", systemImage: "link") { showsTrackerLink = true }
                    }
                    Button("Download unread books", systemImage: "arrow.down.circle") {
                        Task { for book in books where !book.completed { await download(book) } }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Series actions")
                    .accessibilityIdentifier("series.actions")
            }
        }
        .task(id: detailLoadTaskID) { await load() }
        .onChange(of: appState.readerDismissalRevision) {
            Task { await load() }
        }
        .sheet(isPresented: $showsTrackerLink) { TrackerLinkView(series: series) }
        .alert("Series error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "Unknown error") }
        .alert("Tracker link required", isPresented: Binding(
            get: { trackerLinkReminder != nil },
            set: { if !$0 { trackerLinkReminder = nil } }
        )) {
            Button("Configure") { showsTrackerLink = true }
            Button("Later", role: .cancel) {}
        } message: {
            Text(trackerLinkReminder ?? "")
        }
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
        do {
            async let refreshed = client.series(id: seriesKey.remoteID)
            async let page = client.allBooks(seriesID: seriesKey.remoteID)
            let (refreshedSeries, refreshedPage) = try await (refreshed, page)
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
            if books.contains(where: { $0.completed || $0.readPage != nil }) {
                switch await appState.trackers.prepareAutomaticTracking(for: series) {
                case .noAction:
                    break
                case .needsManualConfiguration(let services):
                    guard activeLoadID == loadID else { return }
                    let names = services.map(\.title).joined(separator: " and ")
                    trackerLinkReminder = "Tsundoku couldn't confidently match \(series.title) on \(names). Configure the tracker match now, or choose Later and use Tracker Settings whenever you're ready."
                }
            }
            guard activeLoadID == loadID else { return }
            await appState.trackers.syncLinkedProgress(for: series)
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
            let pages = book.contentKind == .epub ? [] : try await client.pages(book: book)
            try await appState.downloads.start(
                book: book,
                pages: pages,
                seriesTitle: series.title,
                seriesReadingDirection: series.readingDirection,
                seriesTags: series.tags,
                client: client
            )
        } catch { errorMessage = error.localizedDescription }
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
        Divider()
        Button("Download", systemImage: "arrow.down.circle") { Task { await download(book) } }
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

private struct BookRow: View {
    let book: Book
    let downloadState: DownloadState?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: book.completed ? "checkmark.circle.fill" : book.readPage == nil ? "circle" : "circle.lefthalf.filled")
                .foregroundStyle(book.completed ? .green : .secondary)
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
