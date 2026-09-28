import Foundation
import Testing
@testable import Tsundoku

struct ContinueReadingControlTests {
    @Test("The control resumes the most recent valid book")
    func controlRoutesToMostRecentBook() throws {
        let serverID = UUID().uuidString
        let snapshot = TsundokuSystemSnapshot(
            series: [],
            recentItems: [
                item(serverID: "preview", seriesID: "series", bookID: "book"),
                item(serverID: serverID, seriesID: "286", bookID: "2350"),
                item(serverID: serverID, seriesID: "12", bookID: "40")
            ],
            statistics: .zero,
            generatedAt: .now
        )

        let request = try #require(ContinueReadingRoute.request(from: snapshot))

        #expect(request.kind == .series)
        #expect(request.serverID == serverID)
        #expect(request.seriesID == "286")
        #expect(request.bookID == "2350")
        #expect(request.hasValidPayload)
    }

    @Test("With nothing to resume the control only opens the app")
    func emptySnapshotHasNoRoute() {
        #expect(ContinueReadingRoute.request(from: .empty) == nil)
    }

    private func item(serverID: String, seriesID: String, bookID: String) -> SystemResumeItem {
        SystemResumeItem(
            serverID: serverID,
            seriesID: seriesID,
            bookID: bookID,
            seriesTitle: "Series",
            bookTitle: "Volume",
            page: 3,
            pageCount: 20,
            readAt: .now
        )
    }
}
