import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@MainActor
struct TrackerBackgroundWorkTests {
    @Test func backgroundProjectionUsesSavedScopeAndRetainsOtherTrackerContext() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let local = series(ServerID(), "one"), foreign = series(ServerID(), "other")
        for value in [local, foreign] {
            container.mainContext.insert(CachedSeriesRecord(series: value))
            container.mainContext.insert(TrackerMatchRecord(series: value, service: .aniList,
                identity: .init(series: value), outcome: .ambiguous))
        }
        container.mainContext.insert(TrackerMatchRecord(series: local, service: .myAnimeList,
            identity: .init(series: local), outcome: .ignored))
        try container.mainContext.save()
        let snapshot = try await TrackerAttentionLoader.load(container: container,
            serverID: local.key.serverID.description, updates: [])
        #expect(snapshot.hasMatches)
        #expect(snapshot.groups.map(\.seriesID) == ["one"])
        #expect(snapshot.groups.first?.series == local)
        #expect(snapshot.groups.first?.category(for: .myAnimeList) == .ignored)
        let empty = try await TrackerAttentionLoader.load(container: container, serverID: nil, updates: [])
        #expect(empty.groups.isEmpty && !empty.hasMatches)
    }

    @Test func projectionRejectsAnOldServerResultAndCoalescesRequests() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let gate = BackgroundWorkGate()
        let store = TrackerAttentionStore(container: container) { _, serverID, _ in
            if serverID == "first" { await gate.enter() }
            return .init(groups: [.init(id: serverID!, serverID: serverID!, seriesID: "one",
                title: serverID!, series: nil, services: [])])
        }
        let old = Task { await store.refresh(serverID: "first", updates: []) }
        await gate.waitUntilStarted()
        let next = Task { await store.refresh(serverID: "second", updates: []) }
        // Wait until the second request has changed the store's generation.
        await Task.yield()
        await gate.open()
        await old.value
        await next.value
        #expect(store.snapshot.groups.map(\.serverID) == ["second"])
        #expect(store.hasLoaded && store.errorMessage == nil)
    }

    @Test func mirrorEncodesOffMainAndWritesNewSnapshotsAfterOldOnes() async throws {
        let mirror = TrackerLinkMirror(), credentials = GatedMirrorCredentials()
        let first = Task { try await mirror.save(Probe(name: "first"), revision: 1, credentials: credentials) }
        await credentials.gate.waitUntilStarted()
        let second = Task { try await mirror.save(Probe(name: "second"), revision: 2, credentials: credentials) }
        await credentials.gate.open()
        try await first.value
        try await second.value
        let values = await credentials.values
        #expect(values.count == 2)
        let last = try #require(values.last)
        let object = try #require(JSONSerialization.jsonObject(with: Data(last.utf8)) as? [String: Any])
        #expect(object["name"] as? String == "second")
        #expect(object["encodedOnMain"] as? Bool == false)
    }

    @Test func olderMirrorRequestCannotReplaceAlreadyAcceptedNewerDecision() async throws {
        let mirror = TrackerLinkMirror(), credentials = GatedMirrorCredentials()
        let newest = Task { try await mirror.save(Probe(name: "newest"), revision: 2, credentials: credentials) }
        await credentials.gate.waitUntilStarted()
        try await mirror.save(Probe(name: "obsolete"), revision: 1, credentials: credentials)
        await credentials.gate.open()
        try await newest.value
        #expect(await credentials.values.count == 1)
    }

    private func series(_ server: ServerID, _ id: String) -> Series {
        .init(key: .init(serverID: server, remoteID: id), libraryID: "library", title: id,
            summary: "", status: "ongoing", readingDirection: "LEFT_TO_RIGHT", genres: [], tags: [],
            booksCount: 0, booksReadCount: 0, booksInProgressCount: 0, lastModified: nil, libraryContentType: .manga)
    }
}

private struct Probe: Encodable, Sendable {
    let name: String
    enum CodingKeys: CodingKey { case name, encodedOnMain }
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(Thread.isMainThread, forKey: .encodedOnMain)
    }
}

private actor GatedMirrorCredentials: TrackerCredentialStoring {
    let gate = BackgroundWorkGate()
    var values: [String] = []
    func trackerValue(kind: TrackerCredentialKind, account: String) -> String? { values.last }
    func saveTrackerValue(_ value: String, kind: TrackerCredentialKind, account: String, synchronizable: Bool) async throws {
        if values.isEmpty { await gate.enter() }
        values.append(value)
    }
    func deleteTrackerValue(kind: TrackerCredentialKind, account: String) {}
}

private actor BackgroundWorkGate {
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var continuation: CheckedContinuation<Void, Never>?
    func enter() async {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func open() { continuation?.resume(); continuation = nil }
}
