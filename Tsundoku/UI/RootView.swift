import SwiftUI
import UIKit

enum AppDestination: Hashable {
    case home, library, search, downloads, settings
}

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(SystemNavigationRouter.self) private var systemNavigation

    var body: some View {
        Group {
            if appState.profiles.isEmpty {
                NavigationStack { ConnectionView() }
            } else {
                TabShell()
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .fullScreenCover(item: presentedReaderBinding) { presentation in
            if presentation.book.contentKind == .epub {
                EPUBReaderScreen(
                    book: presentation.book,
                    seriesTitle: presentation.seriesTitle,
                    onClose: { appState.dismissReader() }
                )
            } else {
                ReaderScreen(
                    book: presentation.book,
                    seriesTitle: presentation.seriesTitle,
                    seriesReadingDirection: presentation.seriesReadingDirection,
                    seriesTags: presentation.seriesTags,
                    opensDownloadedPackage: presentation.opensDownloadedPackage,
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
            VStack(spacing: 8) {
                if let notice = appState.progress.syncNotice {
                    ProgressSyncToast(notice: notice)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let notice = appState.trackers.syncNotice {
                    TrackerSyncToast(notice: notice)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 8)
        }
        .animation(.snappy(duration: 0.3), value: appState.progress.syncNotice)
        .animation(.snappy(duration: 0.3), value: appState.trackers.syncNotice)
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
            // Scene transitions may tear down the cover temporarily. The
            // explicit Close action owns dismissal and its progress notice.
            set: { _ in }
        )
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
    @AppStorage(AppTabLayout.keepsTabBarExpandedKey) private var keepsTabBarExpanded = AppTabLayout.keepsExpandedByDefault

    private var usesPadTabLayout: Bool {
        AppTabLayout.usesPadTabLayout(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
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
                .modifier(TrackerResolutionProgressInset())
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Library", systemImage: "books.vertical", value: .library) {
                NavigationStack(path: $libraryPath) {
                    LibraryView(scope: $libraryScope)
                }
                .modifier(TrackerResolutionProgressInset())
                .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Downloads", systemImage: "arrow.down.circle", value: .downloads) {
                NavigationStack(path: $downloadsPath) { DownloadsView() }
                    .modifier(TrackerResolutionProgressInset())
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            .badge(appState.catalogServerIDs.reduce(0) { $0 + appState.downloads.activeCountByServer[$1, default: 0] })
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                NavigationStack(path: $settingsPath) { SettingsView() }
                    .modifier(TrackerResolutionProgressInset())
                    .environment(\.horizontalSizeClass, horizontalSizeClass)
            }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: AppTabLayout.searchRole(
                usesPadTabLayout: usesPadTabLayout, keepsExpanded: keepsTabBarExpanded
            )) {
                NavigationStack(path: $searchPath) {
                    SearchView(activationID: searchActivationID, requestedQuery: requestedSearchQuery)
                }
                .modifier(TrackerResolutionProgressInset())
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
        .tabBarMinimizeBehavior(AppTabLayout.minimizeBehavior(keepsExpanded: keepsTabBarExpanded))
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

enum AppTabLayout {
    /// Device-local preference: keep the tab bar full size while scrolling
    /// (and, on iPad, centered with Search inside it).
    static let keepsTabBarExpandedKey = "tabBar.keepsExpanded"

    static func usesPadTabLayout(userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        userInterfaceIdiom == .pad
    }

    /// iPad starts expanded and centered; iPhone starts with the system's
    /// shrinking bar.
    static func keepsExpandedByDefault(usesPadTabLayout: Bool) -> Bool {
        usesPadTabLayout
    }

    static var keepsExpandedByDefault: Bool {
        keepsExpandedByDefault(usesPadTabLayout: usesPadTabLayout(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom))
    }

    /// The bar shrinks on scroll unless the reader asked for it to stay
    /// expanded.
    static func minimizeBehavior(keepsExpanded: Bool) -> TabBarMinimizeBehavior {
        keepsExpanded ? .never : .onScrollDown
    }

    /// An expanded iPad bar keeps Search inside it, after Settings, which
    /// also centers the bar. With the search role UIKit left-aligns the tabs
    /// and floats Search at the far right, as iPhone always does.
    static func searchRole(usesPadTabLayout: Bool, keepsExpanded: Bool) -> TabRole? {
        usesPadTabLayout && keepsExpanded ? nil : .search
    }

    static func tabBarHorizontalSizeClass(
        contentHorizontalSizeClass: UserInterfaceSizeClass?,
        usesPadTabLayout: Bool
    ) -> UserInterfaceSizeClass? {
        usesPadTabLayout ? .compact : contentHorizontalSizeClass
    }
}
