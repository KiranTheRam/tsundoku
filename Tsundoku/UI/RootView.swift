import SwiftUI
import UIKit

enum AppDestination: String, CaseIterable, Identifiable, Codable {
    case home, library, search, downloads, settings
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house"
        case .library: "books.vertical"
        case .search: "magnifyingglass"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
        }
    }

}

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(SystemNavigationRouter.self) private var systemNavigation

    var body: some View {
        Group {
            if appState.profiles.isEmpty {
                NavigationStack { ConnectionView() }
            } else {
                AdaptiveAppShell()
            }
        }
        .fullScreenCover(item: presentedReaderBinding) { presentation in
            if presentation.book.contentKind == .epub {
                EPUBReaderScreen(
                    book: presentation.book,
                    seriesTitle: presentation.seriesTitle,
                    onBookChange: { book in
                        appState.updatePresentedReaderBook(book, presentationID: presentation.id)
                    },
                    onClose: { appState.dismissReader() }
                )
            } else {
                ReaderScreen(
                    book: presentation.book,
                    seriesTitle: presentation.seriesTitle,
                    seriesReadingDirection: presentation.seriesReadingDirection,
                    seriesTags: presentation.seriesTags,
                    opensDownloadedPackage: presentation.opensDownloadedPackage,
                    onBookChange: { book in
                        appState.updatePresentedReaderBook(book, presentationID: presentation.id)
                    },
                    onClose: { appState.dismissReader() }
                )
            }
        }
        .alert("Connection problem", isPresented: Binding(
            get: { appState.startupError != nil },
            set: { if !$0 { appState.startupError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(appState.startupError ?? "Unknown error")
        }
        .alert("Couldn't open item", isPresented: Binding(
            get: { systemNavigation.errorMessage != nil },
            set: { if !$0 { systemNavigation.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(systemNavigation.errorMessage ?? "Unknown error")
        }
        .overlay(alignment: .top) {
            if let notice = appState.progress.syncNotice {
                ProgressSyncToast(notice: notice)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: appState.progress.syncNotice)
        .sensoryFeedback(trigger: appState.progress.syncNotice) { _, notice in
            guard let notice,
                  let feedback = ManualSyncFeedback.forNotice(operation: notice.operation, state: notice.state) else { return nil }
            return feedback == .success ? .success : .error
        }
        .sensoryFeedback(.success, trigger: appState.downloads.completedDownloadEventCount) { old, new in
            new > old
        }
    }

    private var presentedReaderBinding: Binding<ReaderPresentation?> {
        Binding(
            get: { appState.presentedReader },
            set: { proposed in
                // A reader closes only through its explicit close action. Keep
                // the durable session if the presentation system tears down a
                // cover while the scene moves through the app switcher.
                guard proposed != nil else { return }
            }
        )
    }
}

private struct AdaptiveAppShell: View {
    var body: some View {
        TabShell()
    }
}

private struct TabShell: View {
    @Environment(AppState.self) private var appState
    @Environment(SystemNavigationRouter.self) private var systemNavigation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selection: AppDestination = .home
    @State private var libraryScope: LibraryCatalogScope = .series
    @State private var homePath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var downloadsPath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    @State private var searchActivationID = 0
    @State private var requestedSearchQuery: String?

    private var usesPadTabLayout: Bool {
        AppTabLayout.usesPadTabLayout(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
    }

    private var showsLibraryScopeAccessory: Bool {
        AppTabLayout.showsLibraryScopeAccessory(
            selection: selection,
            libraryPathIsEmpty: libraryPath.isEmpty,
            usesPadTabLayout: usesPadTabLayout
        )
    }

    var body: some View {
        TabView(selection: directSelection) {
            Tab("Home", systemImage: "house", value: .home) {
                NavigationStack(path: $homePath) {
                    HomeView()
                        .navigationDestination(for: SeriesLaunchRequest.self) { launch in
                            SeriesDetailView(
                                series: launch.series,
                                preferredBookID: launch.preferredBookID,
                                resumesReading: launch.resumesReading
                            )
                            .id(launch.id)
                        }
                }
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Library", systemImage: "books.vertical", value: .library) {
                NavigationStack(path: $libraryPath) {
                    LibraryView(
                        scope: $libraryScope,
                        showsCatalogPicker: !usesPadTabLayout
                    )
                }
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                NavigationStack(path: $searchPath) {
                    SearchView(activationID: searchActivationID, requestedQuery: requestedSearchQuery)
                }
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Downloads", systemImage: "arrow.down.circle", value: .downloads) {
                NavigationStack(path: $downloadsPath) { DownloadsView() }
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            .badge(appState.downloads.activeCount)
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                NavigationStack(path: $settingsPath) { SettingsView() }
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
        }
        .environment(
            \.horizontalSizeClass,
            AppTabLayout.tabBarHorizontalSizeClass(
                contentHorizontalSizeClass: horizontalSizeClass,
                usesPadTabLayout: usesPadTabLayout
            )
        )
        .tabViewStyle(.tabBarOnly)
        .tint(appState.appAppearanceSettings.theme.accent(for: selection, colorScheme: colorScheme))
        .tabBarMinimizeBehavior(usesPadTabLayout ? .never : .onScrollDown)
        .libraryScopeBottomAccessory(
            isEnabled: showsLibraryScopeAccessory,
            scope: $libraryScope
        )
        .task(id: systemNavigation.pendingRequest?.id) {
            await handleSystemNavigation()
        }
    }

    private var directSelection: Binding<AppDestination> {
        Binding(
            get: { selection },
            set: { destination in
                resetPath(for: destination)
                selection = destination
            }
        )
    }

    private func resetPath(for destination: AppDestination) {
        switch destination {
        case .home: homePath = NavigationPath()
        case .library: libraryPath = NavigationPath()
        case .search: searchPath = NavigationPath()
        case .downloads: downloadsPath = NavigationPath()
        case .settings: settingsPath = NavigationPath()
        }
    }

    @MainActor
    private func handleSystemNavigation() async {
        guard let request = systemNavigation.pendingRequest else { return }
        do {
            switch request.kind {
            case .search:
                searchPath = NavigationPath()
                requestedSearchQuery = request.query ?? ""
                searchActivationID &+= 1
                selection = .search
            case .series:
                let launch = try await appState.resolveSeriesLaunch(request)
                homePath = NavigationPath()
                homePath.append(launch)
                selection = .home
            }
            systemNavigation.complete(request)
        } catch {
            systemNavigation.errorMessage = error.localizedDescription
            systemNavigation.complete(request)
        }
    }
}

private extension View {
    @ViewBuilder
    func libraryScopeBottomAccessory(
        isEnabled: Bool,
        scope: Binding<LibraryCatalogScope>
    ) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isEnabled) {
                LibraryScopeAccessory(scope: scope)
            }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                if isEnabled {
                    LibraryScopeAccessory(scope: scope)
                        .background(.bar)
                }
            }
        }
    }
}

private struct LibraryScopeAccessory: View {
    @Binding var scope: LibraryCatalogScope

    var body: some View {
        Picker("Catalog", selection: $scope) {
            ForEach(LibraryCatalogScope.allCases) { catalogScope in
                Text(catalogScope.title).tag(catalogScope)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 420)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityIdentifier("library.scopePicker")
    }
}

enum AppTabLayout {
    static func usesPadTabLayout(userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        userInterfaceIdiom == .pad
    }

    static func showsLibraryScopeAccessory(
        selection: AppDestination,
        libraryPathIsEmpty: Bool,
        usesPadTabLayout: Bool
    ) -> Bool {
        usesPadTabLayout && selection == .library && libraryPathIsEmpty
    }

    static func tabBarHorizontalSizeClass(
        contentHorizontalSizeClass: UserInterfaceSizeClass?,
        usesPadTabLayout: Bool
    ) -> UserInterfaceSizeClass? {
        usesPadTabLayout ? .compact : contentHorizontalSizeClass
    }
}
