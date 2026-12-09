import Foundation
import SwiftData
import XCTest
@testable import Tsundoku

final class TrackerClientPayloadTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TrackerMockURLProtocol.requests = []
        TrackerMockURLProtocol.requestBodies = []
        TrackerMockURLProtocol.responseProvider = { request in
            if request.url?.host == "graphql.anilist.co" {
                return (200, Data(#"{"data":{"SaveMediaListEntry":{"mediaId":42,"progress":18,"progressVolumes":2,"status":"CURRENT","updatedAt":1}}}"#.utf8))
            }
            return (200, Data(#"{"status":"reading","num_chapters_read":18,"num_volumes_read":2,"updated_at":"2026-09-30T12:00:00+00:00"}"#.utf8))
        }
    }

    func testAniListSendsChapterAndVolumeProgress() async throws {
        let client = AniListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: 2, status: .current)
        )

        let request = try XCTUnwrap(TrackerMockURLProtocol.requests.first)
        XCTAssertEqual(request.url?.host, "graphql.anilist.co")
        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try XCTUnwrap(object["variables"] as? [String: Any])
        XCTAssertEqual(variables["mediaId"] as? Int, 42)
        XCTAssertEqual(variables["progress"] as? Int, 18)
        XCTAssertEqual(variables["progressVolumes"] as? Int, 2)
        XCTAssertEqual(variables["status"] as? String, "CURRENT")
    }

    func testAniListEntryIsScopedToAuthenticatedAccount() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Media":{"mediaListEntry":{"mediaId":42,"progress":18,"progressVolumes":2,"status":"CURRENT","updatedAt":1}}}}"#.utf8))
        }
        let result = try await AniListClient(token: "test-token", session: makeSession()).entry(mediaID: 42)
        guard case .entry(let entry) = result else { return XCTFail("Expected the user's list entry") }
        XCTAssertEqual(entry.chapterProgress, 18)
        XCTAssertEqual(entry.volumeProgress, 2)
        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try XCTUnwrap(object["query"] as? String)
        XCTAssertTrue(query.contains("Media(id: $mediaId, type: MANGA)"))
        XCTAssertTrue(query.contains("mediaListEntry"))
        XCTAssertFalse(query.contains("MediaList(mediaId:"))
    }

    func testAniListScopedEntryDistinguishesMissingListEntryFromInvalidMedia() async throws {
        let client = AniListClient(token: "test-token", session: makeSession())
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Media":{"mediaListEntry":null}}}"#.utf8))
        }
        let missing = try await client.entry(mediaID: 42)
        guard case .missing = missing else { return XCTFail("Expected no entry for this account") }
        for payload in [
            #"{"data":{"Media":null}}"#,
            #"{"data":{"Media":{"mediaListEntry":{"mediaId":7,"progress":18,"status":"CURRENT"}}}}"#
        ] {
            TrackerMockURLProtocol.responseProvider = { _ in (200, Data(payload.utf8)) }
            await XCTAssertThrowsErrorAsync { _ = try await client.entry(mediaID: 42) }
        }
    }

    func testAniListExactMediaLookupReadsTotalsWithoutListMutation() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Media":{"id":42,"chapters":18,"volumes":3,"title":{"userPreferred":"Primary"}}}}"#.utf8))
        }
        let result = try await AniListClient(token: "test-token", session: makeSession()).media(mediaID: 42)
        let media = try XCTUnwrap(result)
        XCTAssertEqual(media.id, 42)
        XCTAssertEqual(media.chapterCount, 18)
        XCTAssertEqual(media.volumeCount, 3)
        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try XCTUnwrap(object["query"] as? String)
        XCTAssertTrue(query.hasPrefix("query"))
        XCTAssertFalse(query.contains("MediaList"))
        XCTAssertEqual((object["variables"] as? [String: Int])?["id"], 42)
    }

    func testMALExactMediaLookupReadsTotalsWithoutListMutation() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"id":42,"title":"Primary","num_chapters":18,"num_volumes":3}"#.utf8))
        }
        let result = try await MyAnimeListClient(token: "test-token", session: makeSession()).media(mediaID: 42)
        let media = try XCTUnwrap(result)
        XCTAssertEqual(media.chapterCount, 18)
        XCTAssertEqual(media.volumeCount, 3)
        let request = try XCTUnwrap(TrackerMockURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/v2/manga/42")
        XCTAssertFalse(request.url?.query?.contains("my_list_status") == true)
    }

    func testExactMediaLookupsRejectOtherIdentityAndPreserveUnknownTotals() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Media":{"id":7,"title":{"userPreferred":"Other"}}}}"#.utf8))
        }
        await XCTAssertThrowsErrorAsync {
            _ = try await AniListClient(token: "test-token", session: self.makeSession()).media(mediaID: 42)
        }
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"id":7,"title":"Other","num_chapters":0,"num_volumes":0}"#.utf8))
        }
        await XCTAssertThrowsErrorAsync {
            _ = try await MyAnimeListClient(token: "test-token", session: self.makeSession()).media(mediaID: 42)
        }
        let result = try await MyAnimeListClient(token: "test-token", session: makeSession()).media(mediaID: 7)
        let unknown = try XCTUnwrap(result)
        XCTAssertNil(TrackerProgressOptions(total: unknown.chapterCount).numbers)
        XCTAssertNil(TrackerProgressOptions(total: unknown.volumeCount).numbers)
    }

    func testMALSendsChapterAndVolumeProgress() async throws {
        let client = MyAnimeListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: 2, status: .current)
        )

        let request = try XCTUnwrap(TrackerMockURLProtocol.requests.first)
        XCTAssertEqual(request.url?.path, "/v2/manga/42/my_list_status")
        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first.flatMap { String(data: $0, encoding: .utf8) })
        let values = Dictionary(uniqueKeysWithValues: (URLComponents(string: "?\(body)")?.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        XCTAssertEqual(values["status"], "reading")
        XCTAssertEqual(values["num_chapters_read"], "18")
        XCTAssertEqual(values["num_volumes_read"], "2")
    }

    func testAniListVolumeOnlyOmitsChapterProgress() async throws {
        let client = AniListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: nil, volumeProgress: 2, status: .current)
        )

        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try XCTUnwrap(object["variables"] as? [String: Any])
        XCTAssertNil(variables["progress"])
        XCTAssertEqual(variables["progressVolumes"] as? Int, 2)
    }

    func testAniListChapterOnlyOmitsVolumeProgress() async throws {
        let client = AniListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: nil, status: .current)
        )

        let body = try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try XCTUnwrap(object["variables"] as? [String: Any])
        XCTAssertEqual(variables["progress"] as? Int, 18)
        XCTAssertNil(variables["progressVolumes"])
    }

    func testMALVolumeOnlyOmitsChapterProgress() async throws {
        let client = MyAnimeListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: nil, volumeProgress: 2, status: .current)
        )

        let values = try formValues()
        XCTAssertNil(values["num_chapters_read"])
        XCTAssertEqual(values["num_volumes_read"], "2")
    }

    func testMALChapterOnlyOmitsVolumeProgress() async throws {
        let client = MyAnimeListClient(token: "test-token", session: makeSession())
        _ = try await client.update(
            mediaID: 42,
            desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: nil, status: .current)
        )

        let values = try formValues()
        XCTAssertEqual(values["num_chapters_read"], "18")
        XCTAssertNil(values["num_volumes_read"])
    }

    func testAniListValidatesRequestedVolumeIndependently() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"SaveMediaListEntry":{"mediaId":42,"progress":99,"progressVolumes":1,"status":"CURRENT","updatedAt":1}}}"#.utf8))
        }
        let client = AniListClient(token: "test-token", session: makeSession())

        await XCTAssertThrowsErrorAsync {
            _ = try await client.update(
                mediaID: 42,
                desiredState: TrackerDesiredState(chapterProgress: nil, volumeProgress: 2, status: .current)
            )
        }
    }

    func testMALValidatesRequestedChapterIndependently() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"status":"reading","num_chapters_read":17,"num_volumes_read":99,"updated_at":"2026-09-30T12:00:00+00:00"}"#.utf8))
        }
        let client = MyAnimeListClient(token: "test-token", session: makeSession())

        await XCTAssertThrowsErrorAsync {
            _ = try await client.update(
                mediaID: 42,
                desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: nil, status: .current)
            )
        }
    }

    func testAniListSearchReturnsRichReviewMetadata() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Page":{"media":[{"id":42,"chapters":18,"volumes":3,"format":"MANGA","status":"FINISHED","siteUrl":"https://anilist.co/manga/42","startDate":{"year":2020},"coverImage":{"medium":"https://images.example/42.jpg"},"synonyms":["Alternate"],"title":{"userPreferred":"Primary","romaji":"Romaji","english":"English","native":"Native"},"staff":{"edges":[{"role":"Story & Art","node":{"name":{"full":"Fixture Author"}}}]}}]}}}"#.utf8))
        }

        let results = try await AniListClient(token: "test-token", session: makeSession())
            .search(title: "Primary")
        let media = try XCTUnwrap(results.first)

        XCTAssertEqual(media.id, 42)
        XCTAssertEqual(media.nativeTitle, "Native")
        XCTAssertTrue(media.alternateTitles.contains("Alternate"))
        XCTAssertEqual(media.coverURL?.absoluteString, "https://images.example/42.jpg")
        XCTAssertEqual(media.year, 2020)
        XCTAssertEqual(media.format, "MANGA")
        XCTAssertEqual(media.status, "FINISHED")
        XCTAssertEqual(media.chapterCount, 18)
        XCTAssertEqual(media.volumeCount, 3)
        XCTAssertEqual(media.siteURL?.absoluteString, "https://anilist.co/manga/42")
        XCTAssertEqual(media.authors, ["Fixture Author"])
    }

    func testMALSearchReturnsRichReviewMetadata() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":[{"node":{"id":42,"title":"Primary","alternative_titles":{"synonyms":["Alternate"],"en":"English","ja":"Native"},"main_picture":{"medium":"https://images.example/42.jpg"},"start_date":"2020-01-01","media_type":"manga","status":"finished","num_chapters":18,"num_volumes":3,"authors":[{"node":{"first_name":"Fixture","last_name":"Author"}}]}}]}"#.utf8))
        }

        let results = try await MyAnimeListClient(token: "test-token", session: makeSession())
            .search(title: "Primary")
        let media = try XCTUnwrap(results.first)

        XCTAssertEqual(media.id, 42)
        XCTAssertEqual(media.nativeTitle, "Native")
        XCTAssertTrue(media.alternateTitles.contains("Alternate"))
        XCTAssertEqual(media.coverURL?.absoluteString, "https://images.example/42.jpg")
        XCTAssertEqual(media.year, 2020)
        XCTAssertEqual(media.format, "manga")
        XCTAssertEqual(media.status, "finished")
        XCTAssertEqual(media.chapterCount, 18)
        XCTAssertEqual(media.volumeCount, 3)
        XCTAssertEqual(media.siteURL?.absoluteString, "https://myanimelist.net/manga/42")
        XCTAssertEqual(media.authors, ["Fixture Author"])
    }

    func testAniListHTTP200GraphQLErrorsAreFailures() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":null,"errors":[{"message":"Invalid test-token progress","status":400}]}"#.utf8))
        }
        let client = AniListClient(token: "test-token", session: makeSession())

        do {
            _ = try await client.update(
                mediaID: 42,
                desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: 2, status: .current)
            )
            XCTFail("Expected the GraphQL errors envelope to fail")
        } catch let error as TrackerClientError {
            XCTAssertEqual(error.failureKind, .validation)
            XCTAssertFalse(error.localizedDescription.contains("test-token"))
            XCTAssertTrue(error.localizedDescription.contains("[redacted]"))
        }
    }

    func testAniListMissingMutationPayloadIsFailure() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"SaveMediaListEntry":null}}"#.utf8))
        }
        let client = AniListClient(token: "test-token", session: makeSession())

        await XCTAssertThrowsErrorAsync {
            _ = try await client.update(
                mediaID: 42,
                desiredState: TrackerDesiredState(chapterProgress: 18, volumeProgress: nil, status: .current)
            )
        }
    }

    func testExactAniListMetadataRefreshesTotalsWithoutTitleSearch() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in
            (200, Data(#"{"data":{"Media":{"id":42,"chapters":99,"volumes":12,"title":{"userPreferred":"Fixture"}}}}"#.utf8))
        }
        let media = try await AniListClient(token: "fixture", session: makeSession()).media(mediaID: 42)
        XCTAssertEqual(media?.chapterCount, 99)
        XCTAssertEqual(media?.volumeCount, 12)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(TrackerMockURLProtocol.requestBodies.first)) as? [String: Any])
        XCTAssertEqual((object["variables"] as? [String: Int])?["id"], 42)
        XCTAssertFalse((object["query"] as? String)?.contains("search:") ?? true)
    }

    func testExactMALMetadataChecksIdentityAndPreservesUnknownTotals() async throws {
        TrackerMockURLProtocol.responseProvider = { _ in (200, Data(#"{"id":42,"title":"Fixture","num_chapters":0,"num_volumes":0}"#.utf8)) }
        let client = MyAnimeListClient(token: "fixture", session: makeSession())
        let media = try await client.media(mediaID: 42)
        XCTAssertEqual(media?.chapterCount, 0)
        XCTAssertEqual(media?.volumeCount, 0)
        XCTAssertEqual(TrackerMockURLProtocol.requests.first?.url?.path, "/v2/manga/42")
        TrackerMockURLProtocol.responseProvider = { _ in (200, Data(#"{"id":43,"title":"Wrong entry"}"#.utf8)) }
        do { _ = try await client.media(mediaID: 42); XCTFail("Expected identity check") }
        catch { XCTAssertEqual((error as? TrackerClientError)?.failureKind, .transient) }
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TrackerMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func formValues() throws -> [String: String] {
        let body = try XCTUnwrap(
            TrackerMockURLProtocol.requestBodies.first.flatMap { String(data: $0, encoding: .utf8) }
        )
        return Dictionary(uniqueKeysWithValues: (URLComponents(string: "?\(body)")?.queryItems ?? []).compactMap {
            item in item.value.map { (item.name, $0) }
        })
    }
}

private final class TrackerMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var requestBodies: [Data] = []
    nonisolated(unsafe) static var responseProvider: @Sendable (URLRequest) -> (Int, Data) = { _ in (200, Data()) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    static func bodyData(for request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4_096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 4_096)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override func startLoading() {
        Self.requests.append(request)
        if let body = Self.bodyData(for: request) { Self.requestBodies.append(body) }
        let result = Self.responseProvider(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: result.0,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.1)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected error", file: file, line: line)
    } catch {}
}

@MainActor
final class TrackerSyncSafetyTests: XCTestCase {
    func testAniListGraphQLErrorLeavesMutationQueued() async throws {
        let session = trackerSession { request in
            if isAniListIdentityRequest(request) {
                return (200, Data(#"{"data":{"Viewer":{"id":1,"name":"Fixture"}}}"#.utf8))
            }
            if isAniListEntryRequest(request) {
                return (200, Data(#"{"data":{"Media":{"mediaListEntry":null}}}"#.utf8))
            }
            return (200, Data(#"{"data":null,"errors":[{"message":"Invalid progress","status":400}]}"#.utf8))
        }
        let setup = try makeEngine(clientFactory: { _, token, _ in
            AniListClient(token: token, session: session)
        })
        let fixture = makeSeries(completed: [true])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        _ = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )

        let mutation = try XCTUnwrap(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).first)
        XCTAssertEqual(mutation.progress, 1)
        XCTAssertEqual(mutation.failureKindRaw, TrackerFailureKind.validation.rawValue)
        XCTAssertTrue(mutation.automaticRetryStopped)
        XCTAssertNotNil(mutation.lastError)
    }

    func testAniListMissingPayloadLeavesMutationQueued() async throws {
        let session = trackerSession { request in
            if isAniListIdentityRequest(request) {
                return (200, Data(#"{"data":{"Viewer":{"id":1,"name":"Fixture"}}}"#.utf8))
            }
            if isAniListEntryRequest(request) {
                return (200, Data(#"{"data":{"Media":{"mediaListEntry":null}}}"#.utf8))
            }
            return (200, Data(#"{"data":{"SaveMediaListEntry":null}}"#.utf8))
        }
        let setup = try makeEngine(clientFactory: { _, token, _ in
            AniListClient(token: token, session: session)
        })
        let fixture = makeSeries(completed: [true])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        _ = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )

        let mutations = try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())
        XCTAssertEqual(mutations.count, 1)
        XCTAssertEqual(mutations[0].failureKindRaw, TrackerFailureKind.transient.rawValue)
        XCTAssertFalse(mutations[0].automaticRetryStopped)
    }

    func testValidatedAniListAndMALAcknowledgementsRemoveMutations() async throws {
        let session = trackerSession { request in
            if request.url?.host == "graphql.anilist.co" {
                if isAniListIdentityRequest(request) {
                    return (200, Data(#"{"data":{"Viewer":{"id":1,"name":"Fixture"}}}"#.utf8))
                }
                if isAniListEntryRequest(request) {
                    return (200, Data(#"{"data":{"Media":{"mediaListEntry":null}}}"#.utf8))
                }
                return (200, Data(#"{"data":{"SaveMediaListEntry":{"mediaId":42,"progress":1,"progressVolumes":null,"status":"COMPLETED","updatedAt":1}}}"#.utf8))
            }
            if request.url?.path == "/v2/users/@me" {
                return (200, Data(#"{"id":2,"name":"Fixture"}"#.utf8))
            }
            if request.httpMethod == "GET" { return (200, Data(#"{"id":43,"my_list_status":null}"#.utf8)) }
            return (200, Data(#"{"status":"completed","num_chapters_read":1,"num_volumes_read":0,"updated_at":"2026-09-30T12:00:00+00:00"}"#.utf8))
        }
        let setup = try makeEngine(clientFactory: { service, token, _ in
            switch service {
            case .aniList: AniListClient(token: token, session: session)
            case .myAnimeList: MyAnimeListClient(token: token, session: session)
            }
        })
        let fixture = makeSeries(completed: [true])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        _ = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        _ = try await setup.engine.link(
            series: fixture.series,
            service: .myAnimeList,
            media: TrackerMedia(id: 43, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )

        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
        let links = try setup.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())
        XCTAssertEqual(links.count, 2)
        XCTAssertTrue(links.allSatisfy { $0.lastAcknowledgedFingerprint != nil })
    }

    func testTransientFailuresBackOffAndPermanentFailuresStopAutomaticRetry() async throws {
        let transientClient = StubTrackerClient(updateError: .transient("Try again"))
        let transient = try makeEngine(clientFactory: { _, _, _ in transientClient })
        let fixture = makeSeries(completed: [true])
        await transient.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)
        _ = try await transient.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        let transientMutation = try XCTUnwrap(
            try transient.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).first
        )
        XCTAssertFalse(transientMutation.automaticRetryStopped)
        XCTAssertGreaterThan(transientMutation.nextAttemptAt, .now)

        let permanentClient = StubTrackerClient(updateError: .validation("Bad progress"))
        let permanent = try makeEngine(clientFactory: { _, _, _ in permanentClient })
        await permanent.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)
        _ = try await permanent.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        let permanentMutation = try XCTUnwrap(
            try permanent.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).first
        )
        XCTAssertTrue(permanentMutation.automaticRetryStopped)
        let attempts = permanentMutation.attempts
        await permanent.engine.retryPending()
        XCTAssertEqual(permanentMutation.attempts, attempts)
        await permanentClient.setUpdateError(nil)
        await permanent.engine.retryPending(userInitiated: true)
        XCTAssertTrue(try permanent.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testInitialLinkEqualBehindAheadAndCompletedConflictAreGated() async throws {
        let currentFixture = makeSeries(completed: [true, false])

        let equalClient = StubTrackerClient(remoteEntry: .entry(
            TrackerRemoteEntry(
                mediaID: 42,
                chapterProgress: 1,
                volumeProgress: nil,
                status: .current,
                updatedAt: nil
            )
        ))
        let equal = try makeEngine(clientFactory: { _, _, _ in equalClient })
        await equal.engine.syncLinkedProgress(for: currentFixture.series, liveBooks: currentFixture.books)
        let equalOutcome = try await equal.engine.link(
            series: currentFixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 2),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        XCTAssertEqual(equalOutcome, .linked)
        let equalUpdateCount = await equalClient.updateCount()
        XCTAssertEqual(equalUpdateCount, 0)

        let behindClient = StubTrackerClient(remoteEntry: .entry(
            TrackerRemoteEntry(
                mediaID: 42,
                chapterProgress: 0,
                volumeProgress: nil,
                status: .current,
                updatedAt: nil
            )
        ))
        let behind = try makeEngine(clientFactory: { _, _, _ in behindClient })
        await behind.engine.syncLinkedProgress(for: currentFixture.series, liveBooks: currentFixture.books)
        _ = try await behind.engine.link(
            series: currentFixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 2),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        let behindUpdateCount = await behindClient.updateCount()
        XCTAssertEqual(behindUpdateCount, 1)

        let aheadClient = StubTrackerClient(remoteEntry: .entry(
            TrackerRemoteEntry(
                mediaID: 42,
                chapterProgress: 2,
                volumeProgress: nil,
                status: .current,
                updatedAt: nil
            )
        ))
        let ahead = try makeEngine(clientFactory: { _, _, _ in aheadClient })
        await ahead.engine.syncLinkedProgress(for: currentFixture.series, liveBooks: currentFixture.books)
        let aheadOutcome = try await ahead.engine.link(
            series: currentFixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 2),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        guard case .reviewRequired = aheadOutcome else { return XCTFail("Expected review-required outcome") }
        let aheadUpdateCount = await aheadClient.updateCount()
        XCTAssertEqual(aheadUpdateCount, 0)

        let completedClient = StubTrackerClient(remoteEntry: .entry(
            TrackerRemoteEntry(
                mediaID: 42,
                chapterProgress: 1,
                volumeProgress: nil,
                status: .completed,
                updatedAt: nil
            )
        ))
        let completed = try makeEngine(clientFactory: { _, _, _ in completedClient })
        await completed.engine.syncLinkedProgress(for: currentFixture.series, liveBooks: currentFixture.books)
        let completedOutcome = try await completed.engine.link(
            series: currentFixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 2),
            rule: .chaptersFromBookNumber(offset: 0)
        )
        guard case .reviewRequired = completedOutcome else { return XCTFail("Expected completed/current conflict") }
        let completedUpdateCount = await completedClient.updateCount()
        XCTAssertEqual(completedUpdateCount, 0)
    }

    func testUseKavitaProgressThenSaveUnchangedMappingKeepsResolvedLink() async throws {
        let fixture = makeSeries(completed: [true, false], units: [.volume, .volume])
        let media = TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: nil, volumeCount: 2)
        let rule = TrackerProgressRule.volumesFromBookNumber(offset: 0)
        let client = StubTrackerClient(remoteEntry: .entry(TrackerRemoteEntry(
            mediaID: 42, chapterProgress: 14, volumeProgress: 0,
            status: .dropped, updatedAt: nil
        )))
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        setup.engine.setSnapshotLoader { _, _ in
            TrackerSeriesSnapshot.live(series: fixture.series, books: fixture.books)
        }
        await setup.engine.refreshConnection(.aniList)

        let initial = try await setup.engine.link(
            series: fixture.series, service: .aniList, media: media, rule: rule
        )
        guard case .reviewRequired = initial else { return XCTFail("Expected progress review") }
        let match = TrackerMatchRecord(
            series: fixture.series, service: .aniList,
            identity: TrackerSeriesIdentity(series: fixture.series),
            outcome: .matchFoundNeedsProgressReview, matchedMediaID: media.id
        )
        setup.container.mainContext.insert(match)
        try setup.container.mainContext.save()

        try await setup.engine.resolveProgressConflict(
            recordID: match.id, useProviderProgress: true
        )
        let updateCountAfterResolution = await client.updateCount()
        XCTAssertEqual(updateCountAfterResolution, 1)
        XCTAssertEqual(try setup.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first?.stateRaw, TrackerLinkState.active.rawValue)
        XCTAssertEqual(match.outcome, .linked)
        let entryCountBeforeSave = await client.entryCount()

        let saveOutcome = try await setup.engine.link(
            series: fixture.series, service: .aniList, media: media, rule: rule
        )
        XCTAssertEqual(saveOutcome, .linked)
        let entryCountAfterSave = await client.entryCount()
        let updateCountAfterSave = await client.updateCount()
        XCTAssertEqual(entryCountAfterSave, entryCountBeforeSave)
        XCTAssertEqual(updateCountAfterSave, 1)
        XCTAssertEqual(try setup.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first?.stateRaw, TrackerLinkState.active.rawValue)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testSaveDoesNotDiscardPendingAcceptedKavitaProgress() async throws {
        let fixture = makeSeries(completed: [true, false], units: [.volume, .volume])
        let media = TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: nil, volumeCount: 2)
        let rule = TrackerProgressRule.volumesFromBookNumber(offset: 0)
        let client = StubTrackerClient(
            remoteEntry: .entry(TrackerRemoteEntry(
                mediaID: 42, chapterProgress: 14, volumeProgress: 0,
                status: .dropped, updatedAt: nil
            )),
            updateError: .transient("Try again")
        )
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        setup.engine.setSnapshotLoader { _, _ in
            TrackerSeriesSnapshot.live(series: fixture.series, books: fixture.books)
        }
        await setup.engine.refreshConnection(.aniList)
        guard case .reviewRequired = try await setup.engine.link(
            series: fixture.series, service: .aniList, media: media, rule: rule
        ) else { return XCTFail("Expected progress review") }
        let match = TrackerMatchRecord(
            series: fixture.series, service: .aniList,
            identity: TrackerSeriesIdentity(series: fixture.series),
            outcome: .matchFoundNeedsProgressReview, matchedMediaID: media.id
        )
        setup.container.mainContext.insert(match)
        try setup.container.mainContext.save()

        try await setup.engine.resolveProgressConflict(
            recordID: match.id, useProviderProgress: true
        )
        let pending = try XCTUnwrap(try setup.container.mainContext.fetch(
            FetchDescriptor<TrackerMutationRecord>()
        ).first)

        let pendingID = pending.id
        let pendingFingerprint = pending.fingerprint
        let retryAt = pending.nextAttemptAt
        let entryCountBeforeSave = await client.entryCount()
        let secondSave = try await setup.engine.link(
            series: fixture.series, service: .aniList, media: media, rule: rule
        )
        XCTAssertEqual(secondSave, .linked)
        let entryCountAfterSave = await client.entryCount()
        XCTAssertEqual(entryCountAfterSave, entryCountBeforeSave)
        let retained = try XCTUnwrap(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).first)
        XCTAssertEqual(retained.id, pendingID)
        XCTAssertEqual(retained.fingerprint, pendingFingerprint)
        XCTAssertEqual(retained.nextAttemptAt, retryAt)
        XCTAssertEqual(retained.volumeProgress, 1)
        XCTAssertNil(retained.progress)
        XCTAssertEqual(try setup.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first?.stateRaw, TrackerLinkState.active.rawValue)
    }

    func testChangedMappingPolicyTotalsAndPausedLinksStillReconcile() async throws {
        let fixture = makeSeries(completed: [true, false], units: [.volume, .volume])
        let media = TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: nil, volumeCount: 2)
        for change in ["rule", "media", "totals", "exclusions", "paused", "review"] {
            let client = StubTrackerClient()
            let setup = try makeEngine(clientFactory: { _, _, _ in client })
            setup.engine.setSnapshotLoader { _, _ in
                TrackerSeriesSnapshot.live(series: fixture.series, books: fixture.books)
            }
            await setup.engine.refreshConnection(.aniList)
            let link = TrackerLinkRecord(
                serverID: fixture.series.key.serverID, seriesID: fixture.series.key.remoteID,
                service: TrackerService.aniList.rawValue, mediaID: change == "media" ? 7 : 42,
                mediaTitle: "Fixture", mediaVolumeCount: change == "totals" ? 1 : 2,
                rule: change == "rule" ? .disabled : .volumesFromBookNumber(offset: 0),
                state: change == "review" ? .reviewRequired : .active
            )
            link.progressSyncPaused = change == "paused"
            setup.container.mainContext.insert(link)
            try setup.container.mainContext.save()
            _ = try await setup.engine.link(
                series: fixture.series, service: .aniList, media: media,
                rule: .volumesFromBookNumber(offset: 0),
                automaticallyExcludeUnrecognizedFiles: change == "exclusions" ? true : nil
            )
            let entryCount = await client.entryCount()
            XCTAssertGreaterThan(entryCount, 0, change)
            XCTAssertFalse(link.progressSyncPaused, change)
            XCTAssertEqual(link.mediaID, 42, change)
            XCTAssertEqual(link.mediaVolumeCount, 2, change)
            if change == "exclusions" { XCTAssertTrue(link.automaticallyExcludeUnrecognizedFiles) }
        }
    }

    func testCacheOnlyAndRestoredLinksNeverEmitMutation() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true, false])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .chaptersFromBookNumber(offset: 0),
            state: .active
        )
        setup.container.mainContext.insert(link)
        setup.container.mainContext.insert(CachedSeriesRecord(series: fixture.series))
        setup.container.mainContext.insert(CachedBookRecord(book: fixture.books[0]))
        try setup.container.mainContext.save()

        await setup.engine.reconcileKeychainLinks()
        await setup.engine.syncLinkedProgress(for: fixture.series)

        let updateCount = await client.updateCount()
        XCTAssertEqual(updateCount, 0)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testAuthoritativeZeroProgressCanSync() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [false])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .chaptersFromBookNumber(offset: 0),
            state: .active
        )
        setup.container.mainContext.insert(link)
        try setup.container.mainContext.save()

        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        let updates = await client.updates()
        XCTAssertEqual(updates, [StubTrackerClient.Update(
            chapterProgress: 0,
            volumeProgress: nil,
            status: .current
        )])
    }

    func testVolumeRuleQueuesAndAcknowledgesVolumeOnlyState() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true, false], units: [.volume, .volume])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        _ = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(
                id: 42,
                title: "Fixture",
                alternateTitle: nil,
                total: nil,
                chapterCount: nil,
                volumeCount: 2
            ),
            rule: .volumesFromBookNumber(offset: 0)
        )

        let updates = await client.updates()
        XCTAssertEqual(updates, [StubTrackerClient.Update(
            chapterProgress: nil,
            volumeProgress: 1,
            status: .current
        )])
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testAuthoritativeVolumeUnreadQueuesZeroWithoutChapterProgress() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [false, false], units: [.volume, .volume])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            mediaVolumeCount: 2,
            rule: .volumesFromBookNumber(offset: 0),
            state: .active
        )
        setup.container.mainContext.insert(link)
        try setup.container.mainContext.save()

        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        let updates = await client.updates()
        XCTAssertEqual(updates, [StubTrackerClient.Update(
            chapterProgress: nil,
            volumeProgress: 0,
            status: .current
        )])
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testChangingMappingWithoutLiveSnapshotRemovesMutationFromPreviousRule() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true], units: [.volume])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .volumesFromBookNumber(offset: 0),
            state: .active
        )
        let oldMutation = TrackerMutationRecord(
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            progress: nil,
            volumeProgress: 1,
            status: TrackerListStatus.current.rawValue,
            linkID: link.id,
            fingerprint: "old-volume-rule"
        )
        setup.container.mainContext.insert(link)
        setup.container.mainContext.insert(oldMutation)
        try setup.container.mainContext.save()

        let outcome = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .chaptersFromBookNumber(offset: 0)
        )

        XCTAssertEqual(outcome, .deferred)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
        let changedMappingUpdateCount = await client.updateCount()
        XCTAssertEqual(changedMappingUpdateCount, 0)
    }

    func testDisabledMappingActivatesWithoutLiveSnapshotAndQueuesNothing() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true])

        let outcome = try await setup.engine.link(
            series: fixture.series,
            service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 1),
            rule: .disabled
        )

        XCTAssertEqual(outcome, .linked)
        let link = try XCTUnwrap(try setup.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first)
        XCTAssertEqual(link.stateRaw, TrackerLinkState.active.rawValue)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
        let disabledUpdateCount = await client.updateCount()
        XCTAssertEqual(disabledUpdateCount, 0)
    }

    func testLegacyMixedCatalogRequiresRuleReviewAndSendsNothing() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true, true], units: [.chapter, .volume])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .legacyBookNumber(offset: 0),
            state: .active
        )
        link.lastAcknowledgedFingerprint = "legacy"
        let legacyMutation = TrackerMutationRecord(
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            progress: 2,
            status: TrackerListStatus.current.rawValue
        )
        setup.container.mainContext.insert(link)
        setup.container.mainContext.insert(legacyMutation)
        try setup.container.mainContext.save()

        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)

        XCTAssertEqual(link.stateRaw, TrackerLinkState.needsRuleReview.rawValue)
        XCTAssertNotNil(link.mappingNotice)
        let updateCount = await client.updateCount()
        XCTAssertEqual(updateCount, 0)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testLegacyLinksReconcileAndLegacyMutationsWaitForLiveSnapshot() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let fixture = makeSeries(completed: [true])
        let link = TrackerLinkRecord(
            serverID: fixture.series.key.serverID,
            seriesID: fixture.series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .chaptersFromBookNumber(offset: 0),
            state: .active
        )
        let legacyMutation = TrackerMutationRecord(
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            progress: 0,
            status: "CURRENT"
        )
        container.mainContext.insert(link)
        container.mainContext.insert(legacyMutation)
        try container.mainContext.save()
        let client = StubTrackerClient()
        let engine = TrackerSyncEngine(
            modelContainer: container,
            credentials: InMemoryTrackerCredentialStore(values: [.aniListToken: "token"]),
            defaults: UserDefaults(suiteName: "TrackerLegacyMigration.\(UUID().uuidString)")!,
            clientFactory: { _, _, _ in client },
            performsStartupTasks: false
        )

        XCTAssertEqual(link.stateRaw, TrackerLinkState.pendingReconciliation.rawValue)
        await engine.retryPending(userInitiated: true)
        let updateCount = await client.updateCount()
        XCTAssertEqual(updateCount, 0)
        XCTAssertTrue(legacyMutation.automaticRetryStopped)
        XCTAssertNotNil(legacyMutation.lastError)
    }

    func testVersionOneKeychainLinkSnapshotStillDecodesSafely() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let credentials = InMemoryTrackerCredentialStore(values: [.aniListToken: "token"])
        let serverID = ServerID()
        let ruleData = Data(#"{"bookNumber":{"offset":0}}"#.utf8)
        let ruleObject = try XCTUnwrap(JSONSerialization.jsonObject(with: ruleData) as? [String: Any])
        let timestamp = Date.now.timeIntervalSinceReferenceDate
        let snapshot: [String: Any] = [
            "version": 1,
            "links": [[
                "id": "\(serverID):series-1:aniList",
                "serverID": serverID.description,
                "seriesID": "series-1",
                "service": "aniList",
                "mediaID": 42,
                "mediaTitle": "Fixture",
                "rule": ruleObject,
                "updatedAt": timestamp
            ]],
            "modifiedAt": timestamp
        ]
        let data = try JSONSerialization.data(withJSONObject: snapshot)
        try await credentials.saveTrackerValue(
            try XCTUnwrap(String(data: data, encoding: .utf8)),
            kind: .trackerLinks,
            account: "default"
        )
        let engine = TrackerSyncEngine(
            modelContainer: container,
            credentials: credentials,
            defaults: UserDefaults(suiteName: "TrackerV1Links.\(UUID().uuidString)")!,
            performsStartupTasks: false
        )

        await engine.reconcileKeychainLinks()

        let restored = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first)
        XCTAssertEqual(restored.mediaID, 42)
        XCTAssertEqual(restored.stateRaw, TrackerLinkState.pendingReconciliation.rawValue)
        XCTAssertNil(restored.lastAcknowledgedFingerprint)
    }

    func testDuplicateTriggersCoalesceAndNewerStateFinishesLast() async throws {
        let client = StubTrackerClient(updateDelay: .milliseconds(120))
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let first = makeSeries(completed: [true, false])
        await setup.engine.syncLinkedProgress(for: first.series, liveBooks: first.books)

        let linking = Task { @MainActor in
            try await setup.engine.link(
                series: first.series,
                service: .aniList,
                media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 2),
                rule: .chaptersFromBookNumber(offset: 0)
            )
        }
        // Wait (with a deadline, not a fixed number of yields) until the
        // first update is in flight, so the second sync overlaps it even on
        // a slow CI runner.
        let deadline = ContinuousClock.now + .seconds(10)
        while await client.updateCount() == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        let second = makeSeries(serverID: first.series.key.serverID, completed: [true, true])
        await setup.engine.syncLinkedProgress(for: second.series, liveBooks: second.books)
        _ = try await linking.value
        await setup.engine.syncLinkedProgress(for: second.series, liveBooks: second.books)

        let updates = await client.updates()
        XCTAssertEqual(updates.map(\.chapterProgress), [1, 2])
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testAutomaticMixedCatalogPublishesIndependentDimensionsAfterReconciliation() async throws {
        let client = StubTrackerClient()
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true, true, false], units: [.volume, .chapter, .chapter])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)
        let outcome = try await setup.engine.link(series: fixture.series, service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 3),
            rule: .automatic(overrides: [:]))
        XCTAssertEqual(outcome, .linked)
        let updates = await client.updates()
        XCTAssertEqual(updates.last?.volumeProgress, 1)
        XCTAssertEqual(updates.last?.chapterProgress, 2)
        XCTAssertEqual(updates.last?.status, .current)
        XCTAssertTrue(try setup.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>()).isEmpty)
    }

    func testAutomaticRulePreservesTrackerAheadNoWriteGate() async throws {
        let client = StubTrackerClient(remoteEntry: .entry(TrackerRemoteEntry(
            mediaID: 42, chapterProgress: 20, volumeProgress: 3, status: .current, updatedAt: nil)))
        let setup = try makeEngine(clientFactory: { _, _, _ in client })
        let fixture = makeSeries(completed: [true, false], units: [.volume, .chapter])
        await setup.engine.syncLinkedProgress(for: fixture.series, liveBooks: fixture.books)
        let outcome = try await setup.engine.link(series: fixture.series, service: .aniList,
            media: TrackerMedia(id: 42, title: "Fixture", alternateTitle: nil, total: 20),
            rule: .automatic(overrides: [:]))
        guard case .reviewRequired = outcome else { return XCTFail("Expected progress review") }
        let count = await client.updateCount()
        XCTAssertEqual(count, 0)
    }

    private struct Setup {
        let engine: TrackerSyncEngine
        let container: ModelContainer
    }

    private func makeEngine(
        clientFactory: @escaping (
            TrackerService,
            String,
            (@Sendable () async throws -> String)?
        ) -> any TrackerClient
    ) throws -> Setup {
        let container = try AppModelContainer.make(inMemory: true)
        let credentials = InMemoryTrackerCredentialStore(values: [
            .aniListToken: "ani-token",
            .myAnimeListToken: "mal-token"
        ])
        let defaults = UserDefaults(suiteName: "TrackerSyncSafetyTests.\(UUID().uuidString)")!
        let engine = TrackerSyncEngine(
            modelContainer: container,
            credentials: credentials,
            defaults: defaults,
            clientFactory: clientFactory,
            performsStartupTasks: false
        )
        return Setup(engine: engine, container: container)
    }

    private func makeSeries(
        serverID: ServerID = ServerID(),
        completed: [Bool],
        units: [TrackerProgressUnit]? = nil
    ) -> (series: Series, books: [Book]) {
        let seriesKey = SeriesKey(serverID: serverID, remoteID: "series-1")
        let books = completed.enumerated().map { index, completed in
            let unit = units.flatMap { index < $0.count ? $0[index] : nil } ?? .chapter
            return Book(
                key: BookKey(serverID: serverID, remoteID: "book-\(index + 1)"),
                seriesKey: seriesKey,
                title: "Book \(index + 1)",
                number: String(index + 1),
                numberSort: Double(index + 1),
                sizeBytes: 1,
                fileHash: "hash-\(index + 1)",
                mediaType: "application/zip",
                pageCount: 10,
                readPage: completed ? 10 : nil,
                completed: completed,
                readProgressModifiedAt: .now,
                lastModified: .now,
                trackerProgressUnit: unit
            )
        }
        return (
            Series(
                key: seriesKey,
                libraryID: "library",
                title: "Fixture",
                summary: "",
                status: "ongoing",
                readingDirection: "LEFT_TO_RIGHT",
                genres: [],
                tags: [],
                booksCount: books.count,
                booksReadCount: completed.filter { $0 }.count,
                booksInProgressCount: 0,
                lastModified: .now,
                libraryContentType: .manga
            ),
            books
        )
    }

    private func trackerSession(
        response: @escaping @Sendable (URLRequest) -> (Int, Data)
    ) -> URLSession {
        TrackerMockURLProtocol.requests = []
        TrackerMockURLProtocol.requestBodies = []
        TrackerMockURLProtocol.responseProvider = response
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TrackerMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

}

private func isAniListEntryRequest(_ request: URLRequest) -> Bool {
    guard let body = TrackerMockURLProtocol.bodyData(for: request),
          let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          let query = object["query"] as? String else { return false }
    return query.contains("mediaListEntry") && !query.contains("SaveMediaListEntry")
}

private func isAniListIdentityRequest(_ request: URLRequest) -> Bool {
    guard let body = TrackerMockURLProtocol.bodyData(for: request),
          let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          let query = object["query"] as? String else { return false }
    return query.contains("Viewer")
}

private actor StubTrackerClient: TrackerClient {
    struct Update: Equatable, Sendable {
        let chapterProgress: Int?
        let volumeProgress: Int?
        let status: TrackerListStatus
    }

    private let remoteEntry: TrackerRemoteEntryResult
    private var updateError: TrackerClientError?
    private let updateDelay: Duration?
    private var receivedUpdates: [Update] = []
    private var entryRequests = 0

    init(
        remoteEntry: TrackerRemoteEntryResult = .missing,
        updateError: TrackerClientError? = nil,
        updateDelay: Duration? = nil
    ) {
        self.remoteEntry = remoteEntry
        self.updateError = updateError
        self.updateDelay = updateDelay
    }

    func search(title: String) async throws -> [TrackerMedia] { [] }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult {
        entryRequests += 1
        return remoteEntry
    }
    func identity() async throws -> TrackerIdentity { TrackerIdentity(id: 1, name: "Fixture") }

    func update(
        mediaID: Int,
        desiredState: TrackerDesiredState
    ) async throws -> TrackerUpdateAcknowledgement {
        receivedUpdates.append(Update(
            chapterProgress: desiredState.chapterProgress,
            volumeProgress: desiredState.volumeProgress,
            status: desiredState.status
        ))
        if let updateDelay { try await Task.sleep(for: updateDelay) }
        if let updateError { throw updateError }
        return TrackerUpdateAcknowledgement(
            service: .aniList,
            mediaID: mediaID,
            chapterProgress: desiredState.chapterProgress,
            volumeProgress: desiredState.volumeProgress,
            status: desiredState.status,
            acknowledgedAt: .now
        )
    }

    func entryCount() -> Int { entryRequests }
    func updateCount() -> Int { receivedUpdates.count }
    func updates() -> [Update] { receivedUpdates }
    func setUpdateError(_ error: TrackerClientError?) { updateError = error }
}
