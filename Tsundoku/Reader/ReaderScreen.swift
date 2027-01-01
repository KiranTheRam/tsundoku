import SwiftData
import SwiftUI

struct ReaderScreen: View {
    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    let seriesTitle: String
    let seriesReadingDirection: String
    let seriesTags: [String]
    let opensDownloadedPackage: Bool
    let onClose: (() -> Void)?

    @State private var book: Book
    @State private var pages: [BookPage] = []
    @State private var displayUnits: [ReaderDisplayUnit] = []
    @State private var isLandscape = false
    @State private var currentPage = 0
    @State private var unsettledPage: PageKey?
    @State private var preferences = ReaderPreferences()
    @State private var showsChrome = true
    @State private var didCloseReader = false
    @State private var showsSettings = false
    @State private var settingsBaseline: ReaderPreferences?
    @State private var errorMessage: String?
    @State private var loader = PageLoader()
    @State private var navigationRequestID = 0
    @State private var centersVerticalNavigation = false
    @State private var didRestorePreferences = false
    @State private var scrubPage: Int?
    @State private var bookmarkFeedbackTrigger = 0
    @State private var adjacentBookFeedbackTrigger = 0
    @State private var lastStatisticsPosition: Int?
    @State private var preparedNextBook: PreparedReaderBook?
    @State private var preparedPreviousBook: PreparedReaderBook?
    @State private var adjacentTransitionDirection: Bool?
    @State private var showsAdjacentLoadingPill = false
    @State private var completedTransitionNotice: ReaderBookTransitionNotice?
    @State private var readerTransitionDirection = true
    @State private var progressConflict: ReaderProgressConflict?
    @State private var isResumePositionReady = false
    @State private var conflictSourceRemoteProgress: RemoteProgress?
    @State private var showsPageGrid = false
    @State private var gridBookmarkedPages: Set<Int> = []
    @State private var isLiveTextActive = false
    @State private var showsLiveTextNotice = false
    @State private var liveTextFeedbackTrigger = 0
    @State private var boundaryPull = ReaderBoundaryPullModel()
    @State private var pageTurnRequest: ReaderPageTurnRequest?

    init(
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String],
        opensDownloadedPackage: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        _book = State(initialValue: book)
        self.seriesTitle = seriesTitle
        self.seriesReadingDirection = seriesReadingDirection
        self.seriesTags = seriesTags
        self.opensDownloadedPackage = opensDownloadedPackage
        self.onClose = onClose
    }

    // Split from `body` so Xcode 26's type checker (used on GitHub's
    // runners) can handle the modifier chain in reasonable time.
    private var readerSurface: some View {
        GeometryReader { rootGeometry in
            let hostedBookID = book.id
            ZStack {
                GeometryReader { fullScreenGeometry in
                    ZStack {
                        Color.black
                        if progressConflict == nil, !pages.isEmpty, isResumePositionReady {
                            ReaderHost(
                                units: displayUnits,
                                pages: pages,
                                book: book,
                                client: opensDownloadedPackage ? nil : matchingClient,
                                loader: loader,
                                preferences: preferences,
                                initialPage: currentPage,
                                navigationRequestID: navigationRequestID,
                                centersVerticalNavigation: centersVerticalNavigation,
                                onPageChanged: { page in visiblePageChanged(page, hostedBookID: hostedBookID) },
                                onPageSettled: { page in pageSettled(page, hostedBookID: hostedBookID) },
                                onBoundaryReached: moveToAdjacent,
                                onToggleChrome: { withAnimation(.snappy) { showsChrome.toggle() } },
                                liveTextActive: isLiveTextActive,
                                onLiveTextRequested: {
                                    // Reveal chrome so the lit Live Text button
                                    // shows how to leave the mode; taps on text
                                    // no longer toggle chrome while it is on.
                                    withAnimation(.snappy) { showsChrome = true }
                                    setLiveTextActive(true)
                                },
                                onBoundaryPull: { pull in
                                    boundaryPull.update(hostedBookID == book.id ? pull : nil)
                                },
                                onReadingPageChanged: { page in
                                    guard !showsSettings, !didCloseReader, hostedBookID == book.id else { return }
                                    unsettledPage = PageKey(book: book.key, index: page)
                                },
                                pageTurnRequest: pageTurnRequest
                            )
                            .id("\(book.id)-\(preferences.mode.rawValue)-\(preferences.spreadMode.rawValue)")
                            .transition(readerContentTransition)
                            .zIndex(0)
                        } else if progressConflict == nil {
                            ProgressView().tint(.white)
                        }
                        if progressConflict == nil, preferences.mode == .verticalContinuous {
                            ReaderBoundaryPullIndicator(model: boundaryPull, topInset: rootGeometry.safeAreaInsets.top)
                                .zIndex(0.5)
                        }
                        if progressConflict == nil {
                            Color.black.opacity(max(0, 1 - preferences.brightness) * 0.8)
                                .allowsHitTesting(false)
                                .zIndex(1)
                        }
                    }
                    .onAppear { updateLayout(for: fullScreenGeometry.size) }
                    .onChange(of: fullScreenGeometry.size) { _, size in updateLayout(for: size) }
                }
                .ignoresSafeArea()

                if let progressConflict {
                    ReaderProgressConflictView(
                        conflict: progressConflict,
                        book: book,
                        pages: pages,
                        client: opensDownloadedPackage ? nil : matchingClient,
                        loader: loader,
                        preferences: preferences,
                        onChoose: chooseProgress,
                        onClose: closeReader
                    )
                    .zIndex(30)
                }

                ReaderChromeLayer {
                    if showsChrome, progressConflict == nil {
                        readerChrome(safeArea: rootGeometry.safeAreaInsets)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
                .zIndex(10)
                if showsAdjacentLoadingPill, let next = adjacentTransitionDirection {
                    Label(next ? "Loading next book…" : "Loading previous book…", systemImage: "books.vertical")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .readerChromePanel()
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(20)
                }
                if let notice = completedTransitionNotice {
                    ReaderBookTransitionBanner(notice: notice)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(21)
                }
                if showsLiveTextNotice {
                    VStack {
                        ReaderLiveTextBanner()
                            .padding(.top, showsChrome ? 76 : 12)
                        Spacer()
                    }
                    .transition(.opacity)
                    .zIndex(22)
                }
                if showsPageGrid, progressConflict == nil, !pages.isEmpty {
                    ReaderPageGridView(
                        book: book,
                        pageCount: pages.count,
                        currentPage: currentPage,
                        bookmarkedPages: gridBookmarkedPages,
                        client: opensDownloadedPackage ? nil : matchingClient,
                        loader: loader,
                        onSelect: jumpToPage,
                        onClose: { withAnimation(.easeOut(duration: 0.2)) { showsPageGrid = false } }
                    )
                    .transition(.opacity)
                    .zIndex(25)
                }
            }
        }
        .statusBarHidden(!preferences.showsStatusBar)
        .persistentSystemOverlays(showsChrome ? .automatic : .hidden)
        .task(id: matchingClient?.profile.id) {
            restorePreferences()
            guard matchingClient != nil || DownloadPaths.imageManifest(for: book) != nil else { return }
            await load()
        }
        .task(id: nextBookPrefetchKey) {
            guard shouldPrepareNextBook else { return }
            await prepareAdjacentBookIfNeeded(next: true)
        }
        .task(id: previousBookPrefetchKey) {
            guard shouldPreparePreviousBook else { return }
            await prepareAdjacentBookIfNeeded(next: false)
        }
        .task(id: adjacentTransitionDirection) {
            guard adjacentTransitionDirection != nil else {
                showsAdjacentLoadingPill = false
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, adjacentTransitionDirection != nil else { return }
            withAnimation(.snappy) { showsAdjacentLoadingPill = true }
        }
        .task(id: showsLiveTextNotice) {
            guard showsLiveTextNotice else { return }
            try? await Task.sleep(for: .milliseconds(2_600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsLiveTextNotice = false }
        }
        .task(id: completedTransitionNotice) {
            guard let notice = completedTransitionNotice else { return }
            try? await Task.sleep(for: .milliseconds(1_500))
            guard !Task.isCancelled, completedTransitionNotice == notice else { return }
            withAnimation(.easeOut(duration: 0.2)) { completedTransitionNotice = nil }
        }
    }

    // The modifier chain is split into small pieces with explicitly typed
    // closures: Xcode 26's type checker (used on GitHub's runners) gives up
    // on one long chain.
    private var readerWithChangeHandlers: some View {
        readerSurface
            .onChange(of: preferences) { (_: ReaderPreferences, _: ReaderPreferences) in
                guard didRestorePreferences else { return }
                rebuildDisplayUnits()
            }
            .onChange(of: book) { (_: Book, _: Book) in
                scrubPage = nil
                boundaryPull.update(nil)
            }
            .onChange(of: canScrubPages) { (_: Bool, canScrub: Bool) in
                if !canScrub { scrubPage = nil }
            }
            .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
                saveInterruptedProgress(phase)
            }
            .onChange(of: appState.readerSettingsRevision) { (_: Int, _: Int) in
                // Settings arriving from another device apply to an open
                // reader, except while its settings are being edited.
                guard didRestorePreferences, !showsSettings else { return }
                reloadSavedPreferences()
            }
    }

    private var readerWithSyncToast: some View {
        readerWithChangeHandlers
            .overlay(alignment: .top) { syncToast }
            .animation(.snappy(duration: 0.3), value: progress.syncNotice)
    }

    @ViewBuilder private var syncToast: some View {
        if let notice = progress.syncNotice {
            ProgressSyncToast(notice: notice)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var readerWithLifecycle: some View {
        readerWithSyncToast
            .sensoryFeedback(.selection, trigger: scrubPage) { (_: Int?, page: Int?) -> Bool in page != nil }
            .sensoryFeedback(.impact(weight: .light), trigger: bookmarkFeedbackTrigger, condition: Self.increased)
            .sensoryFeedback(.impact(weight: .medium), trigger: adjacentBookFeedbackTrigger, condition: Self.increased)
            .sensoryFeedback(.impact(weight: .light), trigger: liveTextFeedbackTrigger, condition: Self.increased)
    }

    private static func increased(_ old: Int, _ new: Int) -> Bool { new > old }

    private var showsErrorAlert: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        readerWithLifecycle
        .readerRemoteControls(isActive: acceptsRemoteControls, perform: performRemoteAction)
        .onChange(of: showsSettings) { _, shows in
            // Time in settings is not reading; the next page report after
            // the sheet closes starts a new session.
            if shows { appState.endReadingSession() }
        }
        .sheet(isPresented: $showsSettings, onDismiss: discardSettingsChanges) {
            ReaderSettingsView(
                preferences: $preferences,
                baseline: settingsBaseline,
                seriesTitle: appState.readerSettingsSeriesTitle(for: book, presentedTitle: seriesTitle),
                onSave: saveSettings
            )
        }
        .alert("Reader error", isPresented: showsErrorAlert) { Button("OK", role: .cancel) {} } message: { Text(errorMessage ?? "") }
    }

    /// Laid out in a container that ignores the top and bottom safe areas
    /// (see `ReaderChromeLayer`), so the top panel can sit just under the
    /// Dynamic Island and the bottom panel can drop into the home
    /// indicator's area.
    private func readerChrome(safeArea: EdgeInsets) -> some View {
        let isRegularWidth = horizontalSizeClass == .regular
        let topControlSize = ReaderChromeMetrics.topControlSize(isRegularWidth: isRegularWidth)
        let sideInset = ReaderChromeMetrics.panelSideInset(safeAreaBottom: safeArea.bottom)
        let titleLines = ReaderTitleLines.image(seriesTitle: seriesTitle, bookTitle: book.displayTitle)
        let topBarScreenTop = ReaderChromeMetrics.topBarScreenTop(
            topSafeArea: safeArea.top, isRegularWidth: isRegularWidth
        )

        return VStack {
            HStack {
                Button { closeReader() } label: {
                    Image(systemName: "xmark")
                        .readerTopBarSymbol()
                        .frame(width: topControlSize, height: topControlSize)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close reader")
                .accessibilityIdentifier("reader.close")

                VStack(alignment: .leading, spacing: 2) {
                    Text(titleLines.primary).font(.headline).lineLimit(1)
                    if let secondary = titleLines.secondary {
                        Text(secondary).font(.caption).lineLimit(1)
                    }
                }
                .layoutPriority(1)
                Spacer()
                ReaderBookmarkButton(book: book.key, page: currentPage, size: topControlSize, toggle: toggleBookmark)

                Menu {
                    Button("Reader settings", systemImage: "gearshape") {
                        reloadSavedPreferences()
                        settingsBaseline = preferences
                        showsSettings = true
                    }
                    .disabled(!didRestorePreferences || adjacentTransitionDirection != nil)
                    .accessibilityIdentifier("reader.settings")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .readerTopBarSymbol()
                        .frame(width: topControlSize, height: topControlSize)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Reader options")
                .accessibilityIdentifier("reader.readerOptions")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .readerChromePanel(followsScreenCorners: true)
            .padding(.horizontal, sideInset)
            .padding(.top, topBarScreenTop)
            Spacer()
            if let scrubPage, !pages.isEmpty {
                ReaderScrubPreview(
                    book: book,
                    page: scrubPage,
                    client: opensDownloadedPackage ? nil : matchingClient,
                    loader: loader
                )
                .padding(.bottom, 8)
                .transition(.opacity)
            }
            VStack(spacing: ReaderChromeMetrics.bottomPanelSpacing) {
                if let sliderRange = ReaderChromeMetrics.pageSliderRange(pageCount: pages.count) {
                    ReaderPageSlider(
                        value: Double(scrubPage ?? currentPage),
                        range: sliderRange,
                        label: "Page",
                        onPreview: { value in
                            scrubPage = canScrubPages ? value.map { Int($0) } : nil
                        },
                        onCommit: { value in
                            let page = Int(value)
                            guard canScrubPages, pages.indices.contains(page), page != currentPage else { return }
                            currentPage = page
                            lastStatisticsPosition = page + 1
                            centersVerticalNavigation = false
                            navigationRequestID &+= 1
                        }
                    )
                    .disabled(!canScrubPages)
                    .accessibilityIdentifier("reader.pageSlider")
                } else if pages.isEmpty {
                    ProgressView()
                        .tint(.white)
                }
                HStack(spacing: 0) {
                    Button { Task { _ = await moveToAdjacent(next: false) } } label: {
                        Label("Previous book", systemImage: "backward.end")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityIdentifier("reader.previousBook")
                    .disabled(opensDownloadedPackage || matchingClient == nil)

                    Button { openPageGrid() } label: {
                        Label("Pages", systemImage: "square.grid.2x2")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityHint("Shows every page so you can jump to one")
                    .accessibilityIdentifier("reader.pageGrid.open")
                    .disabled(pages.isEmpty)

                    Spacer(minLength: 4)
                    VStack(spacing: 2) {
                        Text(currentPageLabel)
                            .font(.subheadline.monospacedDigit())
                        Text(preferences.mode.title)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)

                    if ReaderLiveText.isSupported {
                        Button { setLiveTextActive(!isLiveTextActive) } label: {
                            Label(
                                isLiveTextActive ? "Turn Off Live Text" : "Live Text",
                                systemImage: "text.viewfinder"
                            )
                            .labelStyle(.iconOnly)
                            .foregroundStyle(isLiveTextActive ? Color.black : Color.white)
                            .frame(width: 34, height: 34)
                            .background(isLiveTextActive ? Color.white : Color.clear, in: .rect(cornerRadius: 8))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                        }
                        .accessibilityHint("Select, copy, look up, or translate text on the page")
                        .accessibilityIdentifier("reader.liveText")
                        .disabled(pages.isEmpty)
                    } else {
                        Color.clear.frame(width: 44, height: 44)
                    }

                    Button { Task { _ = await moveToAdjacent(next: true) } } label: {
                        Label("Next book", systemImage: "forward.end")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityIdentifier("reader.nextBook")
                    .disabled(opensDownloadedPackage || matchingClient == nil)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, ReaderChromeMetrics.bottomPanelHorizontalPadding)
            .padding(.vertical, ReaderChromeMetrics.bottomPanelVerticalPadding)
            .readerChromePanel(followsScreenCorners: true)
            .padding(.horizontal, sideInset)
            .padding(.bottom, ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom: safeArea.bottom))
        }
        .foregroundStyle(.white)
    }

    private func openPageGrid() {
        guard !pages.isEmpty else { return }
        gridBookmarkedPages = bookmarkedPageIndexes()
        withAnimation(.easeOut(duration: 0.2)) { showsPageGrid = true }
    }

    private func jumpToPage(_ page: Int) {
        guard let destination = ReaderPageThumbnailMetrics.clampedPage(page, pageCount: pages.count) else { return }
        // Like a slider jump, skipping ahead is navigation rather than reading,
        // so statistics resume counting from the destination page.
        currentPage = destination
        lastStatisticsPosition = destination + 1
        centersVerticalNavigation = true
        navigationRequestID &+= 1
        withAnimation(.easeOut(duration: 0.2)) { showsPageGrid = false }
    }

    private func setLiveTextActive(_ active: Bool) {
        guard active != isLiveTextActive else { return }
        withAnimation(.snappy) {
            isLiveTextActive = active
            showsLiveTextNotice = active
        }
        if active { liveTextFeedbackTrigger &+= 1 }
    }

    private func bookmarkedPageIndexes() -> Set<Int> {
        let serverID = book.key.serverID.description
        let bookID = book.key.remoteID
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.bookID == bookID && $0.locator == nil
        })
        return Set(((try? modelContext.fetch(descriptor)) ?? []).map(\.page))
    }

    private func load() async {
        // Install the controller only after resume selection, so its initial
        // position cannot race a late progress response or overwrite user input.
        guard pages.isEmpty else { return }
        let downloadedPages = DownloadPaths.imageManifest(for: book)
        if opensDownloadedPackage {
            guard let downloadedPages else {
                errorMessage = "The downloaded package is incomplete or unavailable."
                return
            }
            let remote = await matchingClient?.downloadedBookProgress(for: book)
            guard !Task.isCancelled else { return }
            installPages(downloadedPages, book: book, remote: remote)
            return
        }
        if let downloadedPages {
            let refreshed = await matchingClient?.downloadedBookMetadata(for: book)
            guard !Task.isCancelled else { return }
            if let refreshed, refreshed.contentRevision != book.contentRevision,
               let client = matchingClient {
                do {
                    let freshPages = try await client.pages(book: refreshed)
                    try Task.checkCancellation()
                    installPages(freshPages, book: refreshed, remote: imageProgress(for: refreshed))
                } catch {
                    if !Task.isCancelled { errorMessage = error.localizedDescription }
                }
            } else {
                installPages(downloadedPages, book: refreshed ?? book, remote: refreshed.map(imageProgress))
            }
            return
        }
        if let client = matchingClient {
            do {
                let remoteBook = try await client.book(id: book.key.remoteID)
                let remotePages = try await client.pages(book: remoteBook)
                try Task.checkCancellation()
                installPages(remotePages, book: remoteBook, remote: imageProgress(for: remoteBook))
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
        if errorMessage == nil {
            errorMessage = "This book is not available offline."
        }
    }

    private func imageProgress(for value: Book) -> RemoteProgress {
        RemoteProgress(position: value.readPage, completed: value.completed,
                       modifiedAt: value.readProgressModifiedAt, epubLocator: nil)
    }

    private func installPages(_ loadedPages: [BookPage], book loadedBook: Book, remote: RemoteProgress?) {
        let resolvedBook = loadedBook.key == book.key && book.trackerProgressUnit == .volume
            && loadedBook.trackerProgressUnit != .volume
            ? loadedBook.withCatalogLabel(from: book) : loadedBook
        let history = localHistory(for: resolvedBook.key)
        book = resolvedBook
        pages = loadedPages
        rebuildDisplayUnits()
        if let remote, let conflict = progress.ambiguousResumeConflict(
            book: resolvedBook, remote: remote, history: history,
            providerName: matchingClient?.providerName ?? "Content server", pageCount: loadedPages.count
        ) {
            progressConflict = conflict
            conflictSourceRemoteProgress = remote
            isResumePositionReady = false
            return
        }

        let location = progress.resumeLocation(
            book: resolvedBook, remote: remote, history: history,
            offlineFallbackPage: resolvedBook.completed ? loadedPages.count : resolvedBook.readPage
        )
        currentPage = location.zeroBasedPage(pageCount: loadedPages.count)
        lastStatisticsPosition = currentPage + 1
        progressConflict = nil
        conflictSourceRemoteProgress = nil
        isResumePositionReady = true
    }

    private var currentPageLabel: String {
        guard !pages.isEmpty else { return "Loading pages…" }
        let displayedPage = scrubPage ?? currentPage
        if preferences.mode != .verticalContinuous,
           let range = displayUnits.first(where: { $0.segments.contains { $0.pageIndex == displayedPage } })?.pageRange,
           range.lowerBound != range.upperBound {
            return "Pages \(range.lowerBound + 1)–\(range.upperBound + 1) of \(pages.count)"
        }
        return "Page \(displayedPage + 1) of \(pages.count)"
    }

    /// Bound keyboard, controller and Apple Pencil presses reach the reader
    /// only while a page is on screen and nothing covers it.
    private var acceptsRemoteControls: Bool {
        !didCloseReader && !showsSettings && !showsPageGrid && progressConflict == nil
            && isResumePositionReady && !pages.isEmpty
            // Live Text selection and the error alert cover the page too.
            && !isLiveTextActive && errorMessage == nil
    }

    private func performRemoteAction(_ action: ReaderRemoteAction) {
        switch action {
        case .nextPage, .previousPage:
            let id = (pageTurnRequest?.id ?? 0) &+ 1
            pageTurnRequest = ReaderPageTurnRequest(id: id, next: action == .nextPage)
        case .toggleControls:
            withAnimation(.snappy) { showsChrome.toggle() }
        }
    }

    private var canScrubPages: Bool {
        showsChrome && progressConflict == nil && !showsSettings && !showsPageGrid && !didCloseReader
    }

    private func closeReader() {
        guard !didCloseReader else { return }
        didCloseReader = true
        if isResumePositionReady, progressConflict == nil { finishCheckpoint(event: .readerExit) }
        appState.endReadingSession()
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func chooseProgress(_ choice: ReaderProgressChoice) {
        currentPage = choice.zeroBasedPage
        lastStatisticsPosition = choice.oneBasedPage
        switch choice.origin {
        case .provider:
            progress.acceptProviderProgress(conflictSourceRemoteProgress, for: book)
        case .tsundoku:
            progress.recordExplicitSelection(
                book: book,
                oneBasedPage: choice.oneBasedPage,
                pageCount: pages.count,
                client: matchingClient
            )
        }
        recordHistory(page: choice.oneBasedPage)
        progressConflict = nil
        conflictSourceRemoteProgress = nil
        isResumePositionReady = true
    }

    private func restorePreferences() {
        guard !didRestorePreferences else { return }
        reloadSavedPreferences()
        didRestorePreferences = true
    }

    private func reloadSavedPreferences() {
        appState.refreshReaderSettings()
        let defaults: ReaderPreferences
        if let saved = appState.readerPreferences() {
            defaults = saved
        } else {
            defaults = ReaderPreferences(mode: defaultMode(for: book))
            appState.setReaderPreferences(defaults, inferred: true)
        }
        preferences = appState.readerPreferences(for: book.seriesKey, defaults: defaults)
    }

    private func saveSettings(_ scope: ReaderPreferenceScope) throws {
        guard let baseline = settingsBaseline else { return }
        preferences = try appState.saveReaderPreferences(
            preferences, comparedTo: baseline, for: book.seriesKey, scope: scope
        )
        settingsBaseline = nil
    }

    private func discardSettingsChanges() {
        guard let baseline = settingsBaseline else { return }
        preferences = baseline
        settingsBaseline = nil
    }

    private func moveToAdjacent(next: Bool) async -> Bool {
        guard adjacentTransitionDirection == nil,
              !showsSettings,
              !opensDownloadedPackage,
              let client = matchingClient else { return false }
        let sourceBook = book
        let sourcePages = pages
        adjacentTransitionDirection = next
        finishCheckpoint(event: .bookTransition)
        do {
            let prepared: PreparedReaderBook
            if let cached = preparedAdjacentBook(next: next, sourceBookID: sourceBook.id) {
                prepared = cached
            } else {
                prepared = try await loadAdjacentBook(from: sourceBook, next: next, client: client)
            }
            try Task.checkCancellation()
            guard book.id == sourceBook.id else {
                adjacentTransitionDirection = nil
                return false
            }
            let destinationPage = ReaderBookTransitionPolicy.destinationPage(
                next: next,
                pageCount: prepared.pages.count
            )
            let reversePreparedBook = PreparedReaderBook(
                sourceBookID: prepared.book.id,
                book: sourceBook,
                pages: sourcePages
            )
            readerTransitionDirection = next
            let notice = ReaderBookTransitionNotice(next: next, book: prepared.book)
            let destinationPreferences = prepared.book.seriesKey == sourceBook.seriesKey
                ? preferences
                : appState.readerPreferences(
                    for: prepared.book.seriesKey,
                    defaults: appState.readerPreferences() ?? ReaderPreferences(
                        mode: defaultMode(for: prepared.book)
                    )
                )
            withAnimation(readerBookTransitionAnimation) {
                book = prepared.book
                unsettledPage = nil
                preferences = destinationPreferences
                pages = prepared.pages
                currentPage = destinationPage
                lastStatisticsPosition = destinationPage + 1
                if next {
                    preparedNextBook = nil
                    preparedPreviousBook = reversePreparedBook
                } else {
                    preparedPreviousBook = nil
                    preparedNextBook = reversePreparedBook
                }
                rebuildDisplayUnits()
                completedTransitionNotice = notice
                showsAdjacentLoadingPill = false
            }
            adjacentBookFeedbackTrigger &+= 1
            adjacentTransitionDirection = nil
            return true
        } catch is CancellationError {
            showsAdjacentLoadingPill = false
            adjacentTransitionDirection = nil
            return false
        } catch {
            showsAdjacentLoadingPill = false
            adjacentTransitionDirection = nil
            errorMessage = next ? "There is no next book in this series." : "There is no previous book in this series."
            return false
        }
    }

    private func prepareAdjacentBookIfNeeded(next: Bool) async {
        guard preparedAdjacentBook(next: next, sourceBookID: book.id) == nil,
              let client = matchingClient else { return }
        let sourceBook = book
        do {
            let prepared = try await loadAdjacentBook(from: sourceBook, next: next, client: client)
            guard !Task.isCancelled, book.id == sourceBook.id else { return }
            if next {
                preparedNextBook = prepared
            } else {
                preparedPreviousBook = prepared
            }

            let targetPage = ReaderBookTransitionPolicy.destinationPage(
                next: next,
                pageCount: prepared.pages.count
            )
            let units = ReaderPagePlanner.units(
                pages: prepared.pages,
                preferences: preferences,
                landscape: isLandscape
            )
            guard let unit = units.first(where: { unit in
                unit.segments.contains { $0.pageIndex == targetPage }
            }) else { return }
            for segment in unit.segments {
                guard !Task.isCancelled else { return }
                _ = try? await loader.image(
                    for: prepared.book,
                    segment: segment,
                    cropPolicy: preferences.cropPolicy,
                    client: client,
                    priority: .prefetch
                )
            }
        } catch is CancellationError {
            return
        } catch {
            // Reaching the boundary performs a visible retry and reports any
            // failure. Speculative preparation remains silent.
        }
    }

    private func loadAdjacentBook(
        from sourceBook: Book,
        next: Bool,
        client: ServerClient
    ) async throws -> PreparedReaderBook {
        let adjacentBook = try await client.adjacentBook(from: sourceBook, next: next)
        guard adjacentBook.contentKind != .epub else {
            throw ServerClientError.unsupported("The adjacent item uses the EPUB reader.")
        }
        let adjacentPages = try await client.pages(book: adjacentBook)
        guard !adjacentPages.isEmpty else {
            throw ServerClientError.unsupported("The adjacent book has no readable pages.")
        }
        return PreparedReaderBook(
            sourceBookID: sourceBook.id,
            book: adjacentBook,
            pages: adjacentPages
        )
    }

    private var shouldPrepareNextBook: Bool {
        !opensDownloadedPackage &&
            matchingClient != nil &&
            !pages.isEmpty &&
            currentPage >= max(0, pages.count - 7)
    }

    private var shouldPreparePreviousBook: Bool {
        !opensDownloadedPackage &&
            matchingClient != nil &&
            !pages.isEmpty &&
            currentPage <= min(6, pages.count - 1)
    }

    private var nextBookPrefetchKey: String {
        "\(book.id):\(shouldPrepareNextBook)"
    }

    private var previousBookPrefetchKey: String {
        "\(book.id):\(shouldPreparePreviousBook)"
    }

    private func preparedAdjacentBook(next: Bool, sourceBookID: String) -> PreparedReaderBook? {
        let prepared = next ? preparedNextBook : preparedPreviousBook
        return prepared?.sourceBookID == sourceBookID ? prepared : nil
    }

    private var readerBookTransitionAnimation: Animation {
        accessibilityReduceMotion
            ? .easeOut(duration: 0.12)
            : .smooth(duration: 0.34)
    }

    private var readerContentTransition: AnyTransition {
        guard !accessibilityReduceMotion else { return .opacity }
        let edge = ReaderBookTransitionMotion.insertionEdge(
            mode: preferences.mode,
            next: readerTransitionDirection
        ).swiftUIEdge
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .opacity
        )
    }

    private func defaultMode(for book: Book) -> ReaderMode {
        let tags = seriesTags.map { $0.lowercased() }
        if tags.contains(where: { $0.contains("webtoon") || $0.contains("long strip") }) { return .verticalContinuous }
        let direction: String
        if case .readingList = book.remoteContext.sequence {
            direction = book.remoteContext.readingDirection ?? seriesReadingDirection
        } else {
            direction = seriesReadingDirection
        }
        switch direction.lowercased() {
        case "left_to_right", "ltr": return .pagedLeftToRight
        case "vertical": return .verticalContinuous
        default: return .pagedRightToLeft
        }
    }

    private func visiblePageChanged(_ page: Int, hostedBookID: String) {
        guard ReaderBookCallbackGate.accepts(hostedBookID: hostedBookID, currentBookID: book.id) else { return }
        currentPage = page
        if !showsSettings, !didCloseReader, scenePhase == .active {
            appState.noteReadingActivity(book: book, seriesTitle: seriesTitle)
        }
    }

    private func saveInterruptedProgress(_ phase: ScenePhase) {
        if phase != .active { appState.endReadingSession() }
        guard phase != .active, !didCloseReader,
              let unsettledPage, unsettledPage.book == book.key else { return }
        pageSettled(unsettledPage.index, hostedBookID: book.id)
    }

    private func pageSettled(_ page: Int, hostedBookID: String) {
        // The outgoing UIKit reader can finish its drag callbacks while SwiftUI
        // is installing the adjacent book. Never apply a late old-book page to
        // the incoming book's history, statistics, or provider checkpoint.
        guard !showsSettings,
              !didCloseReader,
              ReaderBookCallbackGate.accepts(hostedBookID: hostedBookID, currentBookID: book.id) else { return }
        currentPage = page
        let position = page + 1
        if let previous = lastStatisticsPosition {
            appState.recordReadingAdvance(
                book: book,
                seriesTitle: seriesTitle,
                from: previous,
                to: position
            )
        }
        lastStatisticsPosition = position
        savePage(page, event: scenePhase == .active ? .reading : .appSwitch)
    }

    private func finishCheckpoint(event: ReaderCheckpointEvent) {
        if let unsettledPage, unsettledPage.book == book.key {
            savePage(unsettledPage.index, event: event)
        } else {
            progress.finishReaderCheckpoint(book: book, page: currentPage + 1, client: matchingClient, event: event)
        }
    }

    private func savePage(_ page: Int, event: ReaderCheckpointEvent) {
        guard !pages.isEmpty else { return }
        unsettledPage = nil
        let checkpoint = ReaderBookTransitionPolicy.outgoingCheckpoint(
            book: book,
            currentPage: page,
            pageCount: pages.count
        )
        progress.saveReaderCheckpoint(checkpoint, client: matchingClient, event: event)
        recordHistory(page: checkpoint.page)
    }

    private func updateLayout(for size: CGSize) {
        let landscape = size.width > size.height
        guard landscape != isLandscape || displayUnits.isEmpty else { return }
        isLandscape = landscape
        rebuildDisplayUnits()
    }

    private func rebuildDisplayUnits() {
        displayUnits = ReaderPagePlanner.units(
            pages: pages,
            preferences: preferences,
            landscape: isLandscape
        )
    }

    private func localHistory(for key: BookKey) -> HistoryRecord? {
        let bookID = key.remoteID
        let serverID = key.serverID.description
        let descriptor = FetchDescriptor<HistoryRecord>(
            predicate: #Predicate { $0.bookID == bookID && $0.serverID == serverID },
            sortBy: [SortDescriptor(\.readAt, order: .reverse)]
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func recordHistory(page: Int) {
        appState.recordHistory(book: book, seriesTitle: seriesTitle, page: page)
    }

    private var matchingClient: ServerClient? {
        appState.client(for: book.key.serverID)
    }

    private func toggleBookmark() {
        let key = PageKey(book: book.key, index: currentPage)
        let id = key.id
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try? modelContext.fetch(descriptor).first { modelContext.delete(existing) }
        else { modelContext.insert(BookmarkRecord(key: key, title: "\(seriesTitle) · \(book.displayTitle)")) }
        try? modelContext.save()
        bookmarkFeedbackTrigger &+= 1
    }
}

/// Keep the query scoped to the book. Moving the reading line only changes
/// the in-memory membership check, and synced edits still update the button.
private struct ReaderBookmarkButton: View {
    @Query private var bookmarks: [BookmarkRecord]
    let page: Int
    let size: CGFloat
    let toggle: () -> Void

    init(book: BookKey, page: Int, size: CGFloat, toggle: @escaping () -> Void) {
        let serverID = book.serverID.description
        let bookID = book.remoteID
        _bookmarks = Query(filter: #Predicate<BookmarkRecord> {
            $0.serverID == serverID && $0.bookID == bookID && $0.locator == nil
        })
        self.page = page
        self.size = size
        self.toggle = toggle
    }

    var body: some View {
        let marked = bookmarks.contains { $0.page == page }
        Button(action: toggle) {
            Image(systemName: marked ? "bookmark.fill" : "bookmark")
                .readerTopBarSymbol()
                .frame(width: size, height: size)
                .contentShape(.rect)
        }
        .accessibilityLabel(marked ? "Remove bookmark" : "Add bookmark")
        .accessibilityIdentifier("reader.bookmark")
    }
}

private struct PreparedReaderBook {
    let sourceBookID: String
    let book: Book
    let pages: [BookPage]
}

struct ReaderBookTransitionNotice: Hashable {
    let next: Bool
    let destinationTitle: String
    let progressUnit: TrackerProgressUnit

    init(next: Bool, book: Book) {
        self.next = next
        destinationTitle = book.displayTitle
        progressUnit = book.trackerProgressUnit
    }

    var heading: String {
        let unit = progressUnit.rawValue.capitalized
        return next ? "Continued to Next \(unit)" : "Returned to Previous \(unit)"
    }

    var systemImage: String {
        next ? "arrow.forward.circle.fill" : "arrow.backward.circle.fill"
    }
}

enum ReaderBookTransitionEdge: Equatable {
    case top
    case bottom
    case leading
    case trailing

    var swiftUIEdge: Edge {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

enum ReaderBookTransitionMotion {
    static func insertionEdge(mode: ReaderMode, next: Bool) -> ReaderBookTransitionEdge {
        switch mode {
        case .verticalContinuous:
            next ? .bottom : .top
        case .pagedLeftToRight:
            next ? .trailing : .leading
        case .pagedRightToLeft:
            next ? .leading : .trailing
        }
    }
}

private struct ReaderLiveTextBanner: View {
    var body: some View {
        VStack(spacing: 4) {
            Label("Live Text", systemImage: "text.viewfinder")
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
            Text("Tap or touch and hold highlighted text to copy, look it up, or translate it.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 360)
        .readerChromePanel()
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

private struct ReaderBookTransitionBanner: View {
    let notice: ReaderBookTransitionNotice

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: notice.systemImage)
                    .foregroundStyle(.tint)
                Text(notice.heading)
            }
            .font(.caption.weight(.bold))
            .textCase(.uppercase)
            Text(notice.destinationTitle)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .frame(maxWidth: 340)
        .readerChromePanel()
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(notice.heading): \(notice.destinationTitle)")
    }
}

enum ReaderBookTransitionPolicy {
    static func destinationPage(next: Bool, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return next ? 0 : pageCount - 1
    }

    static func outgoingCheckpoint(book: Book, currentPage: Int, pageCount: Int) -> ReadingCheckpoint {
        ReadingCheckpoint(book: book, zeroBasedPage: currentPage, pageCount: pageCount)
    }
}

enum ReaderBookCallbackGate {
    static func accepts(hostedBookID: String, currentBookID: String) -> Bool {
        hostedBookID == currentBookID
    }
}

/// Hosts the reader chrome. It ignores the top and bottom safe areas itself,
/// outside the chrome's show/hide transition: inside a transition SwiftUI
/// lays the chrome out within the safe area until the animation ends, so the
/// panels would appear displaced and then jump to their places. The chrome
/// positions its panels from the root view's safe-area insets instead.
struct ReaderChromeLayer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: [.top, .bottom])
    }
}

extension View {
    /// The reader's near-black panel. With `followsScreenCorners` (the two
    /// chrome bars), a corner close to one of the screen's rounded corners
    /// follows its curve (`ConcentricRectangle`), so the bottom bar's lower
    /// corners match each device's display. All other corners, and every
    /// corner of the other panels, keep `DesignTokens.readerPanelCornerRadius`.
    func readerChromePanel(followsScreenCorners: Bool = false) -> some View {
        let radius = DesignTokens.readerPanelCornerRadius
        let shape = followsScreenCorners
            ? AnyShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(radius))))
            : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        return background {
            shape
                .fill(.black.opacity(DesignTokens.readerPanelFillOpacity))
                .overlay {
                    shape.stroke(.white.opacity(DesignTokens.readerHairlineOpacity), lineWidth: 1)
                }
                .shadow(
                    color: .black.opacity(DesignTokens.readerShadowOpacity),
                    radius: DesignTokens.floatingShadowRadius,
                    y: DesignTokens.floatingShadowYOffset
                )
                // The reader owns full-screen edge-tap gestures. Make the
                // complete panel interactive so a near-miss around a control
                // cannot fall through and turn a page. The hit shape keeps
                // 18-point corners where the drawn corners are larger.
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .onTapGesture { }
        }
    }

    /// The top bar's close, bookmark and options symbols: 22 points at the
    /// default text size, capped so they stay inside their 44-point buttons.
    func readerTopBarSymbol() -> some View {
        font(.title2).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

enum ReaderChromeMetrics {
    static let bottomPanelSpacing: CGFloat = 6
    static let bottomPanelHorizontalPadding: CGFloat = 12
    static let bottomPanelVerticalPadding: CGFloat = 8
    static let bottomPanelOuterPadding: CGFloat = 6
    /// The bottom panel's distance from the physical bottom edge of the
    /// screen. On an iPhone in portrait (34-point home indicator area) it is
    /// 17 points, 4 points lower than iOS 26's tab bar and 4 above the home
    /// indicator, whose top edge is 13 points up. With the smaller areas of
    /// iPad and landscape (20 to 21 points) it stays 15, level with the tab
    /// bar (15.5 on an iPad mini): the indicator's clearance there has not
    /// been measured, and the line through 17 would reach it. Without a home
    /// indicator the panel keeps the outer padding.
    static func bottomPanelScreenInset(safeAreaBottom: CGFloat) -> CGFloat {
        guard safeAreaBottom > 0 else { return bottomPanelOuterPadding }
        return max(15, ((51 + 2 * safeAreaBottom) / 7).rounded())
    }

    /// The panels' horizontal padding: the bottom inset, so on an iPhone in
    /// portrait the bottom panel's lower corners sit an even 17 points from
    /// the screen's corners and stay concentric with them, but never less
    /// than 16 (iPad and landscape, whose screen corners are too small or
    /// too far away for a concentric corner).
    static func panelSideInset(safeAreaBottom: CGFloat) -> CGFloat {
        max(16, bottomPanelScreenInset(safeAreaBottom: safeAreaBottom))
    }

    /// Whether the device has a Dynamic Island at the top of the screen. Only
    /// iPhones with an island have a portrait top safe area of 59 points or
    /// more; notched iPhones have 44 to 50, so the test is 55. iPad and
    /// landscape iPhones have none with the status bar hidden.
    static func hasDynamicIslandAbove(topSafeArea: CGFloat, isRegularWidth: Bool) -> Bool {
        !isRegularWidth && topSafeArea >= 55
    }

    /// The top panel's distance from the top of the screen. Below a Dynamic
    /// Island it starts 6 points above the bottom of the top safe area, just
    /// under the island: 56 points on an iPhone 17 Pro, whose island spans
    /// 14 to 50.7 points (measured in the simulator), where the panel used
    /// to start at 70. Elsewhere it stays 8 points below the safe area.
    static func topBarScreenTop(topSafeArea: CGFloat, isRegularWidth: Bool) -> CGFloat {
        hasDynamicIslandAbove(topSafeArea: topSafeArea, isRegularWidth: isRegularWidth)
            ? topSafeArea - 6
            : topSafeArea + 8
    }

    static func topControlSize(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 56 : 44
    }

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
    let baseline: ReaderPreferences?
    let seriesTitle: String
    let onSave: (ReaderPreferenceScope) throws -> Void

    private var hasChanges: Bool { baseline.map { $0 != preferences } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                ImageReaderSettingsSections(preferences: $preferences)
            }
            .navigationTitle("Reader Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(hasChanges ? "Discard" : "Close") { dismiss() }
                        .accessibilityIdentifier("reader.preferences.discard")
                }
                ToolbarItem(placement: .confirmationAction) {
                    ReaderSettingsSaveButton(
                        seriesTitle: seriesTitle,
                        defaultsTitle: "Manga & Comics defaults",
                        hasChanges: hasChanges
                    ) { scope in
                        try onSave(scope)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(hasChanges)
        .preferredColorScheme(.dark)
    }
}

/// One Save action for an in-reader settings preview. The scope is chosen
/// only after the reader commits to saving, so nothing sits greyed out while
/// the preview is unchanged.
struct ReaderSettingsSaveButton: View {
    let seriesTitle: String
    let defaultsTitle: String
    let hasChanges: Bool
    let onSave: (ReaderPreferenceScope) throws -> Void
    @State private var isChoosingScope = false
    @State private var showsSaveError = false

    var body: some View {
        Button("Save") { isChoosingScope = true }
            .fontWeight(.semibold)
            .buttonStyle(.glassProminent)
            .disabled(!hasChanges)
            .accessibilityIdentifier("reader.preferences.save")
            .confirmationDialog(
                ReaderSettingsSaveScopePrompt.title,
                isPresented: $isChoosingScope,
                titleVisibility: .visible
            ) {
                Button("This Series") { save(.series) }
                    .accessibilityIdentifier("reader.preferences.saveSeries")
                Button("Globally") { save(.global) }
                    .accessibilityIdentifier("reader.preferences.saveGlobal")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ReaderSettingsSaveScopePrompt.message(seriesTitle: seriesTitle, defaultsTitle: defaultsTitle))
            }
            .alert("Couldn’t Save Reader Settings", isPresented: $showsSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your preview is still open. Try saving again.")
            }
    }

    private func save(_ scope: ReaderPreferenceScope) {
        do { try onSave(scope) }
        catch { showsSaveError = true }
    }
}

enum ReaderSettingsSaveScopePrompt {
    static let title = "Apply these settings to…"

    static func message(seriesTitle: String, defaultsTitle: String) -> String {
        "This Series keeps them for \u{201C}\(seriesTitle)\u{201D}. Globally updates the \(defaultsTitle) for every title that uses them."
    }
}

struct ReaderSettingInfo: View {
    let title: String
    let message: String
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -7)
        .accessibilityLabel("About \(title)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 240, maxWidth: 260)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Keep help independent of the control, including when its mode disables it.
struct ReaderSettingRow<Control: View>: View {
    let title: String
    let message: String
    @ViewBuilder let control: (String) -> Control

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
                .accessibilityHidden(true)
            ReaderSettingInfo(title: title, message: message)
            Spacer(minLength: 4)
            control(title).labelsHidden()
        }
    }
}

struct ImageReaderSettingsSections: View {
    @Binding var preferences: ReaderPreferences

    var body: some View {
        Section {
            Picker("Mode", selection: $preferences.mode) { ForEach(ReaderMode.allCases) { Text($0.title).tag($0) } }
            ReaderSettingRow(
                title: "Pages",
                message: "Automatic shows two pages side by side in landscape and one in portrait. Vertical reading always shows one page at a time."
            ) { title in
                Picker(title, selection: $preferences.spreadMode) {
                    ForEach(SpreadMode.allCases) { Text($0.title).tag($0) }
                }
                .disabled(preferences.mode == .verticalContinuous)
                .accessibilityIdentifier("reader.spreads")
            }
            ReaderSettingRow(
                title: "Wide pages",
                message: "Fit shows a wide image across the whole spread. Split shows each half as a page in reading order. Vertical reading keeps wide images together."
            ) { title in
                Picker(title, selection: $preferences.widePagePolicy) {
                    ForEach(WidePagePolicy.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
            }
            Picker("Border crop", selection: $preferences.cropPolicy) { ForEach(CropPolicy.allCases) { Text($0.rawValue.capitalized).tag($0) } }
            ReaderSettingRow(
                title: "Keep cover single",
                message: "In two-page view, show the cover alone, then pages 2 and 3 together. Turn this off to pair the cover with page 2."
            ) { title in
                Toggle(title, isOn: $preferences.keepsCoverSingle)
                    .disabled(preferences.mode == .verticalContinuous)
            }
        } header: {
            Text("Layout")
        }
        ReaderGestureSettings(
            edgeTapPageTurns: $preferences.edgeTapPageTurns,
            doubleTapToAdvance: $preferences.doubleTapToAdvance,
            vertical: preferences.mode == .verticalContinuous,
            hint: "In Vertical continuous mode, double-tap to advance one page instead of zooming."
        )
        Section("Display") {
            if preferences.mode == .verticalContinuous {
                LabeledContent("Page gap", value: "\(Int(preferences.pageGap)) pt")
                Slider(value: $preferences.pageGap, in: 0...32, step: 1) { Text("Page gap") }
            }
            LabeledContent("Brightness", value: preferences.brightness.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: $preferences.brightness, in: 0.15...1) { Text("Brightness") }
            Toggle("Show status bar", isOn: $preferences.showsStatusBar)
        }
    }
}

struct ReaderGestureSettings: View {
    @Binding var edgeTapPageTurns: Bool
    @Binding var doubleTapToAdvance: Bool
    let vertical: Bool
    let hint: String

    var body: some View {
        Section {
            ReaderSettingRow(
                title: "Tap edges to turn pages",
                message: "In paged mode, tap either edge to turn pages. With this off, tap anywhere to show or hide controls. Swipes still turn pages."
            ) { title in
                Toggle(title, isOn: $edgeTapPageTurns)
                    .disabled(vertical)
                    .accessibilityIdentifier("reader.edgeTapPageTurns")
            }
            ReaderSettingRow(title: "Double-tap to advance", message: hint) { title in
                Toggle(title, isOn: $doubleTapToAdvance)
                    .disabled(!vertical)
                    .accessibilityIdentifier("reader.doubleTapToAdvance")
            }
        }
    }
}
