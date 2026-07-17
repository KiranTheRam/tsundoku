import SwiftData
import SwiftUI

struct ReaderScreen: View {
    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let seriesTitle: String
    let seriesReadingDirection: String
    let seriesTags: [String]

    @State private var book: Book
    @State private var pages: [BookPage] = []
    @State private var currentPage = 0
    @State private var preferences = ReaderPreferences()
    @State private var showsChrome = true
    @State private var showsSettings = false
    @State private var errorMessage: String?
    @State private var loader = PageLoader()
    @State private var navigationRequestID = 0
    @State private var didRestorePreferences = false

    init(book: Book, seriesTitle: String, seriesReadingDirection: String, seriesTags: [String]) {
        _book = State(initialValue: book)
        self.seriesTitle = seriesTitle
        self.seriesReadingDirection = seriesReadingDirection
        self.seriesTags = seriesTags
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let client = appState.activeClient, !pages.isEmpty {
                    ReaderHost(
                        units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: geometry.size.width > geometry.size.height),
                        pages: pages,
                        book: book,
                        client: client,
                        loader: loader,
                        preferences: preferences,
                        initialPage: currentPage,
                        navigationRequestID: navigationRequestID,
                        onPageChanged: visiblePageChanged,
                        onPageSettled: pageSettled,
                        onToggleChrome: { withAnimation(.snappy) { showsChrome.toggle() } }
                    )
                    .id("\(book.id)-\(preferences.mode.rawValue)-\(preferences.spreadMode.rawValue)-\(geometry.size.width > geometry.size.height)")
                    .zIndex(0)
                } else {
                    ProgressView().tint(.white)
                }
                Color.black.opacity(max(0, 1 - preferences.brightness) * 0.8)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                    .zIndex(1)
                if showsChrome {
                    readerChrome
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(10)
                }
            }
        }
        .statusBarHidden(!preferences.showsStatusBar)
        .persistentSystemOverlays(showsChrome ? .automatic : .hidden)
        .task {
            restorePreferences()
            await load()
        }
        .onChange(of: preferences) { _, updated in
            guard didRestorePreferences else { return }
            appState.setReaderPreferences(updated)
        }
        .onDisappear {
            appState.setReaderPreferences(preferences)
            flushCurrentPage()
        }
        .overlay(alignment: .top) {
            if let notice = progress.syncNotice {
                ProgressSyncToast(notice: notice)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: progress.syncNotice)
        .sheet(isPresented: $showsSettings) { ReaderSettingsView(preferences: $preferences) }
        .alert("Reader error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button("Close") { dismiss() } } message: { Text(errorMessage ?? "") }
    }

    private var readerChrome: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close reader")
                .accessibilityIdentifier("reader.close")

                VStack(alignment: .leading, spacing: 2) {
                    Text(seriesTitle).font(.headline).lineLimit(1)
                    Text(book.displayTitle).font(.caption).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer()
                Button { toggleBookmark() } label: {
                    Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(isCurrentPageBookmarked ? "Remove bookmark" : "Add bookmark")
                .accessibilityIdentifier("reader.bookmark")

                Button { showsSettings = true } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Reader settings")
                .accessibilityIdentifier("reader.settings")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .readerChromePanel()
            .padding(.horizontal)
            .padding(.top, 8)
            Spacer()
            VStack(spacing: ReaderChromeMetrics.bottomPanelSpacing) {
                if let sliderRange = ReaderChromeMetrics.pageSliderRange(pageCount: pages.count) {
                    Slider(
                        value: Binding(get: { Double(currentPage) }, set: { currentPage = Int($0) }),
                        in: sliderRange,
                        step: 1,
                        onEditingChanged: { isEditing in
                            if !isEditing { navigationRequestID &+= 1 }
                        }
                    )
                } else if pages.isEmpty {
                    ProgressView()
                        .tint(.white)
                }
                HStack {
                    Button { Task { await moveToAdjacent(next: false) } } label: {
                        Label("Previous book", systemImage: "chevron.backward")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityIdentifier("reader.previousBook")

                    Spacer()
                    VStack(spacing: 2) {
                        Text(pages.isEmpty ? "Loading pages…" : "Page \(currentPage + 1) of \(pages.count)")
                        Text(preferences.mode.title).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    Spacer()

                    Button { Task { await moveToAdjacent(next: true) } } label: {
                        Label("Next book", systemImage: "chevron.forward")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityIdentifier("reader.nextBook")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, ReaderChromeMetrics.bottomPanelHorizontalPadding)
            .padding(.vertical, ReaderChromeMetrics.bottomPanelVerticalPadding)
            .readerChromePanel()
            .padding(.horizontal)
            .padding(.bottom, ReaderChromeMetrics.bottomPanelOuterPadding)
        }
        .foregroundStyle(.white)
    }

    private func load() async {
        guard let client = appState.activeClient else { return }
        do {
            async let loadedPages = client.pages(book: book)
            async let refreshedBook = client.book(id: book.key.remoteID)
            let (remotePages, remoteBook) = try await (loadedPages, refreshedBook)
            pages = remotePages
            book = remoteBook
            let pending = progress.pendingCheckpoint(for: remoteBook.key)
            currentPage = ReaderResumePosition.zeroBasedPage(
                remoteOneBasedPage: remoteBook.readPage,
                remoteModifiedAt: remoteBook.readProgressModifiedAt,
                pendingOneBasedPage: pending?.page,
                pendingObservedAt: pending?.observedAt,
                historyOneBasedPage: localHistory?.page,
                pageCount: pages.count
            )
        } catch { errorMessage = error.localizedDescription }
    }

    private func restorePreferences() {
        guard !didRestorePreferences else { return }
        if let saved = appState.readerPreferences() {
            preferences = saved
        } else {
            preferences.mode = defaultMode
            appState.setReaderPreferences(preferences)
        }
        didRestorePreferences = true
    }

    private func moveToAdjacent(next: Bool) async {
        guard let client = appState.activeClient else { return }
        flushCurrentPage()
        do {
            book = try await client.adjacentBook(from: book, next: next)
            pages = []
            currentPage = 0
            await load()
        } catch {
            errorMessage = next ? "There is no next book in this series." : "There is no previous book in this series."
        }
    }

    private var defaultMode: ReaderMode {
        let tags = seriesTags.map { $0.lowercased() }
        if tags.contains(where: { $0.contains("webtoon") || $0.contains("long strip") }) { return .verticalContinuous }
        switch seriesReadingDirection.lowercased() {
        case "left_to_right", "ltr": return .pagedLeftToRight
        case "vertical": return .verticalContinuous
        default: return .pagedRightToLeft
        }
    }

    private func visiblePageChanged(_ page: Int) {
        currentPage = page
    }

    private func pageSettled(_ page: Int) {
        currentPage = page
        guard let client = appState.activeClient else { return }
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: page, pageCount: pages.count, completed: page == pages.count - 1)
        progress.record(checkpoint, client: client, immediate: checkpoint.completed, noticePolicy: .silent)
        recordHistory(page: page + 1)
    }

    private func flushCurrentPage() {
        guard let client = appState.activeClient, !pages.isEmpty else { return }
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: currentPage, pageCount: pages.count)
        progress.record(checkpoint, client: client, immediate: true, noticePolicy: .afterReaderExit)
        recordHistory(page: checkpoint.page)
        progress.beginBackgroundFlush(client: client)
    }

    private var localHistory: HistoryRecord? {
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let descriptor = FetchDescriptor<HistoryRecord>(
            predicate: #Predicate { $0.bookID == bookID && $0.serverID == serverID },
            sortBy: [SortDescriptor(\.readAt, order: .reverse)]
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func recordHistory(page: Int) {
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.bookID == bookID && $0.serverID == serverID })
        if let record = try? modelContext.fetch(descriptor).first {
            record.page = page; record.readAt = .now
        } else { modelContext.insert(HistoryRecord(book: book, seriesTitle: seriesTitle, page: page)) }
        try? modelContext.save()
    }

    private var isCurrentPageBookmarked: Bool {
        let id = PageKey(book: book.key, index: currentPage).id
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate { $0.id == id })
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    private func toggleBookmark() {
        let key = PageKey(book: book.key, index: currentPage)
        let id = key.id
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try? modelContext.fetch(descriptor).first { modelContext.delete(existing) }
        else { modelContext.insert(BookmarkRecord(key: key, title: "\(seriesTitle) · \(book.displayTitle)")) }
        try? modelContext.save()
    }
}

extension View {
    func readerChromePanel() -> some View {
        background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.black.opacity(0.82))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(.white.opacity(0.16), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
        }
    }
}

enum ReaderChromeMetrics {
    static let bottomPanelSpacing: CGFloat = 6
    static let bottomPanelHorizontalPadding: CGFloat = 12
    static let bottomPanelVerticalPadding: CGFloat = 8
    static let bottomPanelOuterPadding: CGFloat = 6

    static func pageSliderRange(pageCount: Int) -> ClosedRange<Double>? {
        guard pageCount > 1 else { return nil }
        return 0...Double(pageCount - 1)
    }
}

enum ReaderResumePosition {
    static func zeroBasedPage(
        remoteOneBasedPage: Int?,
        remoteModifiedAt: Date?,
        pendingOneBasedPage: Int?,
        pendingObservedAt: Date?,
        historyOneBasedPage: Int?,
        pageCount: Int
    ) -> Int {
        guard pageCount > 0 else { return 0 }
        let pendingIsNewer = pendingOneBasedPage != nil && {
            guard let remoteModifiedAt else { return true }
            guard let pendingObservedAt else { return false }
            return pendingObservedAt > remoteModifiedAt
        }()
        let oneBasedPage: Int
        if pendingIsNewer {
            oneBasedPage = pendingOneBasedPage ?? 1
        } else if let remoteOneBasedPage {
            // A live content-server checkpoint is authoritative across devices. CloudKit
            // history is metadata/offline fallback and never wins by page number.
            oneBasedPage = remoteOneBasedPage
        } else {
            oneBasedPage = pendingOneBasedPage ?? historyOneBasedPage ?? 1
        }
        return min(max(0, oneBasedPage - 1), pageCount - 1)
    }
}

private struct ReaderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var preferences: ReaderPreferences

    var body: some View {
        NavigationStack {
            Form {
                Picker("Mode", selection: $preferences.mode) { ForEach(ReaderMode.allCases) { Text($0.title).tag($0) } }
                Picker("Spreads", selection: $preferences.spreadMode) { ForEach(SpreadMode.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                Picker("Wide pages", selection: $preferences.widePagePolicy) { ForEach(WidePagePolicy.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                Picker("Border crop", selection: $preferences.cropPolicy) { ForEach(CropPolicy.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                if preferences.mode == .verticalContinuous { Slider(value: $preferences.pageGap, in: 0...32, step: 1) { Text("Page gap") } }
                Slider(value: $preferences.brightness, in: 0.15...1) { Text("Brightness") }
                Toggle("Show status bar", isOn: $preferences.showsStatusBar)
                Toggle("Keep cover single", isOn: $preferences.keepsCoverSingle)
            }
            .navigationTitle("Reader")
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
