import SwiftData
import SwiftUI

@main
struct TsundokuApp: App {
    private let container: ModelContainer
    @State private var appState: AppState
    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            let container = try AppModelContainer.make()
            self.container = container
            _appState = State(initialValue: AppState(modelContainer: container))
        } catch {
            fatalError("Unable to initialize the data store: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            AppThemeRoot {
                RootView()
            }
                .environment(appState)
                .environment(appState.progress)
                .environment(appState.downloads)
                .environment(SystemNavigationRouter.shared)
                .modelContainer(container)
                .onOpenURL { url in
                    if url == TsundokuSharedStore.widgetRefreshURL {
                        appState.refreshSystemIntegrationSnapshot()
                        return
                    }
                    guard let request = SystemNavigationRequest(url: url) else { return }
                    TsundokuSharedStore.savePendingRoute(request)
                    SystemNavigationRouter.shared.submit(request)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        appState.refreshSystemIntegrationSnapshot()
                        appState.refreshAppAppearanceSettings()
                        appState.refreshEPUBReaderSettings()
                        SystemNavigationRouter.shared.consumeStoredRequest()
                        appState.beginSetupReconciliation()
                        if let client = appState.activeClient {
                            appState.progress.resumeAfterBackground(client: client)
                        }
                        Task { await appState.trackers.verifyHealthOnForeground() }
                    case .background:
                        appState.pauseSetupReconciliation()
                        if let client = appState.activeClient {
                            appState.progress.beginBackgroundFlush(client: client)
                        }
                        // Flush coalesced reader, widget, and cross-device
                        // state while the progress flush holds background time.
                        appState.refreshSystemIntegrationSnapshot()
                        appState.flushEPUBReaderSettingsMirror()
                        appState.flushHomeStateMirror()
                        appState.flushReadingStatisticsMirror()
                    case .inactive:
                        break
                    @unknown default:
                        break
                    }
                }
        }
        .backgroundTask(.urlSession(BackgroundDownloadCoordinator.sessionIdentifier)) {
            await BackgroundDownloadCoordinator.shared.handleBackgroundEvents()
        }
    }
}
