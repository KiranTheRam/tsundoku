import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct DeviceResetTests {
    @MainActor
    @Test func deviceResetDeletesLocalCatalogButPreservesCloudSetup() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let serverID = ServerID()
        let profile = ServerProfile(
            id: serverID,
            name: "Synced server",
            baseURL: URL(string: "https://example.com")!,
            userID: "reader",
            username: "reader@example.com",
            isActive: true,
            kind: .komga
        )
        let series = Series(
            key: SeriesKey(serverID: serverID, remoteID: "series"),
            libraryID: "library",
            title: "Cached series",
            summary: "",
            status: "",
            readingDirection: "LEFT_TO_RIGHT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: nil
        )
        container.mainContext.insert(ServerProfileRecord(profile: profile))
        container.mainContext.insert(CachedSeriesRecord(series: series))
        try container.mainContext.save()

        try DeviceResetPolicy.deleteLocalRecords(in: container.mainContext)
        try container.mainContext.save()

        #expect(try container.mainContext.fetchCount(FetchDescriptor<CachedSeriesRecord>()) == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ServerProfileRecord>()) == 1)
    }
}
