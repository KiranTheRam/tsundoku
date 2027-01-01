import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private extension EPUBReaderPreferences {
    func hasSameLayoutAndStyle(as other: Self) -> Bool {
        var copy = self
        copy.edgeTapPageTurns = other.edgeTapPageTurns
        copy.doubleTapToAdvance = other.doubleTapToAdvance
        return copy == other
    }
}

enum EPUBPreferenceReloadPolicy {
    static func renderedPage(
        from oldValue: EPUBReaderPreferences,
        to newValue: EPUBReaderPreferences,
        currentRenderedPage: Int
    ) -> Int? {
        guard oldValue.mode == .paged,
              newValue.mode == .paged,
              oldValue.theme != newValue.theme,
              oldValue.twoPageLandscape == newValue.twoPageLandscape,
              oldValue.fontFamily == newValue.fontFamily,
              oldValue.fontSize == newValue.fontSize,
              oldValue.lineHeight == newValue.lineHeight,
              oldValue.horizontalMargin == newValue.horizontalMargin,
              oldValue.textAlignment == newValue.textAlignment,
              oldValue.paragraphStyle == newValue.paragraphStyle,
              oldValue.characterSpacing == newValue.characterSpacing,
              oldValue.wordSpacing == newValue.wordSpacing else {
            return nil
        }
        return max(1, currentRenderedPage)
    }
}

/// A short final section may have no scrollable extent. Only an explicit
/// forward action at its boundary confirms completion in that case; layout,
/// restoration, and Close cannot infer it from the section number alone.
struct EPUBCompletionState {
    private(set) var confirmedBookEnd = false

    mutating func confirmBoundary(next: Bool, spine: Int, spineCount: Int) {
        if next, spineCount > 0, spine == spineCount - 1 { confirmedBookEnd = true }
    }

    mutating func readingPositionChanged() { confirmedBookEnd = false }

    func isComplete(spine: Int, spineCount: Int, percentage: Double) -> Bool {
        spineCount > 0 && spine == spineCount - 1
            && (confirmedBookEnd || percentage >= 0.98)
    }
}

struct EPUBReaderScreen: View {
    private enum PresentedSheet: String, Identifiable {
        case tableOfContents
        var id: String { rawValue }
    }

    private struct SettingsPreview {
        let baseline: EPUBReaderPreferences
        let locator: String?
        let renderedPage: Int
    }

    @Environment(AppState.self) private var appState
    @Environment(ProgressCoordinator.self) private var progress
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    let seriesTitle: String
    let onClose: (() -> Void)?
    @State private var book: Book
    @State private var preferences = EPUBReaderPreferences()
    @State private var settingsPreview: SettingsPreview?
    @State private var tableOfContents: [EPUBTableOfContentsItem] = []
    @State private var spineCount = 0
    @State private var currentSpine = 0
    @State private var currentLocator: String?
    @State private var currentPercentage = 0.0
    @State private var unsettledLocation: (locator: String?, percentage: Double)?
    @State private var completionState = EPUBCompletionState()
    @State private var currentRenderedPage = 1
    @State private var renderedPageCount = 1
    @State private var readerSize = CGSize.zero
    @State private var currentLocationIsBookmarked = false
    @State private var offlineManifest: EPUBPackageManifest?
    @State private var showsChrome = true
    @State private var didCloseReader = false
    @State private var presentedSheet: PresentedSheet?
    @State private var errorMessage: String?
    @State private var didRestorePreferences = false
    @State private var pageNavigationRequest: EPUBPageNavigationRequest?
    @State private var pageNavigationSequence = 0
    @State private var scrubSpine: Double?
    /// The section a released scrub is loading. The slider stays on it until
    /// a section is presented or the load ends without one, instead of
    /// springing back. Cleared where loads end, not by observing
    /// `isLoadingSpine`: a prefetched section can start and finish in one
    /// update, which `onChange` never sees.
    @State private var pendingSectionScrub: Int?
    @State private var isLoadingSpine = false
    @State private var showsSpineLoadingPill = false
    @State private var bookmarkFeedbackTrigger = 0
    @State private var adjacentBookFeedbackTrigger = 0
    /// The last settled position counted in reading statistics.
    @State private var statisticsPosition: EPUBReadingPoint?
    /// Words in each section of the open book, counted as sections are staged.
    @State private var sectionWordCounts: [Int: Int] = [:]
    @State private var sectionWordCountBookID: String?
    @State private var spineLoadSequence = 0
    @State private var preferenceReloadTask: Task<Void, Never>?
    @State private var spinePresentations: [EPUBSpinePresentation] = []
    @State private var activeSpinePresentationID: Int?
    @State private var pendingSpineTransition: EPUBSpineTransition?
    @State private var revealedSpinePresentationID: Int?
    @State private var spineTransitionCleanupTask: Task<Void, Never>?
    @State private var prefetchedSpines: [Int: EPUBPrefetchedSpine] = [:]
    @State private var spinePrefetchTasks: [Int: Task<Void, Never>] = [:]
    @State private var resourceCache = EPUBResourceCache()
    @State private var spinePrefetchTokens: [Int: UUID] = [:]
    @State private var prefetchedSpinePresentationIDs: [Int: Int] = [:]
    @State private var prefetchedSpineLocations: [Int: EPUBPrefetchedSpineLocation] = [:]
    @State private var readySpinePresentationIDs: Set<Int> = []
    @State private var spinePrefetchPresentationSequence = 0
    @State private var boundaryPull = ReaderBoundaryPullModel()

    init(
        book: Book,
        seriesTitle: String,
        onClose: (() -> Void)? = nil
    ) {
        _book = State(initialValue: book)
        self.seriesTitle = seriesTitle
        self.onClose = onClose
    }

    var body: some View {
        readerWithFeedback
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .tableOfContents:
                    EPUBTableOfContentsSheet(
                        items: sectionItems,
                        selectedSectionID: EPUBSectionSelection.selectedID(
                            in: sectionItems,
                            currentSpine: currentSpine,
                            currentLocator: currentLocator
                        )
                    ) { item in
                        tableOfContentsItemSelected(item)
                    }
                }
            }
            .alert("EPUB reader error", isPresented: isShowingError) {
                if activeSpinePresentationID != nil {
                    Button("Keep reading", role: .cancel) { errorMessage = nil }
                }
                Button("Close") { closeReader() }
            } message: {
                Text(errorMessage ?? "Unknown error")
            }
    }

    private var readerWithTasks: some View {
        displayedReader
            .task(id: matchingClient?.profile.id) {
                await prepareReader()
            }
            .task(id: spineLoadSequence) {
                await updateSpineLoadingPill()
            }
    }

    private var readerWithLifecycle: some View {
        readerWithTasks
            .onChange(of: preferences) { old, value in
                guard !old.hasSameLayoutAndStyle(as: value) else { return }
                reloadSettingsPreview(for: value)
            }
            .onChange(of: book) { _, _ in
                scrubSpine = nil
                pendingSectionScrub = nil
            }
            .onChange(of: canScrubSections) { _, canScrub in
                if !canScrub { scrubSpine = nil }
            }
            .onChange(of: showsSettings) { _, shows in
                // Time in settings is not reading; the next report after
                // they close starts a new session.
                if shows { appState.endReadingSession() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { appState.endReadingSession() }
                guard phase != .active, !didCloseReader, let unsettledLocation else { return }
                saveReadingPosition(locator: unsettledLocation.locator, percentage: unsettledLocation.percentage)
            }
            .onDisappear(perform: readerDidDisappear)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                cancelSpinePrefetches()
                Task { await resourceCache.removeAll() }
            }
    }

    private var readerWithFeedback: some View {
        readerWithLifecycle
            .sensoryFeedback(.selection, trigger: scrubSectionIndex) { _, new in new != nil }
            .sensoryFeedback(.impact(weight: .light), trigger: bookmarkFeedbackTrigger) { old, new in new > old }
            .sensoryFeedback(.impact(weight: .medium), trigger: adjacentBookFeedbackTrigger) { old, new in new > old }
            .readerRemoteControls(isActive: acceptsRemoteControls, perform: performRemoteAction)
    }

    /// Bound keyboard, controller and Apple Pencil presses reach the reader
    /// only while a section is on screen and nothing covers it.
    private var acceptsRemoteControls: Bool {
        !didCloseReader && !showsSettings && presentedSheet == nil && errorMessage == nil
            && activeSpinePresentationID != nil
    }

    private func performRemoteAction(_ action: ReaderRemoteAction) {
        switch action {
        case .nextPage: requestPageTurn(next: true)
        case .previousPage: requestPageTurn(next: false)
        case .toggleControls: withAnimation(.snappy) { showsChrome.toggle() }
        }
    }

    private var displayedReader: some View {
        GeometryReader { geometry in
            ZStack {
                GeometryReader { fullScreenGeometry in
                    readerSurface(size: fullScreenGeometry.size, safeArea: geometry.safeAreaInsets)
                        .onAppear { readerSize = fullScreenGeometry.size }
                        .onChange(of: fullScreenGeometry.size) { _, size in readerSize = size }
                }
                .ignoresSafeArea()

                ReaderChromeLayer {
                    if showsChrome && !showsSettings {
                        readerChrome(safeArea: geometry.safeAreaInsets)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
                .zIndex(10)
            }
            .overlay(alignment: .bottom) {
                if let settingsPreview {
                    EPUBSettingsPanel(
                        preferences: $preferences,
                        hasChanges: preferences != settingsPreview.baseline,
                        seriesTitle: appState.readerSettingsSeriesTitle(for: book, presentedTitle: seriesTitle),
                        onSave: saveSettings,
                        onDiscard: discardSettingsChanges
                    )
                    .frame(height: min(geometry.size.height, max(300, geometry.size.height * 0.55)))
                    .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))
                    .background(alignment: .bottom) {
                        Color.black
                            .frame(height: geometry.safeAreaInsets.bottom)
                            .offset(y: geometry.safeAreaInsets.bottom)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 12, y: -4)
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(showsChrome ? .automatic : .hidden)
    }

    private var showsSettings: Bool { settingsPreview != nil }

    /// The rubber-band gap shows the page colour, so the arrow uses its ink.
    private var boundaryPullInk: Color {
        switch preferences.theme {
        case .light: Color(red: 0.09, green: 0.09, blue: 0.09)
        case .sepia: Color(red: 0.24, green: 0.2, blue: 0.15)
        case .dark, .black: .white
        }
    }

    @ViewBuilder
    private func readerSurface(size: CGSize, safeArea: EdgeInsets) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ForEach(spinePresentations) { presentation in
                spinePresentationView(presentation, size: size, safeArea: safeArea)
            }
            .clipped()

            if activeSpinePresentationID == nil {
                ProgressView("Preparing book…").tint(.white).foregroundStyle(.white)
            }

            if preferences.mode == .scrolling {
                ReaderBoundaryPullIndicator(model: boundaryPull, ink: boundaryPullInk, topInset: safeArea.top)
                    .zIndex(4)
            }

            if showsSpineLoadingPill {
                spineLoadingPill.zIndex(5)
            }

        }
    }

    private func spinePresentationView(
        _ presentation: EPUBSpinePresentation,
        size: CGSize,
        safeArea: EdgeInsets
    ) -> some View {
        EPUBWebView(
            edgeTapPageTurns: preferences.edgeTapPageTurns,
            advancesOnDoubleTap: preferences.advancesOnDoubleTap,
            html: presentation.html,
            resourceMap: presentation.resourceMap,
            resourceCache: resourceCache,
            book: book,
            client: matchingClient,
            offlineManifest: offlineManifest,
            mode: presentation.mode,
            documentID: presentation.id,
            initialLocator: presentation.initialLocator,
            initialAtEnd: presentation.initialAtEnd,
            initialRenderedPage: presentation.initialRenderedPage,
            contentInsets: EPUBContentInsets(top: safeArea.top, bottom: safeArea.bottom),
            navigationRequest: activeSpinePresentationID == presentation.id
                ? pageNavigationRequest
                : nil,
            onReady: { spinePresentationReady(presentation.id) },
            onLocationChanged: { locator, percentage, page, pageCount, userInitiated in
                locationChanged(
                    presentationID: presentation.id,
                    locator: locator,
                    percentage: percentage,
                    page: page,
                    pageCount: pageCount,
                    userInitiated: userInitiated
                )
            },
            onLocationSettled: { locator, percentage in
                locationSettled(
                    presentationID: presentation.id,
                    locator: locator,
                    percentage: percentage
                )
            },
            onPageBoundary: { next in
                guard activeSpinePresentationID == presentation.id else { return }
                pageBoundaryReached(next: next)
            },
            onToggleChrome: {
                guard activeSpinePresentationID == presentation.id else { return }
                withAnimation(.snappy) { showsChrome.toggle() }
            },
            onLinkActivated: { destination in
                guard activeSpinePresentationID == presentation.id else { return }
                linkActivated(destination)
            },
            onBoundaryPull: { pull in
                let isActive = activeSpinePresentationID == presentation.id
                    && !isLoadingSpine && pendingSpineTransition == nil && !showsSettings
                boundaryPull.update(isActive ? pull : nil)
            }
        )
        .id("\(book.id):\(presentation.id)")
        .frame(width: size.width, height: size.height)
        .offset(spinePresentationOffset(presentation, in: size))
        .opacity(spinePresentationOpacity(presentation))
        .zIndex(pendingSpineTransition?.presentationID == presentation.id ? 1 : 0)
        .allowsHitTesting(activeSpinePresentationID == presentation.id && !showsSettings)
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func tableOfContentsItemSelected(_ item: EPUBTableOfContentsItem) {
        navigateWithinBook(spine: item.page, part: item.part)
    }

    private func linkActivated(_ destination: EPUBLinkDestination) {
        switch destination {
        case .section(let spine, let part):
            navigateWithinBook(spine: spine, part: part)
        case .anchor(let part):
            navigateWithinBook(spine: currentSpine, part: part)
        case .tableOfContents:
            // The book's own contents page is outside its reading order, so
            // Tsundoku's Sections list is the closest destination.
            presentedSheet = .tableOfContents
        }
    }

    private func navigateWithinBook(spine: Int, part: String?) {
        guard !showsSettings, spineCount > 0 else { return }
        let target = min(max(0, spine), max(0, spineCount - 1))
        let locator = part?.nilIfEmpty
        guard target != currentSpine || locator != currentLocator else { return }
        Task {
            await loadSpine(
                spine: target,
                locator: locator,
                next: target == currentSpine ? nil : target > currentSpine,
                resetsStatisticsBaseline: true
            )
        }
    }

    private func readerDidDisappear() {
        preferenceReloadTask?.cancel()
        spineTransitionCleanupTask?.cancel()
        cancelSpinePrefetches()
        spineLoadSequence &+= 1
        appState.refreshReaderSettings()
        // Presentation lifecycle changes during resizing are not reader exits.
    }

    private func prepareReader() async {
        restorePreferences()
        let client = matchingClient
        let local = EPUBOfflinePackage.loadManifest(for: book.key)
        guard client != nil || local?.isComplete == true else { return }
        await loadBook(using: client)
    }

    private func updateSpineLoadingPill() async {
        guard isLoadingSpine, activeSpinePresentationID != nil else {
            showsSpineLoadingPill = false
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, isLoadingSpine else { return }
        withAnimation(.snappy) { showsSpineLoadingPill = true }
        let requestID = spineLoadSequence
        try? await Task.sleep(for: .seconds(20))
        guard !Task.isCancelled, isLoadingSpine, spineLoadSequence == requestID else { return }
        // A stalled fetch or WebKit readiness callback must never strand the reader.
        spineLoadSequence &+= 1
        pendingSpineTransition = nil
        revealedSpinePresentationID = nil
        cancelSpinePrefetches()
        spinePresentations.removeAll { $0.id != activeSpinePresentationID }
        isLoadingSpine = false
        pendingSectionScrub = nil
        showsSpineLoadingPill = false
        errorMessage = "This section could not finish loading. You can keep reading and try the transition again."
    }

    /// Laid out in a container that ignores the top and bottom safe areas
    /// (see `ReaderChromeLayer`), so the top panel can sit just under the
    /// Dynamic Island and the bottom panel can drop into the home
    /// indicator's area.
    private func readerChrome(safeArea: EdgeInsets) -> some View {
        let isRegularWidth = horizontalSizeClass == .regular
        let topControlSize = ReaderChromeMetrics.topControlSize(isRegularWidth: isRegularWidth)
        let sideInset = ReaderChromeMetrics.panelSideInset(safeAreaBottom: safeArea.bottom)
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
                .accessibilityIdentifier("epub.close")

                Button { presentedSheet = .tableOfContents } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleLines.primary).font(.headline).lineLimit(1)
                        if let secondary = titleLines.secondary {
                            Text(secondary).font(.caption).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .disabled(activeSpinePresentationID == nil)
                .accessibilityHint("Shows the book's sections")
                .accessibilityIdentifier("epub.titleSections")
                Button { toggleBookmark() } label: {
                    Image(systemName: currentLocationIsBookmarked ? "bookmark.fill" : "bookmark")
                        .readerTopBarSymbol()
                        .frame(width: topControlSize, height: topControlSize)
                        .contentShape(.rect)
                }
                .accessibilityLabel(currentLocationIsBookmarked ? "Remove bookmark" : "Add bookmark")
                .accessibilityIdentifier("epub.bookmark")
                Menu {
                    Button("Sections", systemImage: "list.bullet.indent") {
                        presentedSheet = .tableOfContents
                    }
                    Button("Reader settings", systemImage: "textformat.size") {
                        settingsPreview = SettingsPreview(
                            baseline: preferences, locator: currentLocator, renderedPage: currentRenderedPage
                        )
                    }
                    .disabled(activeSpinePresentationID == nil || isLoadingSpine)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .readerTopBarSymbol()
                        .frame(width: topControlSize, height: topControlSize)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Reader options")
                .accessibilityIdentifier("epub.readerOptions")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .readerChromePanel(followsScreenCorners: true)
            .padding(.horizontal, sideInset)
            .padding(.top, topBarScreenTop)

            Spacer()

            VStack(spacing: ReaderChromeMetrics.bottomPanelSpacing) {
                if let sliderRange = ReaderChromeMetrics.pageSliderRange(pageCount: spineCount) {
                    ReaderPageSlider(
                        value: EPUBSectionScrub.sliderValue(
                            preview: scrubSpine, pending: pendingSectionScrub, current: currentSpine
                        ),
                        range: sliderRange,
                        label: "Section",
                        onPreview: { scrubSpine = canScrubSections ? $0 : nil },
                        onCommit: commitSectionScrub
                    )
                    .disabled(!canScrubSections)
                    .accessibilityIdentifier("epub.sectionSlider")
                }
                HStack {
                    Button { requestPageTurn(next: false) } label: {
                        Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Previous page")
                    .accessibilityIdentifier("epub.previousPage")
                    Spacer()
                    VStack(spacing: 2) {
                        Text(pageAndSectionLabel)
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Menu {
                            Picker("Reader layout", selection: $preferences.mode) {
                                ForEach(EPUBReaderMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            if UIDevice.current.userInterfaceIdiom == .pad {
                                Toggle("Two pages in landscape", isOn: $preferences.twoPageLandscape)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(Int((overallPercentage * 100).rounded()))% · \(preferences.mode.title)")
                                    .font(.footnote)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("Reader layout, \(preferences.mode.title)")
                    }
                    Spacer()
                    Button { requestPageTurn(next: true) } label: {
                        Image(systemName: "chevron.forward").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Next page")
                    .accessibilityIdentifier("epub.nextPage")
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

    private var overallPercentage: Double {
        guard spineCount > 0 else { return 0 }
        return min(1, max(0, (Double(currentSpine) + currentPercentage) / Double(spineCount)))
    }

    private var scrubSectionIndex: Int? {
        scrubSpine.map { EPUBSectionScrub.commitTarget(value: $0, spineCount: spineCount) }
    }

    private var titleLines: ReaderTitleLines {
        ReaderTitleLines.epub(
            sectionTitle: EPUBSectionSelection.currentTitle(
                in: tableOfContents,
                currentSpine: currentSpine,
                currentLocator: currentLocator
            ),
            bookTitle: book.displayTitle,
            seriesTitle: seriesTitle
        )
    }

    private var pageAndSectionLabel: String {
        let displaySpine = scrubSectionIndex ?? pendingSectionScrub ?? currentSpine
        let showsSpread = preferences.mode == .paged && preferences.twoPageLandscape
            && UIDevice.current.userInterfaceIdiom == .pad
            && readerSize.width >= 700 && readerSize.width > readerSize.height
        var label = "\(showsSpread ? "Spread" : "Page") \(currentRenderedPage) of \(renderedPageCount)"
        if spineCount > 1 { label += " · Section \(displaySpine + 1) of \(spineCount)" }
        return label
    }

    private var spineLoadingPill: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.white)
            Text("Loading section…").font(.caption)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(DesignTokens.readerPanelFillOpacity), in: Capsule())
        .overlay { Capsule().stroke(.white.opacity(DesignTokens.readerHairlineOpacity), lineWidth: 1) }
        .allowsHitTesting(false)
        .transition(.opacity)
        .accessibilityIdentifier("epub.sectionLoading")
    }

    private var canScrubSections: Bool {
        showsChrome && !showsSettings && presentedSheet == nil && !didCloseReader
    }

    private func commitSectionScrub(_ value: Double) {
        guard canScrubSections else { return }
        let target = EPUBSectionScrub.commitTarget(value: value, spineCount: spineCount)
        guard target != currentSpine else { return }
        pendingSectionScrub = target
        Task {
            await loadSpine(
                spine: target,
                locator: nil,
                next: target > currentSpine,
                resetsStatisticsBaseline: true
            )
        }
    }

    private func closeReader() {
        guard !didCloseReader else { return }
        didCloseReader = true
        finishCheckpoint(event: .readerExit)
        appState.endReadingSession()
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func restorePreferences() {
        guard !didRestorePreferences else { return }
        appState.refreshReaderSettings()
        preferences = appState.epubReaderPreferences(for: book.seriesKey)
        didRestorePreferences = true
    }

    private func saveSettings(_ scope: ReaderPreferenceScope) throws {
        guard let settingsPreview else { return }
        let saved = try appState.saveEPUBReaderPreferences(
            preferences, comparedTo: settingsPreview.baseline, for: book.seriesKey, scope: scope
        )
        finishSettings(with: saved)
    }

    private func discardSettingsChanges() {
        guard let settingsPreview else { return }
        finishSettings(with: settingsPreview.baseline)
    }

    private func finishSettings(with saved: EPUBReaderPreferences) {
        let needsReload = !preferences.hasSameLayoutAndStyle(as: saved)
        preferences = saved
        if needsReload { reloadSettingsPreview(for: saved) }
        settingsPreview = nil
    }

    private func reloadSettingsPreview(for value: EPUBReaderPreferences) {
        guard let settingsPreview, activeSpinePresentationID != nil else { return }
        cancelSpinePrefetches()
        preferenceReloadTask?.cancel()
        let renderedPage = value == settingsPreview.baseline && value.mode == .paged
            ? settingsPreview.renderedPage
            : EPUBPreferenceReloadPolicy.renderedPage(
                from: settingsPreview.baseline,
                to: value,
                currentRenderedPage: settingsPreview.renderedPage
            )
        preferenceReloadTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await loadSpine(locator: settingsPreview.locator, renderedPage: renderedPage)
        }
    }

    private func loadBook(using client: ServerClient?) async {
        let local = EPUBOfflinePackage.loadManifest(for: book.key)
        offlineManifest = local?.isComplete == true && local?.contentRevision == book.contentRevision ? local : nil
        do {
            // A completed local package must remain readable during a server
            // outage. Live progress improves resume selection when available,
            // but is not a prerequisite for opening downloaded content.
            let remote: RemoteProgress?
            if offlineManifest != nil {
                remote = await client?.downloadedBookProgress(for: book)
            } else {
                remote = try? await client?.remoteProgress(for: book)
            }
            try Task.checkCancellation()
            if let offlineManifest {
                spineCount = offlineManifest.spineCount
                tableOfContents = offlineManifest.tableOfContents
            } else if let client {
                async let infoTask = client.epubInfo(book: book)
                async let tocTask = client.epubTableOfContents(book: book)
                let (info, toc) = try await (infoTask, tocTask)
                try Task.checkCancellation()
                spineCount = max(1, info.pages)
                tableOfContents = toc
            } else {
                throw ServerClientError.unsupported("This EPUB is not fully downloaded and the server is offline.")
            }
            let location = progress.resumeLocation(
                book: book, remote: remote, history: localHistory,
                offlineFallbackPage: book.completed ? spineCount : book.readPage
            )
            currentSpine = location.zeroBasedPage(pageCount: spineCount)
            statisticsPosition = EPUBReadingPoint(spine: currentSpine, percentage: nil)
            currentLocator = location.locator
            await loadSpine(locator: currentLocator, using: client)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadSpine(
        spine requestedSpine: Int? = nil,
        locator: String?,
        atEnd: Bool = false,
        renderedPage: Int? = nil,
        next: Bool? = nil,
        resetsStatisticsBaseline: Bool = false,
        using client: ServerClient? = nil
    ) async {
        // The outgoing section remains interactive while the incoming WebView
        // fetches, lays out, and restores its position offscreen. The visual
        // handoff does not begin until that new presentation reports ready.
        spineLoadSequence &+= 1
        let requestID = spineLoadSequence
        let targetBook = book
        let sourceSpine = currentSpine
        let targetSpine = min(max(0, requestedSpine ?? sourceSpine), max(0, spineCount - 1))
        let targetPreferences = preferences
        let targetOfflineManifest = offlineManifest
        let targetClient = client ?? matchingClient
        isLoadingSpine = true
        do {
            if let prefetchTask = spinePrefetchTasks[targetSpine] {
                await prefetchTask.value
            }
            try Task.checkCancellation()
            guard spineLoadSequence == requestID,
                  book.id == targetBook.id,
                  currentSpine == sourceSpine else { return }
            if locator == nil,
               renderedPage == nil,
               next != nil,
               let prefetchedPresentationID = prefetchedSpinePresentationIDs[targetSpine],
               spinePresentations.contains(where: { $0.id == prefetchedPresentationID }) {
                let prefetchedLocation = prefetchedSpineLocations[targetSpine]
                let isReady = readySpinePresentationIDs.remove(prefetchedPresentationID) != nil
                prefetchedSpinePresentationIDs[targetSpine] = nil
                prefetchedSpineLocations[targetSpine] = nil
                configurePendingSpineTransition(
                    presentationID: prefetchedPresentationID,
                    sourceSpine: sourceSpine,
                    targetSpine: targetSpine,
                    locator: prefetchedLocation?.locator,
                    atEnd: atEnd,
                    percentage: prefetchedLocation?.percentage,
                    renderedPage: prefetchedLocation?.renderedPage,
                    renderedPageCount: prefetchedLocation?.renderedPageCount,
                    next: next,
                    resetsStatisticsBaseline: resetsStatisticsBaseline,
                    savesProgress: requestedSpine != nil
                )
                if isReady {
                    spinePresentationReady(prefetchedPresentationID)
                }
                return
            }
            let prepared: EPUBPreparedDocument
            if let prefetched = prefetchedSpines[targetSpine],
               prefetched.bookID == targetBook.id,
               prefetched.preferences == targetPreferences {
                prepared = prefetched.document
            } else {
                prepared = try await prepareSpineDocument(
                    book: targetBook,
                    spine: targetSpine,
                    preferences: targetPreferences,
                    offlineManifest: targetOfflineManifest,
                    client: targetClient
                )
            }
            try Task.checkCancellation()
            guard spineLoadSequence == requestID,
                  book.id == targetBook.id,
                  currentSpine == sourceSpine else { return }
            if next == nil { removePrefetchedSpinePresentations(except: []) }
            spineTransitionCleanupTask?.cancel()
            spinePresentations.removeAll {
                $0.id != activeSpinePresentationID
                    && !prefetchedSpinePresentationIDs.values.contains($0.id)
            }
            countSectionWords(prepared.html, spine: targetSpine, bookID: targetBook.id)
            let presentation = EPUBSpinePresentation(
                id: requestID,
                mode: targetPreferences.mode,
                html: prepared.html,
                resourceMap: prepared.resources,
                initialLocator: locator,
                initialAtEnd: atEnd,
                initialRenderedPage: renderedPage
            )
            spinePresentations.append(presentation)
            configurePendingSpineTransition(
                presentationID: presentation.id,
                sourceSpine: sourceSpine,
                targetSpine: targetSpine,
                locator: locator,
                atEnd: atEnd,
                percentage: nil,
                renderedPage: renderedPage,
                renderedPageCount: nil,
                next: next,
                resetsStatisticsBaseline: resetsStatisticsBaseline,
                savesProgress: requestedSpine != nil
            )
        } catch is CancellationError {
            guard spineLoadSequence == requestID else { return }
            isLoadingSpine = false
            pendingSectionScrub = nil
            withAnimation(.snappy) { showsSpineLoadingPill = false }
        } catch {
            guard spineLoadSequence == requestID else { return }
            isLoadingSpine = false
            pendingSectionScrub = nil
            withAnimation(.snappy) { showsSpineLoadingPill = false }
            errorMessage = error.localizedDescription
        }
    }

    private func prepareSpineDocument(
        book: Book,
        spine: Int,
        preferences: EPUBReaderPreferences,
        offlineManifest: EPUBPackageManifest?,
        client: ServerClient?
    ) async throws -> EPUBPreparedDocument {
        let fragment: String
        if let offlineManifest, offlineManifest.isComplete {
            let url = EPUBOfflinePackage.spineURL(for: book.key, index: spine)
            fragment = try await Task.detached(priority: .userInitiated) {
                try String(contentsOf: url, encoding: .utf8)
            }.value
        } else if let client {
            fragment = try await client.epubPage(book: book, index: spine)
        } else {
            throw ServerClientError.unsupported("This EPUB package is incomplete and the server is unavailable.")
        }
        try Task.checkCancellation()
        let baseURL = client?.profile.baseURL ?? URL(string: "https://offline.invalid")!
        let isTablet = UIDevice.current.userInterfaceIdiom == .pad
        return await Task.detached(priority: .userInitiated) {
            EPUBDocumentBuilder.prepare(
                fragment: fragment,
                preferences: preferences,
                baseURL: baseURL,
                isTablet: isTablet
            )
        }.value
    }

    private func scheduleSpinePrefetches() {
        for target in EPUBSpinePrefetchPolicy.targets(currentSpine: currentSpine, spineCount: spineCount) {
            if let cached = prefetchedSpines[target] {
                stagePrefetchedSpinePresentation(cached.document, spine: target, preferences: cached.preferences)
            } else {
                prefetchSpineIfNeeded(target)
            }
        }
    }

    private func prefetchSpineIfNeeded(_ targetSpine: Int) {
        guard targetSpine >= 0,
              targetSpine < spineCount,
              targetSpine != currentSpine,
              prefetchedSpines[targetSpine] == nil,
              spinePrefetchTasks[targetSpine] == nil,
              prefetchedSpinePresentationIDs[targetSpine] == nil,
              pendingSpineTransition?.sourceSpine != targetSpine else { return }
        let targetBook = book
        let targetPreferences = preferences
        let targetOfflineManifest = offlineManifest
        let targetClient = matchingClient
        let token = UUID()
        spinePrefetchTokens[targetSpine] = token
        spinePrefetchTasks[targetSpine] = Task {
            defer {
                // A cancelled older task must not erase a newer retry's handle.
                if spinePrefetchTokens[targetSpine] == token {
                    spinePrefetchTasks[targetSpine] = nil
                    spinePrefetchTokens[targetSpine] = nil
                }
            }
            do {
                let document = try await prepareSpineDocument(
                    book: targetBook,
                    spine: targetSpine,
                    preferences: targetPreferences,
                    offlineManifest: targetOfflineManifest,
                    client: targetClient
                )
                guard !Task.isCancelled,
                      book.id == targetBook.id,
                      preferences == targetPreferences,
                      abs(currentSpine - targetSpine) <= EPUBSpinePrefetchPolicy.documentRadius else { return }
                prefetchedSpines[targetSpine] = EPUBPrefetchedSpine(
                    bookID: targetBook.id,
                    preferences: targetPreferences,
                    document: document
                )
                stagePrefetchedSpinePresentation(
                    document,
                    spine: targetSpine,
                    preferences: targetPreferences
                )
            } catch {
                // Prefetch is speculative. Boundary navigation performs the
                // visible retry and reports a real failure if one occurs.
            }
        }
    }

    /// Counts a section's words once per book for reading statistics.
    private func countSectionWords(_ html: String, spine: Int, bookID: String) {
        if sectionWordCountBookID != bookID {
            sectionWordCounts = [:]
            sectionWordCountBookID = bookID
        }
        guard sectionWordCounts[spine] == nil else { return }
        sectionWordCounts[spine] = EPUBWordCount.count(html: html)
    }

    private func stagePrefetchedSpinePresentation(
        _ document: EPUBPreparedDocument,
        spine: Int,
        preferences: EPUBReaderPreferences
    ) {
        guard prefetchedSpinePresentationIDs[spine] == nil,
              pendingSpineTransition?.sourceSpine != spine,
              abs(currentSpine - spine) <= EPUBSpinePrefetchPolicy.renderRadius else { return }
        spinePrefetchPresentationSequence &-= 1
        countSectionWords(document.html, spine: spine, bookID: book.id)
        let presentation = EPUBSpinePresentation(
            id: spinePrefetchPresentationSequence,
            mode: preferences.mode,
            html: document.html,
            resourceMap: document.resources,
            initialLocator: nil,
            initialAtEnd: spine < currentSpine,
            initialRenderedPage: nil
        )
        prefetchedSpinePresentationIDs[spine] = presentation.id
        spinePresentations.append(presentation)
    }

    private func removePrefetchedSpinePresentations(except retainedSpines: Set<Int>) {
        let removedEntries = prefetchedSpinePresentationIDs.filter {
            !retainedSpines.contains($0.key)
        }
        guard !removedEntries.isEmpty else { return }
        let removedIDs = Set(removedEntries.values)
        spinePresentations.removeAll { removedIDs.contains($0.id) }
        readySpinePresentationIDs.subtract(removedIDs)
        for spine in removedEntries.keys {
            prefetchedSpinePresentationIDs[spine] = nil
            prefetchedSpineLocations[spine] = nil
        }
    }

    private func configurePendingSpineTransition(
        presentationID: Int,
        sourceSpine: Int,
        targetSpine: Int,
        locator: String?,
        atEnd: Bool,
        percentage: Double?,
        renderedPage: Int?,
        renderedPageCount: Int?,
        next: Bool?,
        resetsStatisticsBaseline: Bool,
        savesProgress: Bool
    ) {
        spineTransitionCleanupTask?.cancel()
        spinePresentations.removeAll {
            $0.id != activeSpinePresentationID && $0.id != presentationID
                && !prefetchedSpinePresentationIDs.values.contains($0.id)
        }
        pendingSpineTransition = EPUBSpineTransition(
            presentationID: presentationID,
            sourceSpine: sourceSpine,
            targetSpine: targetSpine,
            locator: locator,
            atEnd: atEnd,
            percentage: percentage,
            renderedPage: renderedPage,
            renderedPageCount: renderedPageCount,
            next: next,
            resetsStatisticsBaseline: resetsStatisticsBaseline,
            savesProgress: savesProgress
        )
        revealedSpinePresentationID = nil
    }

    private func pruneSpinePrefetches(around activeSpine: Int) {
        let retained = Set(EPUBSpinePrefetchPolicy.targets(currentSpine: activeSpine, spineCount: spineCount))
        prefetchedSpines = prefetchedSpines.filter { retained.contains($0.key) }
        let obsoleteTargets = spinePrefetchTasks.keys.filter { !retained.contains($0) }
        for target in obsoleteTargets {
            spinePrefetchTasks[target]?.cancel()
            spinePrefetchTasks[target] = nil
            spinePrefetchTokens[target] = nil
        }
        removePrefetchedSpinePresentations(except: Set(retained.filter {
            abs($0 - activeSpine) <= EPUBSpinePrefetchPolicy.renderRadius
        }))
    }

    private func cancelSpinePrefetches() {
        for task in spinePrefetchTasks.values { task.cancel() }
        spinePrefetchTasks = [:]
        spinePrefetchTokens = [:]
        prefetchedSpines = [:]
        removePrefetchedSpinePresentations(except: [])
    }

    private func spinePresentationReady(_ presentationID: Int) {
        if prefetchedSpinePresentationIDs.values.contains(presentationID) {
            readySpinePresentationIDs.insert(presentationID)
            return
        }
        guard pendingSpineTransition?.presentationID == presentationID else { return }
        // Commit the offscreen starting position before animating a cached view.
        DispatchQueue.main.async {
            activateSpinePresentation(presentationID)
        }
    }

    private func activateSpinePresentation(_ presentationID: Int) {
        guard !didCloseReader, let transition = pendingSpineTransition,
              transition.presentationID == presentationID,
              spinePresentations.contains(where: { $0.id == presentationID }) else { return }
        let outgoingPresentationID = activeSpinePresentationID
        let outgoingLocation = EPUBPrefetchedSpineLocation(
            locator: currentLocator,
            percentage: currentPercentage,
            renderedPage: currentRenderedPage,
            renderedPageCount: renderedPageCount
        )
        if currentSpine != transition.targetSpine { completionState.readingPositionChanged() }
        currentSpine = transition.targetSpine
        currentLocator = transition.locator
        currentPercentage = transition.percentage ?? (transition.atEnd ? 1 : 0)
        currentRenderedPage = transition.renderedPage ?? 1
        renderedPageCount = max(
            currentRenderedPage,
            transition.renderedPageCount ?? transition.renderedPage ?? 1
        )
        if transition.resetsStatisticsBaseline {
            statisticsPosition = EPUBReadingPoint(spine: transition.targetSpine, percentage: nil)
        }
        refreshBookmarkState(locator: transition.locator)
        activeSpinePresentationID = presentationID
        isLoadingSpine = false
        pendingSectionScrub = nil
        unsettledLocation = nil
        if transition.savesProgress {
            saveReadingPosition(locator: currentLocator, percentage: currentPercentage)
        }
        withAnimation(.snappy) { showsSpineLoadingPill = false }
        withAnimation(spineTransitionAnimation) {
            revealedSpinePresentationID = presentationID
        }
        if transition.next != nil, outgoingPresentationID != nil {
            bookmarkFeedbackTrigger &+= 1
        }
        prefetchedSpines[transition.targetSpine] = nil
        pruneSpinePrefetches(around: transition.targetSpine)
        scheduleSpinePrefetches()

        spineTransitionCleanupTask?.cancel()
        spineTransitionCleanupTask = Task {
            try? await Task.sleep(for: .milliseconds(accessibilityReduceMotion ? 150 : 380))
            guard !Task.isCancelled,
                  activeSpinePresentationID == presentationID,
                  pendingSpineTransition?.presentationID == presentationID else { return }
            if let outgoingPresentationID {
                if transition.next != nil,
                   abs(transition.sourceSpine - transition.targetSpine) == 1 {
                    prefetchedSpinePresentationIDs[transition.sourceSpine] = outgoingPresentationID
                    prefetchedSpineLocations[transition.sourceSpine] = outgoingLocation
                    readySpinePresentationIDs.insert(outgoingPresentationID)
                } else {
                    spinePresentations.removeAll { $0.id == outgoingPresentationID }
                }
            }
            pendingSpineTransition = nil
            revealedSpinePresentationID = nil
            // Warm the next window as soon as the animation frees the outgoing view.
            scheduleSpinePrefetches()
        }
    }

    private func locationChanged(
        presentationID: Int,
        locator: String?,
        percentage: Double,
        page: Int,
        pageCount: Int,
        userInitiated: Bool
    ) {
        // Late callbacks from the outgoing WebView cannot overwrite the newly
        // activated section's restored position.
        if let prefetchedSpine = prefetchedSpinePresentationIDs.first(where: {
            $0.value == presentationID
        })?.key {
            prefetchedSpineLocations[prefetchedSpine] = EPUBPrefetchedSpineLocation(
                locator: locator,
                percentage: percentage,
                renderedPage: max(1, min(page, pageCount)),
                renderedPageCount: max(1, pageCount)
            )
            return
        }
        guard !didCloseReader, !isLoadingSpine, activeSpinePresentationID == presentationID else { return }
        let bookmarkLocationChanged = currentLocator != locator
        let moved = bookmarkLocationChanged || currentPercentage != percentage || currentRenderedPage != page
        currentLocator = locator
        currentPercentage = percentage
        // The restored position (not a reading move) is the statistics baseline.
        if !userInitiated, statisticsPosition?.spine == currentSpine, statisticsPosition?.percentage == nil {
            statisticsPosition?.percentage = percentage
        }
        currentRenderedPage = max(1, min(page, pageCount))
        renderedPageCount = max(1, pageCount)
        if userInitiated, moved, !showsSettings {
            unsettledLocation = (locator, percentage)
            if scenePhase == .active {
                appState.noteReadingActivity(book: book, seriesTitle: seriesTitle, isText: true)
            }
        }
        if bookmarkLocationChanged {
            refreshBookmarkState(locator: locator)
        }
        // The window is started on activation, not on every scroll callback.
    }

    private func locationSettled(
        presentationID: Int,
        locator: String?,
        percentage: Double
    ) {
        guard !didCloseReader, !showsSettings, !isLoadingSpine,
              activeSpinePresentationID == presentationID else { return }
        saveReadingPosition(locator: locator, percentage: percentage)
    }

    private func saveReadingPosition(locator: String?, percentage: Double) {
        let position = EPUBReadingPoint(spine: currentSpine, percentage: percentage)
        if let previous = statisticsPosition {
            appState.recordBookReading(
                book: book,
                seriesTitle: seriesTitle,
                words: EPUBWordProgress.wordsRead(
                    from: previous, to: position,
                    sectionWords: sectionWordCountBookID == book.id ? sectionWordCounts : [:]
                )
            )
        }
        statisticsPosition = position
        completionState.readingPositionChanged()
        saveCheckpoint(locator: locator, percentage: percentage, event: scenePhase == .active ? .reading : .appSwitch)
    }

    private func finishCheckpoint(event: ReaderCheckpointEvent) {
        guard activeSpinePresentationID != nil else { return }
        if let unsettledLocation {
            saveCheckpoint(locator: unsettledLocation.locator, percentage: unsettledLocation.percentage, event: event)
        } else if completionState.confirmedBookEnd {
            saveCheckpoint(locator: currentLocator, percentage: currentPercentage, event: event)
        } else {
            progress.finishReaderCheckpoint(book: book, page: currentSpine + 1, client: matchingClient, event: event)
        }
    }

    private func saveCheckpoint(locator: String?, percentage: Double, event: ReaderCheckpointEvent) {
        guard spineCount > 0, activeSpinePresentationID != nil else { return }
        let preserveSettledLocator = unsettledLocation == nil
        unsettledLocation = nil
        let checkpoint = ReadingCheckpoint(
            book: book,
            zeroBasedPage: currentSpine,
            pageCount: spineCount,
            completed: completionState.isComplete(
                spine: currentSpine, spineCount: spineCount, percentage: percentage
            ),
            epubLocator: locator
        )
        progress.saveReaderCheckpoint(
            checkpoint, client: matchingClient, event: event, preserveSettledLocator: preserveSettledLocator
        )
        recordHistory(page: checkpoint.page)
    }

    private func requestPageTurn(next: Bool) {
        guard !showsSettings, !isLoadingSpine,
              pendingSpineTransition == nil,
              let activeSpinePresentationID else { return }
        pageNavigationSequence &+= 1
        pageNavigationRequest = EPUBPageNavigationRequest(
            id: pageNavigationSequence,
            documentID: activeSpinePresentationID,
            direction: next ? .next : .previous
        )
    }

    private func pageBoundaryReached(next: Bool) {
        guard !showsSettings, !isLoadingSpine, pendingSpineTransition == nil else { return }
        completionState.confirmBoundary(next: next, spine: currentSpine, spineCount: spineCount)
        isLoadingSpine = true
        Task { await moveToSpine(next: next) }
    }

    private func moveToSpine(next: Bool) async {
        if next, currentSpine < spineCount - 1 {
            await loadSpine(spine: currentSpine + 1, locator: nil, next: true)
        } else if !next, currentSpine > 0 {
            await loadSpine(spine: currentSpine - 1, locator: nil, atEnd: true, next: false)
        } else {
            await moveToAdjacent(next: next)
        }
    }

    private func moveToAdjacent(next: Bool) async {
        defer { isLoadingSpine = false }
        finishCheckpoint(event: .bookTransition)
        guard let client = matchingClient else { return }
        do {
            let adjacent = try await client.adjacentBook(from: book, next: next)
            guard adjacent.contentKind == .epub else {
                throw ServerClientError.unsupported("The adjacent item uses the image reader. Close this reader to open it.")
            }
            resetSpinePresentations()
            if adjacent.seriesKey != book.seriesKey {
                appState.refreshReaderSettings()
                preferences = appState.epubReaderPreferences(for: adjacent.seriesKey)
            }
            book = adjacent
            currentSpine = 0
            currentLocator = nil
            adjacentBookFeedbackTrigger &+= 1
            await loadBook(using: matchingClient)
        } catch {
            errorMessage = next ? "There is no next EPUB in this sequence." : "There is no previous EPUB in this sequence."
        }
    }

    private func resetSpinePresentations() {
        completionState.readingPositionChanged()
        unsettledLocation = nil
        spineLoadSequence &+= 1
        spineTransitionCleanupTask?.cancel()
        spineTransitionCleanupTask = nil
        cancelSpinePrefetches()
        spinePresentations = []
        activeSpinePresentationID = nil
        pendingSpineTransition = nil
        revealedSpinePresentationID = nil
        isLoadingSpine = false
        pendingSectionScrub = nil
        showsSpineLoadingPill = false
        pageNavigationRequest = nil
    }

    private var spineTransitionAnimation: Animation {
        accessibilityReduceMotion
            ? .easeOut(duration: 0.12)
            : .timingCurve(0.22, 0.7, 0.25, 1, duration: 0.34)
    }

    private func spinePresentationOffset(
        _ presentation: EPUBSpinePresentation,
        in size: CGSize
    ) -> CGSize {
        guard !accessibilityReduceMotion,
              pendingSpineTransition?.presentationID == presentation.id,
              revealedSpinePresentationID != presentation.id,
              let next = pendingSpineTransition?.next else { return .zero }
        switch EPUBSpineTransitionMotion.insertionEdge(mode: presentation.mode, next: next) {
        case .top: return CGSize(width: 0, height: -size.height)
        case .bottom: return CGSize(width: 0, height: size.height)
        case .leading: return CGSize(width: -size.width, height: 0)
        case .trailing: return CGSize(width: size.width, height: 0)
        }
    }

    private func spinePresentationOpacity(_ presentation: EPUBSpinePresentation) -> Double {
        if prefetchedSpinePresentationIDs.values.contains(presentation.id) { return 0 }
        guard pendingSpineTransition?.presentationID == presentation.id,
              revealedSpinePresentationID != presentation.id else { return 1 }
        // Directional handoffs slide an opaque page; only Reduce Motion dissolves.
        return accessibilityReduceMotion || pendingSpineTransition?.next == nil ? 0 : 1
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

    private var sectionItems: [EPUBTableOfContentsItem] {
        guard tableOfContents.isEmpty else { return tableOfContents }
        return (0..<max(1, spineCount)).map {
            EPUBTableOfContentsItem(title: "Section \($0 + 1)", part: nil, page: $0)
        }
    }

    private func recordHistory(page: Int) {
        appState.recordHistory(book: book, seriesTitle: seriesTitle, page: page)
    }

    private var matchingClient: ServerClient? {
        appState.client(for: book.key.serverID)
    }

    private func refreshBookmarkState(locator: String?) {
        let locator = bookmarkLocator(locator)
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate {
            $0.bookID == bookID && $0.serverID == serverID && $0.locator == locator
        })
        currentLocationIsBookmarked = ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    private func toggleBookmark() {
        let locator = bookmarkLocator(currentLocator)
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let descriptor = FetchDescriptor<BookmarkRecord>(predicate: #Predicate {
            $0.bookID == bookID && $0.serverID == serverID && $0.locator == locator
        })
        if let existing = try? modelContext.fetch(descriptor).first {
            modelContext.delete(existing)
            currentLocationIsBookmarked = false
        } else {
            modelContext.insert(BookmarkRecord(
                book: book.key,
                page: currentSpine,
                locator: locator,
                title: "\(seriesTitle) · \(book.displayTitle)"
            ))
            currentLocationIsBookmarked = true
        }
        do {
            try modelContext.save()
            bookmarkFeedbackTrigger &+= 1
        } catch {
            refreshBookmarkState(locator: locator)
            errorMessage = "The bookmark could not be saved. \(error.localizedDescription)"
        }
    }

    private func bookmarkLocator(_ locator: String?) -> String {
        EPUBBookmarkLocation.normalized(locator)
    }
}

enum EPUBBookmarkLocation {
    static func normalized(_ locator: String?) -> String {
        locator?.nilIfEmpty ?? "//body"
    }
}

enum EPUBSectionScrub {
    /// Clamps a slider value to a valid zero-based spine index.
    static func commitTarget(value: Double, spineCount: Int) -> Int {
        min(max(0, Int(value)), max(0, spineCount - 1))
    }

    /// The slider follows a drag, then the released section while it loads,
    /// then the presented section.
    static func sliderValue(preview: Double?, pending: Int?, current: Int) -> Double {
        preview ?? pending.map(Double.init) ?? Double(current)
    }
}

enum EPUBSectionBoundaryNavigation {
    static let overscrollThreshold: CGFloat = 36

    static func requestedNext(
        offset: CGFloat,
        minimumOffset: CGFloat,
        maximumOffset: CGFloat,
        threshold: CGFloat = overscrollThreshold
    ) -> Bool? {
        if offset <= minimumOffset - threshold { return false }
        if offset >= maximumOffset + threshold { return true }
        return nil
    }

    /// Finger speed, in points per second, that still counts as pulling outward.
    static let outwardReleaseVelocity: CGFloat = 80

    static func releaseFallback(
        startOffset: CGFloat?,
        translation: CGFloat,
        velocity: CGFloat,
        minimumOffset: CGFloat,
        maximumOffset: CGFloat
    ) -> Bool? {
        guard let startOffset else { return nil }
        // Pan targets can run before UIScrollView applies its final offset.
        // Require a deliberate outward drag at an edge, not inertial scrolling,
        // and a finger still moving outward: easing back cancels the move.
        let distance = overscrollThreshold * 2
        if startOffset <= minimumOffset + 2, translation >= distance, velocity >= outwardReleaseVelocity {
            return false
        }
        if startOffset >= maximumOffset - 2, translation <= -distance, velocity <= -outwardReleaseVelocity {
            return true
        }
        return nil
    }

}

/// One request per completed drag, never per retained WebView lifetime.
struct EPUBBoundaryGestureState {
    private var direction: Bool?

    mutating func reset() { direction = nil }

    mutating func observe(offset: CGFloat, minimumOffset: CGFloat, maximumOffset: CGFloat) {
        // Only a pull that is past the threshold right now is armed. Easing
        // back below it, as the arrow unbends, cancels the move.
        direction = EPUBSectionBoundaryNavigation.requestedNext(
            offset: offset, minimumOffset: minimumOffset, maximumOffset: maximumOffset
        )
    }

    mutating func finish() -> Bool? {
        defer { reset() }
        return direction
    }
}

enum EPUBSpineTransitionMotion {
    static func insertionEdge(mode: EPUBReaderMode, next: Bool) -> ReaderBookTransitionEdge {
        switch mode {
        case .scrolling:
            next ? .bottom : .top
        case .paged:
            next ? .trailing : .leading
        }
    }
}

enum EPUBSpinePrefetchPolicy {
    static let renderRadius = 2
    static let documentRadius = 3

    static func targets(currentSpine: Int, spineCount: Int) -> [Int] {
        guard spineCount > 1 else { return [] }
        // Closest sections first, with forward reading preferred at each distance.
        return (1...documentRadius).flatMap { distance in
            [currentSpine + distance, currentSpine - distance].filter {
                $0 >= 0 && $0 < spineCount
            }
        }
    }
}

enum EPUBSectionSelection {
    static func selectedID(
        in items: [EPUBTableOfContentsItem],
        currentSpine: Int,
        currentLocator: String?
    ) -> String? {
        selectedItem(in: flatten(items), currentSpine: currentSpine, currentLocator: currentLocator)?.id
    }

    /// The title of the contents entry the reader is in: the entry the
    /// Sections list checks, or else the last entry that starts before the
    /// current section (a chapter can span several sections). Nil before the
    /// first entry or without a contents list.
    static func currentTitle(
        in items: [EPUBTableOfContentsItem],
        currentSpine: Int,
        currentLocator: String?
    ) -> String? {
        let flattened = flatten(items)
        if let selected = selectedItem(in: flattened, currentSpine: currentSpine, currentLocator: currentLocator) {
            return selected.title
        }
        // The nearest earlier start; among entries sharing it, the later one.
        let earlier = flattened.filter { $0.page < currentSpine }
        let nearestStart = earlier.map(\.page).max()
        return earlier.last { $0.page == nearestStart }?.title
    }

    private static func selectedItem(
        in flattened: [EPUBTableOfContentsItem],
        currentSpine: Int,
        currentLocator: String?
    ) -> EPUBTableOfContentsItem? {
        // Locators repeat across sections (every chapter file can start with
        // the same XPath), so an exact match counts only in this section.
        if let locator = currentLocator?.nilIfEmpty,
           let exact = flattened.first(where: { $0.page == currentSpine && $0.part?.nilIfEmpty == locator }) {
            return exact
        }
        return flattened.first { $0.page == currentSpine }
    }

    private static func flatten(_ items: [EPUBTableOfContentsItem]) -> [EPUBTableOfContentsItem] {
        items.flatMap { [$0] + flatten($0.children) }
    }
}

/// Keeps text clear of the Dynamic Island and home indicator. The reader
/// surface runs edge to edge, so the page pads its own top and bottom.
struct EPUBContentInsets: Equatable {
    let top: CGFloat
    let bottom: CGFloat

    private var declarations: String {
        "--tsundoku-safe-top:\(Self.pixels(top))px;--tsundoku-safe-bottom:\(Self.pixels(bottom))px"
    }

    /// Adds the inset variables to a prepared document before it loads, so
    /// the first layout and position restore already include them.
    func applied(to html: String) -> String {
        guard let head = html.range(of: "</head>") else { return html }
        var result = html
        result.replaceSubrange(head, with: "<style id=\"tsundoku-safe-area\">:root{\(declarations)}</style></head>")
        return result
    }

    var updateScript: String {
        "document.documentElement.style.setProperty('--tsundoku-safe-top','\(Self.pixels(top))px');document.documentElement.style.setProperty('--tsundoku-safe-bottom','\(Self.pixels(bottom))px');"
    }

    private static func pixels(_ value: CGFloat) -> Int { max(0, Int(value.rounded())) }
}

/// Where a link tapped inside an EPUB section leads.
enum EPUBLinkDestination: Equatable {
    /// A spine section, optionally at an element id or XPath within it.
    case section(spine: Int, part: String?)
    /// An element id in the section that is showing.
    case anchor(String)
    /// A page the reading order does not include, normally the book's own
    /// contents page. Tsundoku shows its Sections list instead.
    case tableOfContents
}

/// Kavita rewrites every book-internal link to `javascript:void(0)` and keeps
/// its destination in `kavita-page` (spine index) and `kavita-part` (element id).
/// With content scripts disabled, the reader resolves those itself.
enum EPUBLinkHitTest {
    enum Action: Equatable {
        case navigate(EPUBLinkDestination)
        case external
        case selection
    }

    static func script(x: CGFloat, y: CGFloat) -> String {
        """
        (() => {
          if (window.getSelection()?.isCollapsed === false) return {selection: true};
          const target = document.elementFromPoint(\(Double(x)), \(Double(y)));
          const link = target && target.closest ? target.closest('a') : null;
          if (!link) return null;
          return {page: link.getAttribute('kavita-page'), part: link.getAttribute('kavita-part'), href: link.getAttribute('href')};
        })()
        """
    }

    static func action(for link: [String: Any]?) -> Action? {
        guard let link else { return nil }
        if link["selection"] as? Bool == true { return .selection }
        let part = (link["part"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let pageValue = link["page"] as? String,
           let page = Int(pageValue.trimmingCharacters(in: .whitespacesAndNewlines)), page >= 0 {
            return .navigate(.section(spine: page, part: part))
        }
        let href = (link["href"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lowercased = href.lowercased()
        if href.isEmpty || href == "#" || lowercased.hasPrefix("javascript:") { return nil }
        if lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://")
            || lowercased.hasPrefix("mailto:") || lowercased.hasPrefix("tel:") {
            return .external
        }
        if href.hasPrefix("#") {
            let fragment = String(href.dropFirst())
            return (fragment.removingPercentEncoding ?? fragment).nilIfEmpty.map { .navigate(.anchor($0)) }
        }
        // A relative link Kavita could not map points outside the reading
        // order, almost always the publisher's contents page.
        return .navigate(.tableOfContents)
    }
}

private struct EPUBPageNavigationRequest: Equatable {
    enum Direction {
        case previous
        case next
    }

    let id: Int
    let documentID: Int
    let direction: Direction
}

private struct EPUBSpinePresentation: Identifiable {
    let id: Int
    let mode: EPUBReaderMode
    let html: String
    let resourceMap: [String: String]
    let initialLocator: String?
    let initialAtEnd: Bool
    let initialRenderedPage: Int?
}

private struct EPUBPrefetchedSpine {
    let bookID: String
    let preferences: EPUBReaderPreferences
    let document: EPUBPreparedDocument
}

private struct EPUBPrefetchedSpineLocation {
    let locator: String?
    let percentage: Double
    let renderedPage: Int
    let renderedPageCount: Int
}

private struct EPUBSpineTransition {
    let presentationID: Int
    let sourceSpine: Int
    let targetSpine: Int
    let locator: String?
    let atEnd: Bool
    let percentage: Double?
    let renderedPage: Int?
    let renderedPageCount: Int?
    let next: Bool?
    let resetsStatisticsBaseline: Bool
    let savesProgress: Bool
}

private struct EPUBWebView: UIViewRepresentable {
    let edgeTapPageTurns: Bool
    let advancesOnDoubleTap: Bool
    let html: String
    let resourceMap: [String: String]
    let resourceCache: EPUBResourceCache
    let book: Book
    let client: ServerClient?
    let offlineManifest: EPUBPackageManifest?
    let mode: EPUBReaderMode
    let documentID: Int
    let initialLocator: String?
    let initialAtEnd: Bool
    let initialRenderedPage: Int?
    let contentInsets: EPUBContentInsets
    let navigationRequest: EPUBPageNavigationRequest?
    let onReady: () -> Void
    let onLocationChanged: (String?, Double, Int, Int, Bool) -> Void
    let onLocationSettled: (String?, Double) -> Void
    let onPageBoundary: (Bool) -> Void
    let onToggleChrome: () -> Void
    let onLinkActivated: (EPUBLinkDestination) -> Void
    let onBoundaryPull: (ReaderBoundaryPull?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            mode: mode,
            documentID: documentID,
            initialLocator: initialLocator,
            initialAtEnd: initialAtEnd,
            initialRenderedPage: initialRenderedPage,
            onReady: onReady,
            onLocationChanged: onLocationChanged,
            onLocationSettled: onLocationSettled,
            onPageBoundary: onPageBoundary,
            onToggleChrome: onToggleChrome,
            onLinkActivated: onLinkActivated,
            onBoundaryPull: onBoundaryPull
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(context.coordinator, name: "readerEvent")
        let handler = EPUBResourceSchemeHandler(
            book: book,
            client: client,
            offlineManifest: offlineManifest,
            resourceMap: resourceMap,
            resourceCache: resourceCache
        )
        context.coordinator.resourceHandler = handler
        configuration.setURLSchemeHandler(handler, forURLScheme: "tsundoku-resource")
        configuration.setURLSchemeHandler(EPUBBundledFontSchemeHandler(), forURLScheme: "tsundoku-font")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        // Paged EPUB navigation is deliberately controlled by exact JavaScript
        // viewport offsets. Allowing WebKit's pan recognizer to move the same
        // document can leave the viewport between two CSS columns.
        webView.scrollView.isPagingEnabled = false
        webView.scrollView.isScrollEnabled = mode == .scrolling
        webView.scrollView.bounces = mode == .scrolling
        webView.scrollView.alwaysBounceVertical = mode == .scrolling
        // The SwiftUI host already owns the full-screen safe-area policy. Letting
        // UIScrollView adjust again leaves an empty home-indicator-height strip.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero
        webView.insetsLayoutMarginsFromSafeArea = false
        webView.scrollView.insetsLayoutMarginsFromSafeArea = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        webView.addGestureRecognizer(tap)
        // Observe holds without cancelling WebKit's selection or edit menu.
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.35
        hold.cancelsTouchesInView = false
        hold.delaysTouchesEnded = false
        hold.delegate = context.coordinator
        webView.addGestureRecognizer(hold)
        tap.require(toFail: hold)
        if mode == .paged {
            let previous = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped(_:)))
            previous.direction = .right
            previous.cancelsTouchesInView = false
            previous.delegate = context.coordinator
            let next = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped(_:)))
            next.direction = .left
            next.cancelsTouchesInView = false
            next.delegate = context.coordinator
            previous.require(toFail: hold)
            next.require(toFail: hold)
            tap.require(toFail: previous)
            tap.require(toFail: next)
            webView.addGestureRecognizer(previous)
            webView.addGestureRecognizer(next)
        } else {
            let advance = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
            advance.numberOfTapsRequired = 2
            advance.delegate = context.coordinator
            advance.isEnabled = advancesOnDoubleTap
            webView.addGestureRecognizer(advance)
            advance.require(toFail: hold)
            tap.require(toFail: advance)
            context.coordinator.advanceTap = advance
            webView.scrollView.panGestureRecognizer.addTarget(
                context.coordinator,
                action: #selector(Coordinator.scrollViewPanned(_:))
            )
        }
        context.coordinator.edgeTapPageTurns = edgeTapPageTurns
        context.coordinator.webView = webView
        context.coordinator.contentInsets = contentInsets
        webView.loadHTMLString(contentInsets.applied(to: html), baseURL: URL(string: "about:blank"))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.edgeTapPageTurns = edgeTapPageTurns
        context.coordinator.advanceTap?.isEnabled = advancesOnDoubleTap
        context.coordinator.updateContentInsets(contentInsets)
        context.coordinator.handle(navigationRequest)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
        weak var webView: WKWebView?
        var edgeTapPageTurns = true
        weak var advanceTap: UITapGestureRecognizer?
        var resourceHandler: EPUBResourceSchemeHandler?
        private let mode: EPUBReaderMode
        private let documentID: Int
        private let initialLocator: String?
        private let initialAtEnd: Bool
        private let initialRenderedPage: Int?
        private let onReady: () -> Void
        private let onLocationChanged: (String?, Double, Int, Int, Bool) -> Void
        private let onLocationSettled: (String?, Double) -> Void
        private let onPageBoundary: (Bool) -> Void
        private let onToggleChrome: () -> Void
        private let onLinkActivated: (EPUBLinkDestination) -> Void
        private let onBoundaryPull: (ReaderBoundaryPull?) -> Void
        private var hasTextSelection = false
        private var didRestoreInitialLocation = false
        private var lastNavigationRequestID: Int?
        private var pendingNavigationRequest: EPUBPageNavigationRequest?
        private var boundaryGesture = EPUBBoundaryGestureState()
        private var panStartOffset: CGFloat?
        private var panViewportSize: CGSize?
        var contentInsets = EPUBContentInsets(top: 0, bottom: 0)

        /// Rotation changes the safe area together with the viewport, so the
        /// page's resize restoration keeps the reading anchor in place.
        func updateContentInsets(_ insets: EPUBContentInsets) {
            guard insets != contentInsets else { return }
            contentInsets = insets
            webView?.evaluateJavaScript(insets.updateScript)
        }

        init(
            mode: EPUBReaderMode,
            documentID: Int,
            initialLocator: String?,
            initialAtEnd: Bool,
            initialRenderedPage: Int?,
            onReady: @escaping () -> Void,
            onLocationChanged: @escaping (String?, Double, Int, Int, Bool) -> Void,
            onLocationSettled: @escaping (String?, Double) -> Void,
            onPageBoundary: @escaping (Bool) -> Void,
            onToggleChrome: @escaping () -> Void,
            onLinkActivated: @escaping (EPUBLinkDestination) -> Void,
            onBoundaryPull: @escaping (ReaderBoundaryPull?) -> Void
        ) {
            self.mode = mode
            self.documentID = documentID
            self.initialLocator = initialLocator
            self.initialAtEnd = initialAtEnd
            self.initialRenderedPage = initialRenderedPage
            self.onReady = onReady
            self.onLocationChanged = onLocationChanged
            self.onLocationSettled = onLocationSettled
            self.onPageBoundary = onPageBoundary
            self.onToggleChrome = onToggleChrome
            self.onLinkActivated = onLinkActivated
            self.onBoundaryPull = onBoundaryPull
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            let locatorJSON = initialLocator.flatMap { try? JSONSerialization.data(withJSONObject: [$0]) }
                .flatMap { String(data: $0, encoding: .utf8) }
                .map { String($0.dropFirst().dropLast()) }
                ?? "null"
            let script = Self.observationScript(
                locatorJSON: locatorJSON,
                initialAtEnd: initialAtEnd,
                initialRenderedPage: initialRenderedPage,
                isPaged: mode == .paged
            )
            webView.callAsyncJavaScript(
                EPUBRenderReadiness.script(restoration: script),
                arguments: [:], in: nil, in: .page
            ) { [weak self] result in
                guard let self, case .success = result else { return }
                self.didRestoreInitialLocation = true
                self.webView?.evaluateJavaScript("window.tsundokuReport(false)")
                self.onReady()
                if let pending = self.pendingNavigationRequest {
                    self.pendingNavigationRequest = nil
                    self.handle(pending)
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let selected = body["selection"] as? Bool {
                hasTextSelection = selected
                if !selected { releaseKeyboardFocusIfClear() }
                return
            }
            guard didRestoreInitialLocation else { return }
            let locator = body["locator"] as? String
            let percentage = min(1, max(0, body["percentage"] as? Double ?? 0))
            let page = max(1, (body["page"] as? NSNumber)?.intValue ?? 1)
            let pageCount = max(page, (body["pageCount"] as? NSNumber)?.intValue ?? 1)
            let settled = body["settled"] as? Bool ?? false
            let userInitiated = body["userInitiated"] as? Bool ?? false
            onLocationChanged(locator, percentage, page, pageCount, userInitiated)
            if settled { onLocationSettled(locator, percentage) }
        }

        private func releaseKeyboardFocusIfClear() {
            guard ReaderRemoteControls.shared.bindings.hasKeyBindings, let webView else { return }
            // A handle drag can briefly collapse the range. Check the live selection
            // before resigning focus so a new range keeps its system menu.
            webView.evaluateJavaScript("window.getSelection()?.isCollapsed === true") { [weak self] result, _ in
                guard let self, !self.hasTextSelection, result as? Bool == true else { return }
                self.webView?.endEditing(true)
            }
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let webView else { return }
            let advance = gesture === advanceTap
            let point = gesture.location(in: webView)
            // Content JavaScript is disabled, so the reader resolves links
            // itself. A tap on a link follows it instead of toggling chrome or
            // turning the page, wherever the link sits.
            webView.evaluateJavaScript(EPUBLinkHitTest.script(x: point.x, y: point.y)) { [weak self] result, _ in
                guard let self, let webView = self.webView else { return }
                switch EPUBLinkHitTest.action(for: result as? [String: Any]) {
                case .navigate(let destination):
                    self.onLinkActivated(destination)
                case .external:
                    self.releaseKeyboardFocusIfClear()
                case .selection:
                    // The selectionchange event releases focus on dismissal.
                    break
                case nil:
                    // Relinquish keyboard focus only after ruling out selection.
                    if ReaderRemoteControls.shared.bindings.hasKeyBindings { webView.endEditing(true) }
                    if advance { self.turnPage(next: true) }
                    else { self.handleTap(at: point, in: webView) }
                }
            }
        }

        private func handleTap(at point: CGPoint, in webView: WKWebView) {
            switch ReaderTapNavigation.action(
                direction: mode == .paged ? .leftToRight : nil,
                edgeTapPageTurns: edgeTapPageTurns, x: point.x, width: webView.bounds.width
            ) {
            case .previousPage: turnPage(next: false)
            case .nextPage: turnPage(next: true)
            case .toggleChrome: onToggleChrome()
            }
        }

        @objc func swiped(_ gesture: UISwipeGestureRecognizer) {
            turnPage(next: gesture.direction == .left, fromSwipe: true)
        }

        @objc func scrollViewPanned(_ gesture: UIPanGestureRecognizer) {
            guard mode == .scrolling,
                  didRestoreInitialLocation else { return }
            if gesture.state == .began {
                boundaryGesture.reset()
                panStartOffset = webView?.scrollView.contentOffset.y
                panViewportSize = webView?.bounds.size
                onBoundaryPull(nil)
            }
            if gesture.state == .cancelled || gesture.state == .failed {
                boundaryGesture.reset()
                panStartOffset = nil
                onBoundaryPull(nil)
                return
            }
            guard gesture.state == .changed || gesture.state == .ended,
                  let scrollView = webView?.scrollView else { return }
            guard panViewportSize == webView?.bounds.size else {
                boundaryGesture.reset()
                panStartOffset = nil
                panViewportSize = nil
                onBoundaryPull(nil)
                return
            }
            let minimumOffset = -scrollView.adjustedContentInset.top
            let maximumOffset = max(
                minimumOffset,
                scrollView.contentSize.height - scrollView.bounds.height
                    + scrollView.adjustedContentInset.bottom
            )
            boundaryGesture.observe(
                offset: scrollView.contentOffset.y,
                minimumOffset: minimumOffset,
                maximumOffset: maximumOffset
            )
            guard gesture.state == .ended else {
                onBoundaryPull(ReaderBoundaryPull.measure(
                    offset: scrollView.contentOffset.y,
                    minimumOffset: minimumOffset,
                    maximumOffset: maximumOffset,
                    threshold: EPUBSectionBoundaryNavigation.overscrollThreshold
                ))
                return
            }
            onBoundaryPull(nil)
            let next = boundaryGesture.finish() ?? EPUBSectionBoundaryNavigation.releaseFallback(
                startOffset: panStartOffset,
                translation: gesture.translation(in: scrollView).y,
                velocity: gesture.velocity(in: scrollView).y,
                minimumOffset: minimumOffset,
                maximumOffset: maximumOffset
            )
            panStartOffset = nil
            guard let next else { return }
            // Let the outgoing rubber band settle naturally beneath the slide.
            // Clamping here causes a visible one-frame jump before the handoff.
            onPageBoundary(next)
        }

        func handle(_ request: EPUBPageNavigationRequest?) {
            guard let request,
                  request.documentID == documentID,
                  request.id != lastNavigationRequestID else { return }
            guard didRestoreInitialLocation else {
                pendingNavigationRequest = request
                return
            }
            lastNavigationRequestID = request.id
            turnPage(next: request.direction == .next)
        }

        private func turnPage(next: Bool, fromSwipe: Bool = false) {
            guard didRestoreInitialLocation else { return }
            webView?.evaluateJavaScript("window.tsundokuTurnPage(\(next ? 1 : -1), \(fromSwipe))") { [weak self] result, error in
                guard error == nil, let moved = result as? Bool else { return }
                if !moved { self?.onPageBoundary(next) }
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // A touch that starts on a selection belongs to WebKit through dismissal.
            if hasTextSelection { return false }
            var view = touch.view
            while let current = view {
                if current is UIControl { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .linkActivated {
                if url.scheme == "http" || url.scheme == "https" {
                    UIApplication.shared.open(url)
                }
                // Book-internal links are resolved by the tap handler. Letting
                // WebKit follow their placeholder `#` would jump to the top of
                // the section.
                decisionHandler(.cancel)
                return
            }
            let allowed = url.scheme == "about" || url.scheme == "tsundoku-resource"
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? { nil }

        fileprivate static func observationScript(
            locatorJSON: String,
            initialAtEnd: Bool,
            initialRenderedPage: Int?,
            isPaged: Bool
        ) -> String {
            """
            (() => {
              const paged = \(isPaged ? "true" : "false");
              const xpath = el => {
                if (!el) return null;
                const parts = [];
                while (el && el.nodeType === 1 && el !== document.documentElement) {
                  let index = 1, sibling = el.previousElementSibling;
                  while (sibling) { if (sibling.tagName === el.tagName) index++; sibling = sibling.previousElementSibling; }
                  parts.unshift(el.tagName.toLowerCase() + '[' + index + ']');
                  el = el.parentElement;
                }
                return '//body/' + parts.slice(parts.indexOf('body[1]') + 1).join('/');
              };
              let timer;
              let turnInProgress = false;
              let restoringLayout = false;
              let userScroll = false;
              let stableAnchor = null;
              let viewportWidth = innerWidth, viewportHeight = innerHeight;
              let resizeTimer;
              const viewportChanged = () => innerWidth !== viewportWidth || innerHeight !== viewportHeight;
              const content = document.querySelector('.book-content');
              const trailingInset = (() => {
                if (!paged || !content) return null;
                const inset = document.createElement('div');
                inset.setAttribute('aria-hidden', 'true');
                inset.style.cssText = 'position:absolute;top:0;height:1px;pointer-events:none;visibility:hidden';
                document.body.appendChild(inset);
                return inset;
              })();
              const updateTrailingInset = () => {
                if (!trailingInset || !content) return;
                const margin = Math.max(0, parseFloat(getComputedStyle(content).paddingRight) || 0);
                // An odd final column still occupies a complete spread. This
                // keeps its offset exact and prevents a half-spread last turn.
                const width = Math.max(1, document.documentElement.clientWidth);
                const extent = content.scrollWidth > content.clientWidth + 2
                  ? content.scrollWidth + margin : content.clientWidth;
                const end = Math.ceil((extent - .5) / width) * width;
                trailingInset.style.left = (end - 1) + 'px';
                trailingInset.style.width = '1px';
              };
              updateTrailingInset();
              const horizontalMetrics = () => {
                const root = document.scrollingElement;
                const horizontal = paged && root.scrollWidth > root.clientWidth + 2;
                return {root, horizontal, viewport:Math.max(1, root.clientWidth)};
              };
              const snapHorizontalPage = () => {
                const {root, horizontal, viewport} = horizontalMetrics();
                if (!horizontal) return false;
                const target = Math.max(0, Math.min(root.scrollWidth - viewport, Math.round(root.scrollLeft / viewport) * viewport));
                if (Math.abs(target - root.scrollLeft) < .5) return false;
                root.scrollTo({left:target,behavior:'auto'});
                return true;
              };
              window.tsundokuReport = settled => {
                // Scroll may arrive before resize/ResizeObserver. Keep the old
                // DOM anchor until the new viewport has been restored.
                if (restoringLayout || viewportChanged()) return;
                const nodes = Array.from(document.querySelectorAll('.book-content p,.book-content div,.book-content li,.book-content h1,.book-content h2,.book-content h3,.book-content img'));
                const line = Math.min(120, window.innerHeight * .15);
                const {root, horizontal, viewport} = horizontalMetrics();
                let target = null, distance = Infinity;
                nodes.forEach(node => {
                  const rect = node.getBoundingClientRect();
                  const visible = horizontal
                    ? rect.right > 0 && rect.left < viewport && rect.bottom > 0 && rect.top < root.clientHeight
                    : rect.bottom >= 0;
                  const columns = parseInt(getComputedStyle(content).getPropertyValue('--tsundoku-columns')) || 1;
                  // Sample the first page of a spread before its second page.
                  const column = horizontal ? Math.floor(Math.max(0, rect.left) / (viewport / columns)) : 0;
                  const d = column * root.clientHeight + Math.abs(rect.top - line) + Math.abs(rect.left) * .01;
                  if (visible && d < distance) { target = node; distance = d; }
                });
                const max = horizontal ? root.scrollWidth - root.clientWidth : root.scrollHeight - root.clientHeight;
                const offset = horizontal ? root.scrollLeft : root.scrollTop;
                // WebKit may briefly retain a pre-layout/overscroll offset.
                // Keep the script checkpoint bounded, just like its native receiver.
                const percentage = max > 0 ? Math.max(0, Math.min(1, offset/max)) : 0;
                const pageViewport = Math.max(1, horizontal ? viewport : root.clientHeight);
                const extent = Math.max(pageViewport, horizontal ? root.scrollWidth : root.scrollHeight);
                const pageCount = Math.max(1, Math.ceil(extent / pageViewport));
                const atEnd = max <= 1 || offset >= max - 2;
                const pageIndex = horizontal
                  ? Math.round(offset / pageViewport)
                  : (atEnd ? pageCount - 1 : Math.floor(offset / pageViewport));
                const page = Math.max(1, Math.min(pageCount, pageIndex + 1));
                if (target && (!stableAnchor || userScroll || settled)) {
                  const rect = target.getBoundingClientRect();
                  // A DOM text offset also survives a long paragraph splitting
                  // into different columns after folding.
                  const fragment = Array.from(target.getClientRects()).find(r =>
                    r.right > 0 && r.left < viewport && r.bottom > 0 && r.top < root.clientHeight) ?? rect;
                  const caret = document.caretRangeFromPoint(
                    Math.min(viewport - 1, Math.max(1, fragment.left + 2)),
                    Math.min(root.clientHeight - 1, Math.max(1, fragment.top + 1, Math.min(line, fragment.bottom - 1))));
                  stableAnchor = {node:target, fraction:(line - rect.top) / Math.max(1, rect.height),
                    percentage,
                    caret:caret && target.contains(caret.startContainer) ? caret.cloneRange() : null};
                }
                window.webkit.messageHandlers.readerEvent.postMessage({locator:xpath(stableAnchor?.node ?? target), percentage:stableAnchor?.percentage ?? percentage, page, pageCount, userInitiated:userScroll, settled:!!settled});
              };
              let selectionActive = false;
              document.addEventListener('selectionchange', () => {
                const active = window.getSelection()?.isCollapsed === false;
                if (active === selectionActive) return;
                selectionActive = active;
                window.webkit.messageHandlers.readerEvent.postMessage({selection:active});
              });
              window.tsundokuTurnPage = (direction, fromSwipe = false) => {
                // Selection may begin after touch-down. Null ignores the swipe,
                // whereas false would tell Swift to navigate to another section.
                if (fromSwipe && window.getSelection()?.isCollapsed === false) return null;
                if (restoringLayout || viewportChanged() || turnInProgress) return true;
                const {root, horizontal} = horizontalMetrics();
                const viewport = horizontal ? root.clientWidth : Math.max(1, root.clientHeight * .9);
                const offset = horizontal ? root.scrollLeft : root.scrollTop;
                const max = horizontal ? root.scrollWidth - root.clientWidth : root.scrollHeight - root.clientHeight;
                const currentPage = horizontal ? Math.round(offset / Math.max(1, viewport)) : 0;
                const target = horizontal
                  ? Math.max(0, Math.min(max, (currentPage + direction) * viewport))
                  : Math.max(0, Math.min(max, offset + direction * viewport));
                if (Math.abs(target - offset) < 2) return false;
                turnInProgress = true;
                userScroll = true;
                if (paged) {
                  const cue = document.getElementById('tsundoku-page-cue');
                  if (cue) {
                    cue.className = '';
                    void cue.offsetWidth;
                    cue.className = direction > 0 ? 'next' : 'previous';
                  }
                }
                root.scrollTo(horizontal ? {left:target,behavior:'smooth'} : {top:target,behavior:'smooth'});
                clearTimeout(timer);
                timer=setTimeout(() => {
                  if (restoringLayout || viewportChanged() || !userScroll) return;
                  if (horizontal) snapHorizontalPage();
                  turnInProgress = false;
                  window.tsundokuReport(true);
                  userScroll = false;
                }, 400);
                return true;
              };
              const restoreViewport = () => {
                if (!viewportChanged() && !restoringLayout) return;
                restoringLayout = true;
                userScroll = false;
                turnInProgress = false;
                clearTimeout(timer);
                clearTimeout(resizeTimer);
                viewportWidth = innerWidth; viewportHeight = innerHeight;
                updateTrailingInset();
                const root = document.scrollingElement;
                if (stableAnchor && stableAnchor.node.isConnected) {
                  const rect = stableAnchor.node.getBoundingClientRect();
                  if (paged) {
                    const caretRect = stableAnchor.caret?.getBoundingClientRect();
                    const left = root.scrollLeft + (caretRect?.width || caretRect?.height ? caretRect.left : rect.left);
                    root.scrollTo({left:Math.floor((left + .5) / Math.max(1, root.clientWidth)) * root.clientWidth,top:0,behavior:'instant'});
                    snapHorizontalPage();
                  } else {
                    const line = Math.min(120, innerHeight * .15);
                    root.scrollTo({top:root.scrollTop + rect.top + stableAnchor.fraction * rect.height - line,behavior:'instant'});
                  }
                }
                // Repeated intermediate sizes retain the original anchor. Wait
                // for layout to stop before sampling a new one; never settle.
                resizeTimer = setTimeout(() => {
                  restoringLayout = false;
                  window.tsundokuReport(false);
                }, 180);
              };
              addEventListener('resize', restoreViewport);
              const beginUserScroll = () => {
                if (!restoringLayout && !viewportChanged()) userScroll = true;
              };
              addEventListener('touchmove', beginUserScroll, {passive:true});
              addEventListener('wheel', beginUserScroll, {passive:true});
              addEventListener('keydown', event => {
                if (['ArrowDown','ArrowUp','PageDown','PageUp',' '].includes(event.key)) beginUserScroll();
              });
              addEventListener('scroll', () => {
                if (restoringLayout || viewportChanged()) { restoreViewport(); return; }
                window.tsundokuReport(false);
                clearTimeout(timer);
                if (!userScroll) return;
                timer=setTimeout(() => {
                  if (restoringLayout || viewportChanged() || !userScroll) return;
                  if (snapHorizontalPage()) {
                    timer=setTimeout(() => { if (userScroll && !restoringLayout && !viewportChanged()) window.tsundokuReport(true); userScroll = false; }, 50);
                  } else {
                    window.tsundokuReport(true);
                    userScroll = false;
                  }
                  turnInProgress = false;
                }, 350);
              }, {passive:true});
              window.tsundokuResizeObserver = new ResizeObserver(() => {
                if (viewportChanged() || restoringLayout) { restoreViewport(); return; }
                updateTrailingInset();
                window.tsundokuReport(false);
              });
              if (content) window.tsundokuResizeObserver.observe(content);
              const initial = \(locatorJSON);
              const initialPage = \(initialRenderedPage.map(String.init) ?? "null");
              if (paged && initialPage) {
                const root = document.scrollingElement;
                root.scrollTo({left:(initialPage - 1) * root.clientWidth,behavior:'auto'});
              } else if (initial) {
                let node = null;
                if (initial.startsWith('/') || initial.startsWith('id(')) {
                  try { node = document.evaluate(initial, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue; } catch (_) {}
                } else {
                  // Table-of-contents entries and in-book links name an element id.
                  node = document.getElementById(initial) ?? document.getElementsByName(initial)[0] ?? null;
                }
                if (node) {
                  // Explicit offsets also work in hidden WebViews, where
                  // scrollIntoView can be skipped. Paged mode opens the column
                  // page that contains the element's start.
                  const root = document.scrollingElement;
                  const rect = node.getBoundingClientRect();
                  if (paged) {
                    const width = Math.max(1, root.clientWidth);
                    root.scrollTo({left:Math.floor((root.scrollLeft + rect.left + .5) / width) * width,top:0,behavior:'instant'});
                  } else {
                    root.scrollTo({top:root.scrollTop + rect.top,behavior:'instant'});
                  }
                }
              } else if (\(initialAtEnd ? "true" : "false")) {
                const root = document.scrollingElement;
                root.scrollTo({left:root.scrollWidth,top:root.scrollHeight});
              }
              snapHorizontalPage();
              window.tsundokuReport(false);
            })();
            """
        }
    }
}

#if DEBUG
enum EPUBReaderScriptTesting {
    @MainActor
    static func observationScript(
        locatorJSON: String = "null",
        initialAtEnd: Bool = false,
        initialRenderedPage: Int? = nil,
        isPaged: Bool = true
    ) -> String {
        EPUBWebView.Coordinator.observationScript(
            locatorJSON: locatorJSON,
            initialAtEnd: initialAtEnd,
            initialRenderedPage: initialRenderedPage,
            isPaged: isPaged
        )
    }
}
#endif

enum EPUBRenderReadiness {
    static func script(restoration: String) -> String {
        """
        await document.fonts.ready;
        // Build the scroll extent before applying a locator or page offset.
        // Hidden prefetch WebViews may not otherwise lay out until after restoration.
        void document.documentElement.offsetHeight;
        \(restoration)
        // Commit the restored position even when this WebView is still hidden.
        // requestAnimationFrame is throttled/suspended for offscreen documents.
        void document.documentElement.offsetHeight;
        return true;
        """
    }
}

/// Shared only by this reader session; resources never cross a book revision or server.
actor EPUBResourceCache {
    struct Key: Hashable, Sendable {
        let book: BookKey
        let revision: String
        let url: URL
    }

    private var values: [Key: Data] = [:]
    private var recency: [Key] = []
    private var bytes = 0
    private var generation = 0
    private let byteLimit: Int
    private var inFlight: [Key: Task<Data, Error>] = [:]

    init(byteLimit: Int = 48 * 1_024 * 1_024) { self.byteLimit = max(0, byteLimit) }

    func removeAll() {
        generation &+= 1
        values.removeAll()
        recency.removeAll()
        bytes = 0
    }

    func data(for key: Key, load: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let value = values[key] {
            recency.removeAll { $0 == key }
            recency.append(key)
            return value
        }
        if let task = inFlight[key] { return try await task.value }
        let requestGeneration = generation
        let task = Task.detached(priority: .userInitiated, operation: load)
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let value = try await task.value
        if requestGeneration == generation, value.count <= byteLimit {
            while bytes + value.count > byteLimit || recency.count >= 128 {
                guard let oldest = recency.first else { break }
                recency.removeFirst()
                bytes -= values.removeValue(forKey: oldest)?.count ?? 0
            }
            values[key] = value
            recency.append(key)
            bytes += value.count
        }
        return value
    }
}

private final class EPUBResourceSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    private let book: Book
    private let client: ServerClient?
    private let offlineManifest: EPUBPackageManifest?
    private let resourceMap: [String: String]
    private let resourceCache: EPUBResourceCache
    private let taskLock = NSLock()
    private var activeTasks: Set<ObjectIdentifier> = []

    init(book: Book, client: ServerClient?, offlineManifest: EPUBPackageManifest?, resourceMap: [String: String], resourceCache: EPUBResourceCache) {
        self.book = book
        self.client = client
        self.offlineManifest = offlineManifest
        self.resourceMap = resourceMap
        self.resourceCache = resourceCache
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        _ = taskLock.withLock { activeTasks.insert(taskID) }
        guard let customURL = urlSchemeTask.request.url else {
            if consumeTask(taskID) {
                urlSchemeTask.didFailWithError(KavitaClientError.invalidResponse)
            }
            return
        }
        Task {
            do {
                guard let remoteURL = EPUBDocumentBuilder.remoteURL(from: customURL)
                    ?? resourceMap[customURL.absoluteString].flatMap(URL.init(string:)) else {
                    throw KavitaClientError.invalidResponse
                }
                let key = EPUBResourceCache.Key(book: book.key, revision: book.contentRevision, url: remoteURL)
                let data = try await resourceCache.data(for: key) { [book, client, offlineManifest] in
                    if let offlineManifest, offlineManifest.isComplete,
                       offlineManifest.completedResourceURLs.contains(remoteURL.absoluteString) {
                        return try Data(contentsOf: EPUBOfflinePackage.resourceURL(for: book.key, remoteURL: remoteURL))
                    } else if let client {
                        let request = try await client.epubResourceRequest(book: book, reference: remoteURL.absoluteString)
                        return try await client.data(for: request)
                    } else {
                        throw ServerClientError.unsupported("The EPUB resource is unavailable offline.")
                    }
                }
                let type = EPUBDocumentBuilder.resourceMIMEType(for: remoteURL)
                let response = URLResponse(url: customURL, mimeType: type, expectedContentLength: data.count, textEncodingName: nil)
                guard consumeTask(taskID) else { return }
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } catch {
                if consumeTask(taskID) {
                    urlSchemeTask.didFailWithError(error)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        _ = taskLock.withLock { activeTasks.remove(taskID) }
    }

    private func consumeTask(_ taskID: ObjectIdentifier) -> Bool {
        taskLock.withLock { activeTasks.remove(taskID) != nil }
    }
}

final class EPUBBundledFontSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let resourceURL = urlSchemeTask.request.url,
              let fileURL = EPUBBundledFont.fileURL(for: resourceURL) else {
            urlSchemeTask.didFailWithError(KavitaClientError.invalidResponse)
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let response = URLResponse(
                url: resourceURL,
                mimeType: "font/woff2",
                expectedContentLength: data.count,
                textEncodingName: nil
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

private struct EPUBTableOfContentsSheet: View {
    private struct Entry: Identifiable {
        let item: EPUBTableOfContentsItem
        let level: Int
        var id: String { "\(item.id):\(level)" }
    }

    @Environment(\.dismiss) private var dismiss
    let items: [EPUBTableOfContentsItem]
    let selectedSectionID: String?
    let select: (EPUBTableOfContentsItem) -> Void

    var body: some View {
        NavigationStack {
            List(flattenedItems) { entry in
                Button {
                    select(entry.item)
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.item.title)
                            .padding(.leading, CGFloat(entry.level) * 14)
                        Spacer()
                        if entry.item.id == selectedSectionID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
                .navigationTitle("Sections")
                .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private var flattenedItems: [Entry] {
        func append(_ values: [EPUBTableOfContentsItem], level: Int, to result: inout [Entry]) {
            for item in values {
                result.append(Entry(item: item, level: level))
                append(item.children, level: level + 1, to: &result)
            }
        }
        var result: [Entry] = []
        append(items, level: 0, to: &result)
        return result
    }
}

private struct EPUBSettingsPanel: View {
    @Binding var preferences: EPUBReaderPreferences
    let hasChanges: Bool
    let seriesTitle: String
    let onSave: (ReaderPreferenceScope) throws -> Void
    let onDiscard: () -> Void

    var body: some View {
        NavigationStack {
            EPUBReaderSettingsForm(preferences: $preferences, isLivePreview: true)
                .navigationTitle("Live Preview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(hasChanges ? "Discard" : "Close", action: onDiscard)
                            .accessibilityIdentifier("reader.preferences.discard")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        ReaderSettingsSaveButton(
                            seriesTitle: seriesTitle,
                            defaultsTitle: "EPUB Books defaults",
                            hasChanges: hasChanges,
                            onSave: onSave
                        )
                    }
                }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("epub.settings.livePreview")
    }
}

struct EPUBReaderSettingsForm: View {
    @Environment(AppState.self) private var appState
    @Binding var preferences: EPUBReaderPreferences
    var isLivePreview = false
    @State private var showsAdvancedTypography = false
    @State private var showsSavePresetPrompt = false
    @State private var showsResetConfirmation = false
    @State private var presetName = ""

    var body: some View {
        Group {
            if isLivePreview {
                Form { sections }
            } else {
                Form { sections.themedListRow() }
                    .themedScrollContent()
            }
        }
        .alert("Save Reader Preset", isPresented: $showsSavePresetPrompt) {
            TextField("Preset name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                appState.saveEPUBReaderPreset(
                    named: presetName, preferences: preferences, updatesDefaults: !isLivePreview
                )
                presetName = ""
            }
            .disabled(EPUBReaderSettings.normalizedPresetName(presetName).isEmpty)
        } message: {
            Text("Using an existing name replaces that preset.")
        }
        .confirmationDialog(
            "Reset EPUB Reader Settings?",
            isPresented: $showsResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to App Defaults", role: .destructive) {
                preferences = .appDefault
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(isLivePreview
                ? "This resets the preview to the app defaults. You can then choose where to save the changes."
                : "This resets the defaults for all EPUB books. Your saved presets are kept.")
        }
    }

    @ViewBuilder
    private var sections: some View {
        Section {
            if appState.epubReaderPresets.isEmpty {
                Text("Save the current reader settings to create your first preset.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appState.epubReaderPresets) { preset in
                    HStack(spacing: 8) {
                        Button {
                            preferences = preset.preferences
                        } label: {
                            HStack {
                                Text(preset.name)
                                    .lineLimit(1)
                                Spacer()
                                if preferences == preset.preferences {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Apply \(preset.name) preset")

                        Menu {
                            Button("Replace with Current Settings", systemImage: "arrow.triangle.2.circlepath") {
                                appState.saveEPUBReaderPreset(
                                    named: preset.name,
                                    preferences: preferences,
                                    replacing: preset.id,
                                    updatesDefaults: !isLivePreview
                                )
                            }
                            Button("Delete Preset", systemImage: "trash", role: .destructive) {
                                appState.deleteEPUBReaderPreset(id: preset.id)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityLabel("Actions for \(preset.name)")
                    }
                }
            }

            Button {
                presetName = ""
                showsSavePresetPrompt = true
            } label: {
                Label("Save Current Settings as Preset", systemImage: "plus.circle")
            }
            .accessibilityIdentifier("epub.preset.save")
        } header: {
            HStack(spacing: 0) {
                Text("Presets")
                ReaderSettingInfo(title: "presets", message: "Presets save all EPUB reader options. Turn on Reader Settings in iCloud Sync to share them across devices.")
            }
        }

        Section("Reading") {
            Picker("Mode", selection: $preferences.mode) {
                ForEach(EPUBReaderMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Theme", selection: $preferences.theme) {
                ForEach(EPUBTheme.allCases) { Text($0.title).tag($0) }
            }
            Picker("Font", selection: $preferences.fontFamily) {
                ForEach(EPUBFontFamily.allCases) { Text($0.title).tag($0) }
            }
        }
        ReaderGestureSettings(
            edgeTapPageTurns: $preferences.edgeTapPageTurns,
            doubleTapToAdvance: $preferences.doubleTapToAdvance,
            vertical: preferences.mode == .scrolling,
            hint: "In Vertical scroll mode, double-tap to move forward one page."
        )
        Section("iPad Layout") {
            ReaderSettingRow(
                title: "Two pages in landscape",
                message: "In paged mode, a wide iPad landscape window shows two pages side by side. Portrait and narrow windows show one page."
            ) { title in
                Toggle(title, isOn: $preferences.twoPageLandscape)
                    .accessibilityIdentifier("epub.twoPageLandscape")
            }
        }
        Section("Typography") {
            LabeledContent("Font size", value: "\(Int(preferences.fontSize)) pt")
                .accessibilityIdentifier("epub.fontSize.value")
            Slider(value: $preferences.fontSize, in: 13...32, step: 1)
                .accessibilityLabel("Font size")
                .accessibilityIdentifier("epub.fontSize")
            LabeledContent("Line height", value: preferences.lineHeight.formatted(.number.precision(.fractionLength(2))))
            Slider(value: $preferences.lineHeight, in: 1.1...2.1, step: 0.05)
                .accessibilityLabel("Line height")
                .accessibilityIdentifier("epub.lineHeight")
            LabeledContent("Margins", value: "\(Int(preferences.horizontalMargin)) pt")
            Slider(value: $preferences.horizontalMargin, in: 8...64, step: 2)
                .accessibilityLabel("Margins")
                .accessibilityIdentifier("epub.margins")
        }
        Section("Paragraphs") {
            Picker("Text alignment", selection: $preferences.textAlignment) {
                ForEach(EPUBTextAlignment.allCases) { Text($0.title).tag($0) }
            }
            Picker("Paragraph start", selection: $preferences.paragraphStyle) {
                ForEach(EPUBParagraphStyle.allCases) { Text($0.title).tag($0) }
            }
        }
        Section {
            DisclosureGroup("Advanced", isExpanded: $showsAdvancedTypography) {
                LabeledContent(
                    "Character spacing",
                    value: preferences.characterSpacing.formatted(.percent.precision(.fractionLength(0)))
                )
                Slider(value: $preferences.characterSpacing, in: -0.02...0.12, step: 0.01)
                    .accessibilityLabel("Character spacing")
                    .accessibilityIdentifier("epub.characterSpacing")
                LabeledContent(
                    "Word spacing",
                    value: preferences.wordSpacing.formatted(.percent.precision(.fractionLength(0)))
                )
                Slider(value: $preferences.wordSpacing, in: -0.05...0.3, step: 0.01)
                    .accessibilityLabel("Word spacing")
                    .accessibilityIdentifier("epub.wordSpacing")
            }
        }
        Section {
            HStack(spacing: 0) {
                Button("Reset to App Defaults", systemImage: "arrow.counterclockwise", role: .destructive) {
                    showsResetConfirmation = true
                }
                .accessibilityIdentifier("epub.settings.reset")
                .buttonStyle(.borderless)
                ReaderSettingInfo(title: "Reset to App Defaults", message: "Restores every EPUB reader option. Your saved presets are kept.")
            }
        }
    }
}
