import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@MainActor
struct ManualProgressRetryTests {
    @Test func parsesServerRetryAfterWithoutTreatingMissingHeadersAsImmediate() {
        let now = Date(timeIntervalSince1970: 100)
        #expect(ContentServerRateLimitError.retryDate(header: "30", now: now).timeIntervalSince1970 == 130)
        #expect(ContentServerRateLimitError.retryDate(header: "0", now: now).timeIntervalSince1970 == 101)
        #expect(ContentServerRateLimitError.retryDate(header: "Thu, 01 Jan 1970 00:02:00 GMT", now: now).timeIntervalSince1970 == 120)
        for header in [nil, "invalid", "-1", "inf"] as [String?] {
            #expect(ContentServerRateLimitError.retryDate(header: header, now: now).timeIntervalSince1970 == 160)
        }
    }

    @Test func retriesSequentiallyWithPausesAndReportsPartialFailure() async throws {
        let pause = RetryPauseCounter()
        let fixture = try fixture(mode: .partialFailure, pause: { await pause.countPause() })
        let other = ReadingCheckpoint(book: BookKey(serverID: ServerID(), remoteID: "other"), zeroBasedPage: 2,
                                      pageCount: 20, completed: false, observedAt: .now)
        fixture.coordinator.recordOffline(other)
        await fixture.coordinator.retryAllManually(client: fixture.client)
        #expect(await pause.count == 2)
        #expect(fixture.probe.gets == ["1", "2", "3"])
        #expect(fixture.coordinator.manualRetryActivity == nil)
        #expect(fixture.coordinator.manualRetryResult?.cleared == 2)
        #expect(fixture.coordinator.manualRetryResult?.remaining == 1)
        #expect(fixture.coordinator.pendingCheckpoint(for: other.book) == other)
        #expect(fixture.coordinator.pendingCheckpoint(for: fixture.books[0].key) != nil)
    }

    @Test func rateLimitStopsBatchAndSurvivesAnotherCoordinatorAndNewReading() async throws {
        let fixture = try fixture(mode: .rateLimited, pause: {})
        await fixture.coordinator.retryAllManually(client: fixture.client)
        #expect(fixture.probe.gets.count == 1)
        let until = try #require(fixture.coordinator.manualRetryResult?.pausedUntil)
        #expect(until > Date().addingTimeInterval(25))
        #expect(fixture.coordinator.manualRetryResult?.remaining == 3)
        let records = try fixture.container.mainContext.fetch(FetchDescriptor<PendingProgressRecord>())
        #expect(records.allSatisfy { $0.rateLimitedUntil == until && $0.nextAttemptAt >= until })
        #expect(records.map(\.attempts).reduce(0, +) == 1)
        await fixture.coordinator.retryAllManually(client: fixture.client)
        #expect(fixture.probe.gets.count == 1)
        let reopened = ProgressCoordinator(modelContainer: fixture.container, manualRetryPause: {})
        let newer = ReadingCheckpoint(book: fixture.books[1], zeroBasedPage: 6)
        reopened.recordOffline(newer)
        #expect(reopened.pendingCheckpoint(for: newer.book)?.page == 7)
        #expect(reopened.rateLimitUntil(for: fixture.client.profile.id) == until)
        await reopened.retryAllManually(client: fixture.client)
        #expect(fixture.probe.gets.count == 1)
    }

    @Test func repeatedActionIsSingleFlightAndWaitingUsesNewestCheckpoint() async throws {
        let gate = RetryPauseGate()
        let fixture = try fixture(mode: .success, pause: { await gate.pause() }, count: 2)
        let batch = Task { await fixture.coordinator.retryAllManually(client: fixture.client) }
        await gate.waitUntilPaused()
        #expect(fixture.coordinator.manualRetryActivity?.processed == 1)
        await fixture.coordinator.retryAllManually(client: fixture.client)
        #expect(fixture.probe.gets == ["1"])
        fixture.coordinator.recordOffline(ReadingCheckpoint(book: fixture.books[1], zeroBasedPage: 6))
        await gate.resume()
        await batch.value
        #expect(fixture.probe.gets == ["1", "2"])
        #expect(fixture.probe.writtenPages.last == 6)
        #expect(fixture.coordinator.manualRetryResult?.cleared == 2)
    }

    @Test func deviceResetStopsOldBatchWithoutTouchingNewReading() async throws {
        let gate = RetryPauseGate()
        let fixture = try fixture(mode: .success, pause: { await gate.pause() }, count: 2)
        let batch = Task { await fixture.coordinator.retryAllManually(client: fixture.client) }
        await gate.waitUntilPaused()
        fixture.coordinator.prepareForDeviceReset()
        fixture.coordinator.recordOffline(ReadingCheckpoint(book: fixture.books[1], zeroBasedPage: 6))
        await gate.resume()
        await batch.value
        #expect(fixture.probe.gets == ["1"])
        #expect(fixture.coordinator.manualRetryActivity == nil)
        #expect(fixture.coordinator.manualRetryResult == nil)
        #expect(fixture.coordinator.pendingCheckpoint(for: fixture.books[1].key)?.page == 7)
    }

    @Test func backgroundFlushWaitsForAnEarlierWriteAndSendsTheLatestCheckpointSilently() async throws {
        let gate = RetryPauseGate()
        let fixture = try fixture(mode: .success, pause: {}, count: 1)
        let book = fixture.books[0]
        fixture.coordinator.onAcknowledged = { checkpoint in
            if checkpoint.page == 3 { await gate.pause() }
        }
        let earlierFlush = Task { await fixture.coordinator.retryPending(client: fixture.client) }
        await gate.waitUntilPaused()
        let latest = ReadingCheckpoint(book: book, zeroBasedPage: 6)
        fixture.coordinator.record(latest, client: fixture.client)
        #expect(fixture.coordinator.savedCheckpoint(for: book.key) == latest)

        let backgroundFlush = Task { await fixture.coordinator.flushAllImmediately(client: fixture.client) }
        try? await Task.sleep(for: .milliseconds(50))
        await gate.resume()
        await backgroundFlush.value
        await earlierFlush.value

        #expect(fixture.probe.writtenPages == [2, 6])
        #expect(fixture.coordinator.pendingCheckpoint(for: book.key) == nil)
        #expect(fixture.coordinator.syncNotice == nil)
    }

    @Test func closingOnAnAcknowledgedPageStillConfirmsTheNewQueueEntry() async throws {
        let gate = RetryPauseGate()
        let fixture = try fixture(mode: .success, pause: {}, count: 1)
        let book = fixture.books[0]
        fixture.coordinator.onAcknowledged = { _ in await gate.pause() }
        let earlier = Task { await fixture.coordinator.retryPending(client: fixture.client) }
        await gate.waitUntilPaused()
        #expect(fixture.coordinator.pendingCheckpoint(for: book.key) == nil)
        fixture.coordinator.onAcknowledged = nil
        fixture.coordinator.saveReaderCheckpoint(
            ReadingCheckpoint(book: book, zeroBasedPage: 2), client: fixture.client, event: .readerExit
        )
        let closing = Task { await fixture.coordinator.flushAllImmediately(client: fixture.client) }
        try? await Task.sleep(for: .milliseconds(50))
        await gate.resume()
        await earlier.value
        await closing.value

        #expect(fixture.probe.gets == ["1", "1"])
        #expect(fixture.coordinator.pendingCheckpoint(for: book.key) == nil)
        #expect(fixture.coordinator.syncNotice?.state == .succeeded)
    }

    @Test(arguments: [false, true])
    func closeConfirmsLocalPersistenceWhenProviderCannotSync(coolingDown: Bool) async throws {
        let fixture = try fixture(mode: coolingDown ? .rateLimited : .partialFailure, pause: {}, count: 1)
        let book = fixture.books[0]
        if coolingDown {
            await fixture.coordinator.retryAllManually(client: fixture.client)
            #expect(fixture.coordinator.rateLimitUntil(for: book.key.serverID) != nil)
        }
        fixture.coordinator.finishReaderCheckpoint(book: book, page: 3, client: fixture.client, event: .readerExit)
        await fixture.coordinator.flushAllImmediately(client: fixture.client)
        #expect(fixture.coordinator.syncNotice?.state == .savedOnDevice)
        #expect(fixture.coordinator.pendingCheckpoint(for: book.key)?.page == 3)
        #expect(fixture.probe.gets == ["1"])
        #expect(fixture.probe.writtenPages.isEmpty)
    }

    @Test func kavitaPropagatesRateLimitWithoutAutomaticTransportRetries() async throws {
        let host = "\(UUID().uuidString.lowercased()).example.invalid"
        let probe = RetryHTTPProbe(mode: .rateLimited)
        RetryHTTPProtocol.register(probe, host: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RetryHTTPProtocol.self]
        let profile = ServerProfile(id: ServerID(), name: "Kavita", baseURL: URL(string: "https://\(host)")!,
                                    userID: "1", username: "fixture", isActive: true, kind: .kavita)
        let client = KavitaClient(profile: profile, authKey: "fixture", deviceID: "fixture", session: URLSession(configuration: configuration))
        do { _ = try await client.version(); Issue.record("Expected 429") }
        catch let error as ContentServerRateLimitError {
            #expect(error.providerName == "Kavita")
            #expect(probe.requests == 1)
        }
    }

    private func fixture(mode: RetryHTTPProbe.Mode, pause: @escaping @Sendable () async throws -> Void,
                         count: Int = 3) throws -> RetryFixture {
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container, manualRetryPause: pause)
        let host = "\(UUID().uuidString.lowercased()).example.invalid"
        let probe = RetryHTTPProbe(mode: mode)
        RetryHTTPProtocol.register(probe, host: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RetryHTTPProtocol.self]
        let profile = ServerProfile(id: ServerID(), name: "Kavita", baseURL: URL(string: "https://\(host)")!,
                                    userID: "1", username: "fixture", isActive: true)
        let client = ServerClient(kavita: KavitaClient(profile: profile, authKey: "fixture", deviceID: "fixture",
                                                  session: URLSession(configuration: configuration)), profile: profile)
        let books = (1...count).map { number in
            Book(key: .init(serverID: profile.id, remoteID: String(number)),
                 seriesKey: .init(serverID: profile.id, remoteID: "1"), title: "Volume \(number)",
                 number: String(number), numberSort: Double(number), sizeBytes: 0, fileHash: "fixture",
                 mediaType: "image/jpeg", pageCount: 20, readPage: nil, completed: false,
                 readProgressModifiedAt: nil, lastModified: nil,
                 remoteContext: .init(seriesID: "1", volumeID: "1", libraryID: "1", chapterID: String(number)))
        }
        for book in books {
            container.mainContext.insert(CachedBookRecord(book: book))
            coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 2))
        }
        return .init(container: container, coordinator: coordinator, client: client, books: books, probe: probe)
    }
}

private struct RetryFixture {
    let container: ModelContainer
    let coordinator: ProgressCoordinator
    let client: ServerClient
    let books: [Book]
    let probe: RetryHTTPProbe
}

private actor RetryPauseCounter {
    var count = 0
    func countPause() { count += 1 }
}

private actor RetryPauseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?
    func pause() async {
        await withCheckedContinuation {
            continuation = $0
            observer?.resume(); observer = nil
        }
    }
    func waitUntilPaused() async {
        if continuation != nil { return }
        await withCheckedContinuation { observer = $0 }
    }
    func resume() { continuation?.resume(); continuation = nil }
}

private final class RetryHTTPProbe: @unchecked Sendable {
    enum Mode { case success, partialFailure, rateLimited }
    let mode: Mode
    private let lock = NSLock()
    private var captured: [URLRequest] = []
    init(mode: Mode) { self.mode = mode }
    var requests: Int { lock.withLock { captured.count } }
    var gets: [String] { lock.withLock { captured.compactMap { request in
            guard request.url?.lastPathComponent == "get-progress", let url = request.url else { return nil }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "chapterId" }?.value
        } } }
    var writtenPages: [Int] {
        lock.withLock {
            captured.filter { $0.httpMethod == "POST" }.compactMap {
                guard let data = $0.httpBody, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                return json["pageNum"] as? Int
            }
        }
    }
    func response(_ request: URLRequest) -> (Int, Data, [String: String]) {
        var capturedRequest = request
        if capturedRequest.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1_024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            stream.close()
            capturedRequest.httpBody = data
        }
        lock.withLock { captured.append(capturedRequest) }
        if mode == .rateLimited { return (429, Data(), ["Retry-After": "30"]) }
        let url = request.url!
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "chapterId" }?.value
        if mode == .partialFailure && id == "1" { return (403, Data(), [:]) }
        if url.lastPathComponent == "chapter-info" {
            return (200, Data(#"{"volumeId":1,"seriesFormat":1,"seriesId":1,"libraryId":1,"libraryType":0,"pages":20}"#.utf8), [:])
        }
        if url.lastPathComponent == "get-progress" {
            return (200, Data(#"{"volumeId":1,"chapterId":1,"seriesId":1,"libraryId":1,"pageNum":0}"#.utf8), [:])
        }
        return (204, Data(), [:])
    }
}

private final class RetryHTTPProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var probes: [String: RetryHTTPProbe] = [:]
    static func register(_ probe: RetryHTTPProbe, host: String) { lock.withLock { probes[host] = probe } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let probe = Self.lock.withLock({ Self.probes[request.url?.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let (status, data, headers) = probe.response(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
