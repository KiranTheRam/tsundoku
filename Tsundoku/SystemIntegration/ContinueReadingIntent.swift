import AppIntents
import Foundation

/// Opens the most recently read book at its saved position. Compiled into both
/// the app and the widget extension so the Control Center control can run it.
struct ContinueReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Reading"
    static let description = IntentDescription(
        "Open the book you read most recently at your saved page."
    )
    static let openAppWhenRun = true

    init() {}

    func perform() async throws -> some IntentResult {
        // With nothing to resume the intent still opens Tsundoku.
        if let request = ContinueReadingRoute.request(from: TsundokuSharedStore.loadSnapshot()) {
            TsundokuSharedStore.savePendingRoute(request)
            await SystemNavigationRouter.shared.submit(request)
        }
        return .result()
    }
}

enum ContinueReadingRoute {
    static func request(from snapshot: TsundokuSystemSnapshot) -> SystemNavigationRequest? {
        guard let item = snapshot.validatedForSystemUse.recentItems.first else { return nil }
        return .series(serverID: item.serverID, seriesID: item.seriesID, bookID: item.resumeBookID)
    }
}
