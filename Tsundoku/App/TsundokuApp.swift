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
                .onReceive(NotificationCenter.default
                    .publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)
                    .receive(on: RunLoop.main)) { notification in
                        appState.readerSettingsCloudDidChange(notification)
                    }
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
                        appState.scheduleSystemIntegrationSnapshot(delay: .zero)
                        appState.refreshAppAppearanceSettings()
                        appState.resumeReaderSettingsSync()
                        SystemNavigationRouter.shared.consumeStoredRequest()
                        appState.beginSetupReconciliation()
                        for client in appState.catalogClients {
                            appState.progress.resumeAfterBackground(client: client)
                        }
                        Task { await appState.trackers.verifyHealthOnForeground() }
                    case .background:
                        appState.pauseSetupReconciliation()
                        for client in appState.catalogClients {
                            appState.progress.beginBackgroundFlush(client: client)
                        }
                        // Flush coalesced reader, widget, and cross-device
                        // state while the progress flush holds background time.
                        appState.refreshSystemIntegrationSnapshot()
                        appState.refreshReaderSettings()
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
