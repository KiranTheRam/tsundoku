import Foundation
import XCTest
@testable import Tsundoku

final class KavitaTests: XCTestCase {
    override func setUp() {
        super.setUp()
        KavitaMockURLProtocol.reset()
    }

    func testOPDSURLParsingExtractsAuthKeyAndBaseURL() throws {
        let input = try KavitaURLParser.parse("https://kavita.example.com/api/opds/abc?apiKey=secret")
        XCTAssertEqual(input.baseURL.absoluteString, "https://kavita.example.com")
        XCTAssertEqual(input.pastedAuthKey, "secret")
    }

    func testPasswordSignInExchangesLoginForARevocableAuthKey() async throws {
        KavitaMockURLProtocol.handler = { request in
            let body = switch request.url?.lastPathComponent {
            case "login": #"{"token":"login-token"}"#
            case "create-auth-key": #"{"id":42,"key":"reader-key"}"#
            default: "{}"
            }
            return KavitaMockURLProtocol.response(request, body: body)
        }
        let signIn = passwordSignIn()
        let key = try await signIn.createKey(username: "reader", password: "fixture-password", name: "Tsundoku test")
        XCTAssertEqual(key.value, "reader-key")
        try await signIn.revoke(key)

        let requests = KavitaMockURLProtocol.requests
        XCTAssertEqual(requests.map { $0.url?.path ?? "" }, [
            "/kavita/api/Account/login", "/kavita/api/Account/create-auth-key", "/kavita/api/Account/auth-key",
        ])
        XCTAssertEqual(requests.map { $0.httpMethod ?? "" }, ["POST", "POST", "DELETE"])
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(requests.dropFirst().map { $0.value(forHTTPHeaderField: "Authorization") ?? "" },
                       ["Bearer login-token", "Bearer login-token"])
        XCTAssertEqual(requests.last?.url?.query, "authKeyId=42")
        let loginBody = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/kavita/api/Account/login"])
        let login = try XCTUnwrap(JSONSerialization.jsonObject(with: loginBody) as? [String: String])
        XCTAssertEqual(login, ["username": "reader", "password": "fixture-password"])
        let createBody = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/kavita/api/Account/create-auth-key"])
        let creation = try XCTUnwrap(JSONSerialization.jsonObject(with: createBody) as? [String: Any])
        XCTAssertEqual(creation["name"] as? String, "Tsundoku test")
        XCTAssertEqual(creation["keyLength"] as? Int, 32)
        XCTAssertNil(creation["password"])
    }

    func testRejectedPasswordDoesNotAttemptToCreateKeyOrExposeResponseBody() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, status: 401, body: #"{"message":"fixture-password"}"#)
        }
        do {
            _ = try await passwordSignIn().createKey(username: "reader", password: "fixture-password", name: "Tsundoku test")
            XCTFail("Expected login rejection")
        } catch let error as KavitaPasswordSignInError {
            XCTAssertEqual(error, .loginRejected)
            XCTAssertFalse(error.localizedDescription.contains("fixture-password"))
        }
        XCTAssertEqual(KavitaMockURLProtocol.requests.count, 1)
    }

    private func passwordSignIn() -> KavitaPasswordSignIn {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [KavitaMockURLProtocol.self]
        return KavitaPasswordSignIn(baseURL: URL(string: "https://example.com/kavita")!,
                                    session: URLSession(configuration: config))
    }

    func testVersionComparisonAndGate() throws {
        XCTAssertLessThan(try XCTUnwrap(KavitaVersion("0.9.0.1")), try XCTUnwrap(KavitaVersion("0.9.0.2")))
        XCTAssertEqual(KavitaVersion("0.9.0.2"), KavitaVersion("0.9.0.2.0"))
    }

    func testAuthKeyRedaction() {
        XCTAssertEqual(KavitaClient.redact("bad secret value", secret: "secret"), "bad [REDACTED] value")
    }

    func testProgressConversionIncludesFirstPageAndCompletionSentinel() {
        XCTAssertFalse(KavitaProgressPolicy.hasProgress(rawPage: 0))
        XCTAssertTrue(KavitaProgressPolicy.hasProgress(rawPage: 1))
        XCTAssertEqual(KavitaProgressPolicy.normalizedPosition(rawPage: 0, pageCount: 10), 1)
        XCTAssertEqual(KavitaProgressPolicy.normalizedPosition(rawPage: 4, pageCount: 10), 5)
        XCTAssertEqual(KavitaProgressPolicy.normalizedPosition(rawPage: 10, pageCount: 10), 10)
        XCTAssertEqual(KavitaProgressPolicy.rawPage(position: 1, pageCount: 10, completed: false), 0)
        XCTAssertEqual(KavitaProgressPolicy.rawPage(position: 5, pageCount: 10, completed: false), 4)
        XCTAssertEqual(KavitaProgressPolicy.rawPage(position: 10, pageCount: 10, completed: true), 10)
        XCTAssertTrue(KavitaProgressPolicy.isComplete(rawPage: 10, pageCount: 10))
    }

    func testFoldersMergeNamesButKeepServerLocalIDsAndPortraits() throws {
        let first = ServerID(), second = ServerID()
        let sources: [(ServerID, [LibraryFolderEntry])] = [
            (first, [.init(id: 2, name: " A  Writer ", hasPortrait: false),
                     .init(id: 3, name: "A Writer", hasPortrait: true)]),
            (second, [.init(id: 2, name: "Someone Else", hasPortrait: false),
                      .init(id: 9, name: "a writer", hasPortrait: true)])
        ]
        for grouping in [LibraryGrouping.author, .genre] {
            let folders = LibraryFolder.merge(sources, by: grouping, libraryID: nil)
            XCTAssertEqual(folders.map(\.name), ["A Writer", "Someone Else"])
            let folder = try XCTUnwrap(folders.first)
            XCTAssertEqual(folder.members, [first: [2, 3], second: [9]])
            XCTAssertEqual(folder.portraits.map(\.person), grouping == .author ? [3, 9] : [])
        }
    }

    func testAuthorCatalogFetchesAllPagesAndCachesMissingWriters() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/all-v2":
                let page = request.url?.query?.contains("PageNumber=2") == true ? 2 : 1
                return KavitaMockURLProtocol.response(request, headers: [
                    "Pagination": #"{"currentPage":\#(page),"totalPages":2,"totalItems":2,"itemsPerPage":1}"#
                ], body: #"[{"id":\#(page),"name":"Book \#(page)","pages":20,"pagesRead":4,"libraryId":2}]"#)
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":0}]"#)
            case "/api/Series/metadata":
                let writers = request.url?.query == "seriesId=2" ? #"[{"name":" "},{"name":"Mary Shelley"},{"name":"Other"}]"# : "[]"
                return KavitaMockURLProtocol.response(request, body: #"{"publicationStatus":0,"writers":\#(writers)}"#)
            default: throw URLError(.badURL)
            }
        }
        let kavita = makeClient()
        let server = ServerClient(kavita: kavita, profile: await kavita.profile)
        let series = try await CatalogPagination.loadAll { page in
            try await server.series(page: page, pageSize: 100, libraryID: "2")
        }
        let items = try await server.authorCatalog(series: series, cached: [], refresh: false)
        let sorted = AuthorCatalogItem.sorted(items)
        XCTAssertEqual(sorted.map(\.writer), ["Mary Shelley", nil])
        XCTAssertEqual(sorted.map(\.series.title), ["Book 2", "Book 1"])
        XCTAssertTrue(sorted.allSatisfy { $0.fetchedAt != nil })
        func lookups() -> Int { KavitaMockURLProtocol.requests.filter { $0.url?.path == "/api/Series/metadata" }.count }
        _ = try await server.authorCatalog(series: series, cached: items, refresh: false)
        XCTAssertEqual(lookups(), 2)
        _ = try await server.authorCatalog(series: series, cached: items, refresh: true)
        XCTAssertEqual(lookups(), 4)
        XCTAssertEqual(KavitaMockURLProtocol.requests.filter { $0.url?.lastPathComponent == "all-v2" }.count, 2)
    }

    func testScopedFolderMetadataAndSeriesRequests() async throws {
        KavitaMockURLProtocol.handler = { request in
            let body = switch request.url?.path {
            case "/api/Metadata/people-by-role": #"[{"id":4,"name":"Writer","coverImage":"portrait.jpg"},{"id":5,"name":"Other"}]"#
            case "/api/Metadata/people": #"[{"id":4},{"id":6}]"#
            case "/api/Metadata/genres": #"[{"id":7,"title":"Mystery"}]"#
            case "/api/Library/libraries": #"[{"id":2,"name":"Books","type":0}]"#
            default: "[]"
            }
            return KavitaMockURLProtocol.response(request, body: body)
        }
        let client = makeClient()
        for grouping in [LibraryGrouping.author, .genre] {
            let entries = try await client.folderEntries(by: grouping, libraryID: "2")
            XCTAssertEqual(entries.map(\.name), grouping == .author ? ["Writer"] : ["Mystery"])
            XCTAssertEqual(entries.first?.hasPortrait, grouping == .author)
            let folders = LibraryFolder.merge([(await client.profile.id, entries)], by: grouping, libraryID: "2")
            _ = try await client.series(libraryID: "2", folder: XCTUnwrap(folders.first))
            let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/Series/all-v2"])
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let statements = try XCTUnwrap(object["statements"] as? [[String: Any]])
            XCTAssertEqual(statements.compactMap { $0["field"] as? Int }, [19, grouping.rawValue])
            XCTAssertEqual(statements.compactMap { $0["value"] as? String }, ["2", grouping == .author ? "4" : "7"])
        }
    }

    func testSeriesPaginationFilterAndHeaders() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/all-v2":
                let pagination = #"{"currentPage":1,"totalPages":2,"totalItems":3,"itemsPerPage":2}"#
                return KavitaMockURLProtocol.response(
                    request,
                    headers: ["Pagination": pagination],
                    body: #"[{"id":7,"name":"Series","pages":20,"pagesRead":4,"libraryId":2}]"#
                )
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Manga","type":0}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let client = makeClient()
        let result = try await client.series(page: 0, pageSize: 2, libraryID: "2")
        XCTAssertEqual(result.page, 0)
        XCTAssertEqual(result.totalPages, 2)
        XCTAssertEqual(result.totalElements, 3)
        XCTAssertFalse(result.isLast)
        XCTAssertEqual(result.content.first?.readingDirection, "RIGHT_TO_LEFT")
        XCTAssertEqual(result.content.first?.libraryContentType, .manga)

        let request = try XCTUnwrap(KavitaMockURLProtocol.requests.first { $0.url?.path == "/api/Series/all-v2" })
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "PageNumber" })?.value, "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Device-Id"), "device")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tsundoku-iOS/Test")
        let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/Series/all-v2"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let statements = try XCTUnwrap(object["statements"] as? [[String: Any]])
        XCTAssertEqual(statements.first?["field"] as? Int, 19)
        XCTAssertEqual(statements.first?["comparison"] as? Int, 0)
        XCTAssertEqual(statements.first?["value"] as? String, "2")
    }

    func testInProgressSeriesUsesServerProgressFilterAndRecencySort() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/all-v2":
                let pagination = #"{"currentPage":1,"totalPages":1,"totalItems":1,"itemsPerPage":20}"#
                return KavitaMockURLProtocol.response(
                    request,
                    headers: ["Pagination": pagination],
                    body: #"[{"id":19,"name":"SAO","pages":400,"pagesRead":120,"libraryId":2}]"#
                )
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":2}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }

        let result = try await makeClient().inProgressSeries(pageSize: 20, libraryID: "2")

        XCTAssertEqual(result.content.map(\.key.remoteID), ["19"])
        XCTAssertEqual(result.content.first?.booksInProgressCount, 1)
        let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/Series/all-v2"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let statements = try XCTUnwrap(object["statements"] as? [[String: Any]])
        XCTAssertEqual(statements.count, 3)
        XCTAssertEqual(statements[0]["field"] as? Int, 19)
        XCTAssertEqual(statements[1]["field"] as? Int, 20)
        XCTAssertEqual(statements[1]["comparison"] as? Int, 1)
        XCTAssertEqual(statements[1]["value"] as? String, "0")
        XCTAssertEqual(statements[2]["field"] as? Int, 20)
        XCTAssertEqual(statements[2]["comparison"] as? Int, 3)
        XCTAssertEqual(statements[2]["value"] as? String, "100")
        let sort = try XCTUnwrap(object["sortOptions"] as? [String: Any])
        XCTAssertEqual(sort["sortField"] as? Int, 7)
        XCTAssertEqual(sort["isAscending"] as? Bool, false)
    }

    func testInProgressSeriesConvertsLatestReadDateWithTheServersClock() async throws {
        // The server runs five hours behind UTC; its LatestReadDate has no zone.
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/all-v2":
                return KavitaMockURLProtocol.response(
                    request,
                    body: #"[{"id":19,"name":"SAO","pages":400,"pagesRead":120,"libraryId":2,"latestReadDate":"2026-12-12T09:30:00.12345"},{"id":20,"name":"Unread","pages":10,"pagesRead":1,"libraryId":2,"latestReadDate":"0001-01-01T00:00:00"}]"#
                )
            case "/api/Reader/continue-point":
                // As on a live server: the continue point carries no progress times.
                return KavitaMockURLProtocol.response(
                    request,
                    body: #"{"id":5,"lastReadingProgress":"0001-01-01T00:00:00","lastReadingProgressUtc":"0001-01-01T00:00:00"}"#
                )
            case "/api/Series/chapter":
                return KavitaMockURLProtocol.response(
                    request,
                    body: #"{"id":5,"lastReadingProgress":"2026-12-12T09:30:00.1234567","lastReadingProgressUtc":"2026-12-12T14:30:00.1234582"}"#
                )
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":2}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }

        let result = try await makeClient().inProgressSeries(pageSize: 20)

        let expected = try XCTUnwrap(APIWireDateParser.iso8601("2026-12-12T14:30:00.123Z"))
        let lastReadAt = try XCTUnwrap(result.content.first?.lastReadAt)
        XCTAssertEqual(lastReadAt.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertNil(result.content.last?.lastReadAt)
    }

    func testServerClockParsesKavitaTimesAndOffsets() throws {
        let naive = try XCTUnwrap(KavitaServerClock.parse("2026-12-12T09:30:00"))
        XCTAssertFalse(naive.hasZone)
        XCTAssertEqual(
            try XCTUnwrap(KavitaServerClock.parse("2026-12-12T09:30:00.5")).date.timeIntervalSince(naive.date), 0.5, accuracy: 0.001
        )
        XCTAssertTrue(try XCTUnwrap(KavitaServerClock.parse("2026-12-12T09:30:00Z")).hasZone)
        XCTAssertNil(KavitaServerClock.parse("0001-01-01T00:00:00"))
        XCTAssertNil(KavitaServerClock.parse("not a date"))

        // A few milliseconds between the two clock reads still give a quarter-hour offset.
        XCTAssertEqual(KavitaServerClock.offset(serverLocal: "2026-12-12T15:30:00.010", utc: "2026-12-12T10:00:00.000Z"), 5.5 * 3600)
        XCTAssertEqual(KavitaServerClock.offset(serverLocal: "2026-12-12T10:00:00", utc: "2026-12-12T10:00:00"), 0)
        XCTAssertNil(KavitaServerClock.offset(serverLocal: "0001-01-01T00:00:00", utc: "0001-01-01T00:00:00Z"))
        XCTAssertNil(KavitaServerClock.offset(serverLocal: "2026-12-12T10:07:00", utc: "2026-12-12T10:00:00Z"))

        XCTAssertNil(KavitaServerClock.instant(serverLocal: "2026-12-12T09:30:00", offset: nil))
        XCTAssertEqual(
            KavitaServerClock.instant(serverLocal: "2026-12-12T09:30:00", offset: -5 * 3600),
            KavitaServerClock.parse("2026-12-12T14:30:00Z")?.date
        )
        XCTAssertEqual(
            KavitaServerClock.instant(serverLocal: "2026-12-12T14:30:00Z", offset: nil),
            KavitaServerClock.parse("2026-12-12T14:30:00Z")?.date
        )
    }

    func testSearchPublishesTitlesBeforeWriterRequests() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.lastPathComponent {
            case "search":
                return KavitaMockURLProtocol.response(request, body:
                    #"{"series":[{"seriesId":1}],"persons":[{"id":7,"name":"Mary Shelley"}]}"#)
            case "series-by-ids":
                return KavitaMockURLProtocol.response(request, body:
                    #"[{"id":1,"name":"Mary","pages":8,"pagesRead":0,"libraryId":2}]"#)
            case "all-v2":
                return KavitaMockURLProtocol.response(request, body:
                    #"[{"id":2,"name":"Frankenstein","pages":8,"pagesRead":0,"libraryId":2}]"#)
            default:
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":2}]"#)
            }
        }
        let early = expectation(description: "First title")
        let result = try await makeClient().searchCatalog("Mary", pageSize: 100) { titles in
            XCTAssertEqual(titles.map(\.title), ["Mary"])
            XCTAssertFalse(KavitaMockURLProtocol.requests.contains { $0.url?.lastPathComponent == "all-v2" })
            early.fulfill()
        }
        await fulfillment(of: [early], timeout: 1)
        XCTAssertEqual(result.authors.first?.series.first?.title, "Frankenstein")
    }

    func testRecentUpdatesContinuesAfterEmptyFilteredPage() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.lastPathComponent {
            case "recently-updated-series":
                let page = request.url?.query?.contains("PageNumber=2") == true ? 2 : 1
                return KavitaMockURLProtocol.response(request,
                    headers: ["Pagination": #"{"currentPage":\#(page),"totalPages":2,"totalItems":2,"itemsPerPage":1}"#],
                    body: #"[{"seriesId":\#(page)}]"#)
            case "series-by-ids":
                let id = KavitaMockURLProtocol.requests.filter { $0.url?.lastPathComponent == "series-by-ids" }.count
                return KavitaMockURLProtocol.response(request,
                    body: #"[{"id":\#(id),"name":"Fixture","pages":1,"pagesRead":0,"libraryId":\#(id)}]"#)
            default:
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":2}]"#)
            }
        }
        let backend = makeClient()
        let client = ServerClient(kavita: backend, profile: await backend.profile)
        let values = try await client.recentUpdates(limit: 1, libraryID: "2")
        XCTAssertEqual(values.map(\.key.remoteID), ["2"])
    }

    func testHomeSeriesBatchUsesOneCatalogRequestAndPreservesRequestedOrder() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/series-by-ids":
                return KavitaMockURLProtocol.response(
                    request,
                    body: #"[{"id":7,"name":"Second","pages":200,"pagesRead":0,"libraryId":2},{"id":19,"name":"First","pages":400,"pagesRead":120,"libraryId":2}]"#
                )
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Books","type":2}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let backend = makeClient()
        let client = ServerClient(kavita: backend, profile: await backend.profile)

        let values = await client.series(ids: ["19", "7"])

        XCTAssertEqual(values.map(\.key.remoteID), ["19", "7"])
        XCTAssertEqual(values.first?.booksInProgressCount, 1)
        XCTAssertEqual(
            KavitaMockURLProtocol.requests.filter { $0.url?.path == "/api/Series/series-by-ids" }.count,
            1
        )
        XCTAssertFalse(KavitaMockURLProtocol.requests.contains { request in
            request.url?.path == "/api/Series/metadata" || request.url?.path == "/api/Series/series-detail"
        })
        let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/Series/series-by-ids"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["seriesIds"] as? [Int], [19, 7])
    }

    func testKavitaLibraryTypeControlsTrackerEligibility() throws {
        let manga = try JSONDecoder.kavita.decode(
            KavitaLibraryDTO.self,
            from: Data(#"{"id":1,"name":"Manga","type":0}"#.utf8)
        )
        let books = try JSONDecoder.kavita.decode(
            KavitaLibraryDTO.self,
            from: Data(#"{"id":2,"name":"Books","type":2}"#.utf8)
        )

        XCTAssertEqual(manga.domain.contentType, .manga)
        XCTAssertEqual(books.domain.contentType, .other)
    }

    func testConnectionRejectsOldKavita() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Plugin/version": return KavitaMockURLProtocol.response(request, body: "0.9.0.1")
            case "/api/Account": return KavitaMockURLProtocol.response(request, body: #"{"id":1,"username":"reader"}"#)
            case "/api/Plugin/authkey-expires": return KavitaMockURLProtocol.response(request, body: #"{"expiresAt":null}"#)
            default: return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        do {
            _ = try await makeClient().validateConnection()
            XCTFail("Expected version gate")
        } catch let error as KavitaClientError {
            XCTAssertEqual(error, .unsupportedVersion(found: "0.9.0.1", minimum: "0.9.0.2"))
        }
    }

    func testConnectionRejectsExpiredAuthKey() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Plugin/version": return KavitaMockURLProtocol.response(request, body: "0.9.0.2")
            case "/api/Account": return KavitaMockURLProtocol.response(request, body: #"{"id":1,"username":"reader"}"#)
            case "/api/Plugin/authkey-expires": return KavitaMockURLProtocol.response(request, body: #"{"expiresAt":"2020-01-01T00:00:00Z"}"#)
            default: return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        do {
            _ = try await makeClient().validateConnection(now: Date(timeIntervalSince1970: 1_700_000_000))
            XCTFail("Expected expired key rejection")
        } catch let error as KavitaClientError {
            XCTAssertEqual(error, .expiredAuthKey)
        }
    }

    func testProgressPayloadPreservesLocatorAndSupportsRegression() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "{}")
        }
        let client = makeClient()
        let book = makeBook(mediaType: "application/epub+zip")
        try await client.markProgress(
            book: book,
            position: 5,
            completed: false,
            locator: "//body/main[1]/p[2]"
        )
        try await client.markProgress(book: book, position: 1, completed: false, locator: nil)
        let firstSectionLocator = "//body/main[1]/p[18]"
        try await client.markProgress(
            book: book,
            position: 1,
            completed: false,
            locator: firstSectionLocator
        )

        let bodies = KavitaMockURLProtocol.requestBodyLists["/api/Reader/progress"] ?? []
        XCTAssertEqual(bodies.count, 3)
        let forward = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: bodies[0])
        let backward = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: bodies[1])
        let firstSection = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: bodies[2])
        XCTAssertEqual(forward.pageNum, 4)
        XCTAssertEqual(forward.bookScrollId, "//body/main[1]/p[2]")
        XCTAssertEqual(backward.pageNum, 0)
        XCTAssertNil(backward.bookScrollId)
        XCTAssertEqual(firstSection.pageNum, 1)
        let resumedFirstSection = KavitaEPUBProgressPolicy.resumeProgress(
            rawPage: firstSection.pageNum,
            pageCount: book.pageCount,
            locator: firstSection.bookScrollId
        )
        XCTAssertEqual(resumedFirstSection.position, 1)
        XCTAssertEqual(resumedFirstSection.locator, firstSectionLocator)
        let unread = KavitaEPUBProgressPolicy.resumeProgress(
            rawPage: 0,
            pageCount: book.pageCount,
            locator: firstSection.bookScrollId
        )
        XCTAssertNil(unread.position)
        XCTAssertNil(unread.locator)
    }

    @MainActor
    func testImageBookTransitionSendsCompletionAfterPenultimatePage() async throws {
        KavitaMockURLProtocol.handler = { request in
            if request.url?.path == "/api/Reader/get-progress" {
                return KavitaMockURLProtocol.response(request, body:
                    #"{"volumeId":4,"chapterId":5,"pageNum":8,"seriesId":3,"libraryId":2,"lastModifiedUtc":"2020-01-01T00:00:00Z"}"#)
            }
            return KavitaMockURLProtocol.response(request, body: "{}")
        }
        let kavita = makeClient()
        let profile = await kavita.profile
        let client = ServerClient(kavita: kavita, profile: profile)
        let book = makeBook(mediaType: "application/zip", serverID: profile.id)
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let checkpoint = ReaderBookTransitionPolicy.outgoingCheckpoint(
            book: book, currentPage: book.pageCount - 1, pageCount: book.pageCount
        )
        coordinator.saveReaderCheckpoint(checkpoint, client: client, event: .bookTransition)
        await coordinator.flushAllImmediately(client: client)

        let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/Reader/progress"])
        let written = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: body)
        XCTAssertEqual(written.pageNum, book.pageCount)
        XCTAssertNil(coordinator.pendingCheckpoint(for: book.key))
        XCTAssertNil(coordinator.syncNotice)
    }

    func testFinalEPUBSectionPayloadPreservesPartialProgressUntilCompleted() async throws {
        KavitaMockURLProtocol.handler = { request in KavitaMockURLProtocol.response(request, body: "{}") }
        let client = makeClient()
        let book = makeBook(mediaType: "application/epub+zip")
        for completed in [false, true] {
            let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: book.pageCount - 1,
                completed: completed, epubLocator: "//body/main[1]/p[2]")
            try await client.markProgress(book: book, position: checkpoint.page,
                completed: checkpoint.completed, locator: checkpoint.epubLocator)
        }
        let bodies = try XCTUnwrap(KavitaMockURLProtocol.requestBodyLists["/api/Reader/progress"])
        XCTAssertEqual(bodies.count, 2)
        let partial = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: bodies[0])
        let completed = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: bodies[1])
        XCTAssertEqual(partial.pageNum, book.pageCount - 1)
        XCTAssertFalse(KavitaProgressPolicy.isComplete(rawPage: partial.pageNum, pageCount: book.pageCount))
        XCTAssertEqual(partial.bookScrollId, "//body/main[1]/p[2]")
        XCTAssertEqual(completed.pageNum, book.pageCount)
        XCTAssertTrue(KavitaProgressPolicy.isComplete(rawPage: completed.pageNum, pageCount: book.pageCount))
    }

    func testOneSectionEPUBDoesNotUseCompletionAsFirstSectionSentinel() {
        for completed in [false, true] {
            let stored = KavitaEPUBProgressPolicy.storedProgress(position: 1, pageCount: 1,
                completed: completed, locator: "//body/main[1]/p[2]")
            XCTAssertEqual(stored.rawPage, completed ? 1 : 0)
            XCTAssertEqual(KavitaProgressPolicy.isComplete(rawPage: stored.rawPage, pageCount: 1), completed)
            XCTAssertEqual(stored.locator, "//body/main[1]/p[2]")
        }
    }

    func testFirstEPUBSectionLocatorIsResumableProgress() async throws {
        let locator = "//body/main[1]/p[18]"
        let stored = KavitaEPUBProgressPolicy.storedProgress(
            position: 1,
            pageCount: 10,
            completed: false,
            locator: locator
        )
        let response = KavitaProgressDTO(
            volumeId: 4,
            chapterId: 5,
            pageNum: stored.rawPage,
            seriesId: 3,
            libraryId: 2,
            bookScrollId: stored.locator,
            lastModifiedUtc: Date(timeIntervalSince1970: 1_777_000_000)
        )
        let responseBody = try XCTUnwrap(
            String(data: JSONEncoder.kavita.encode(response), encoding: .utf8)
        )
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: responseBody)
        }
        let kavita = makeClient()
        let profile = await kavita.profile
        let book = makeBook(mediaType: "application/epub+zip", serverID: profile.id)

        let remote = try await kavita.remoteProgress(for: book)

        XCTAssertEqual(remote.position, 1)
        XCTAssertEqual(remote.epubLocator, locator)
        XCTAssertNotNil(remote.modifiedAt)
    }

    @MainActor
    func testProgressCoordinatorWritesNewerLocatorWithinTheSameEPUBSection() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Reader/get-progress":
                return KavitaMockURLProtocol.response(
                    request,
                    body: #"{"volumeId":4,"chapterId":5,"pageNum":3,"seriesId":3,"libraryId":2,"bookScrollId":"//body/main[1]/p[3]","lastModifiedUtc":"2020-01-01T00:00:00Z"}"#
                )
            case "/api/Reader/progress":
                return KavitaMockURLProtocol.response(request, body: "{}")
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let kavita = makeClient()
        let profile = await kavita.profile
        let client = ServerClient(kavita: kavita, profile: profile)
        let book = makeBook(mediaType: "application/epub+zip", serverID: profile.id)
        let container = try AppModelContainer.make(inMemory: true)
        let coordinator = ProgressCoordinator(modelContainer: container)
        let locator = "//body/main[1]/p[18]"

        coordinator.record(
            ReadingCheckpoint(
                book: book,
                zeroBasedPage: 3,
                observedAt: Date(timeIntervalSince1970: 2_000_000_000),
                epubLocator: locator
            ),
            client: client
        )
        await coordinator.flushAllImmediately(client: client)

        let body = try XCTUnwrap(
            KavitaMockURLProtocol.requestBodyLists["/api/Reader/progress"]?.first
        )
        let written = try JSONDecoder.kavita.decode(KavitaProgressDTO.self, from: body)
        XCTAssertEqual(written.pageNum, 3)
        XCTAssertEqual(written.bookScrollId, locator)
        XCTAssertNil(coordinator.pendingCheckpoint(for: book.key))
        let reopened = ProgressCoordinator(modelContainer: container)
        let offline = reopened.resumeLocation(book: book, remote: nil, history: nil)
        XCTAssertEqual(offline.page, 4)
        XCTAssertEqual(offline.locator, locator)
        XCTAssertEqual(reopened.syncProblemCount, 0)
        XCTAssertNil(reopened.syncNotice)

        // A manual reset must clear the retained XPath too, not only the queue.
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "{}")
        }
        let reset = await reopened.setReadStatus(book: book, read: false, client: client)
        XCTAssertTrue(reset)
        let afterReset = reopened.resumeLocation(book: book, remote: nil, history: nil)
        XCTAssertEqual(afterReset.page, 1)
        XCTAssertNil(afterReset.locator)
    }

    func testMarkUnreadRemovesExactChapterProgress() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "{}")
        }

        try await makeClient().markUnread(book: makeBook(mediaType: "application/zip"))

        let body = try XCTUnwrap(
            KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-unread"]?.first
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["seriesId"] as? Int, 3)
        XCTAssertEqual(json["chapterIds"] as? [Int], [5])
        XCTAssertEqual(json["volumeIds"] as? [Int], [])
    }

    func testSeriesReadStatusUsesKavitaBulkSeriesEndpoints() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "{}")
        }
        let client = makeClient()

        try await client.setReadStatus(seriesID: "332", read: true)
        try await client.setReadStatus(seriesID: "332", read: false)

        let readBody = try XCTUnwrap(
            KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-series-read"]?.first
        )
        let unreadBody = try XCTUnwrap(
            KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-series-unread"]?.first
        )
        let readJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: readBody) as? [String: Any])
        let unreadJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: unreadBody) as? [String: Any])
        XCTAssertEqual(readJSON["seriesIds"] as? [Int], [332])
        XCTAssertEqual(readJSON["generateReadingSession"] as? Bool, true)
        XCTAssertEqual(unreadJSON["seriesIds"] as? [Int], [332])
        XCTAssertEqual(unreadJSON["generateReadingSession"] as? Bool, false)
    }

    func testContinuePointNamesWholeVolumesLikeTheSeriesPage() async throws {
        // Kavita's continue point carries only the -100000 marker for a
        // whole-volume archive; chapter-info has the volume number.
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Reader/continue-point":
                return KavitaMockURLProtocol.response(request, body: #"{"id":2345,"range":"-100000","minNumber":-100000,"sortOrder":0,"pages":190,"isSpecial":false,"title":"-100000","titleName":"","volumeTitle":"","volumeId":912,"pagesRead":7,"format":1,"files":[{"id":1,"pages":190,"bytes":1,"format":1,"filePath":"/manga/We Never Learn v17.cbz"}]}"#)
            case "/api/Reader/chapter-info":
                return KavitaMockURLProtocol.response(request, body: #"{"chapterNumber":"-100000","volumeNumber":"17","volumeId":912,"seriesName":"We Never Learn","seriesFormat":1,"seriesId":286,"libraryId":3,"libraryType":0,"chapterTitle":"","pages":190,"fileName":"We Never Learn v17.cbz"}"#)
            case "/api/Reader/get-progress":
                return KavitaMockURLProtocol.response(request, body: #"{"volumeId":912,"chapterId":2345,"pageNum":7,"seriesId":286,"libraryId":3}"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let client = makeClient()
        let series = Series(
            key: SeriesKey(serverID: ServerID(), remoteID: "286"), libraryID: "3", title: "We Never Learn", summary: "",
            status: "", readingDirection: "", genres: [], tags: [], booksCount: 21, booksReadCount: 16,
            booksInProgressCount: 1, lastModified: nil
        )
        let book = try await client.continuePoint(series: series)
        XCTAssertEqual(book.key.remoteID, "2345")
        XCTAssertEqual(book.displayTitle, "Volume 17")
        XCTAssertEqual(book.readPage, 8)  // raw zero-based 7
    }

    func testPDFManifestAndPageRequestsEnableExtraction() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(
                request,
                body: #"{"chapterNumber":"1","volumeNumber":"1","volumeId":4,"seriesName":"PDF","seriesFormat":4,"seriesId":3,"libraryId":2,"libraryType":1,"chapterTitle":"PDF","pages":2,"fileName":"book.pdf","pageDimensions":[{"width":1200,"height":1800,"pageNumber":0,"fileName":"0.jpg"},{"width":1200,"height":1800,"pageNumber":1,"fileName":"1.jpg"}]}"#
            )
        }
        let client = makeClient()
        let book = makeBook(mediaType: "application/pdf")
        let pages = try await client.pages(book: book)
        let imageRequest = try await client.pageRequest(book: book, zeroBasedPage: 1)
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages.map(\.number), [1, 2])
        XCTAssertEqual(pages.first?.width, 1200)

        var preferences = ReaderPreferences()
        preferences.mode = .pagedLeftToRight
        preferences.spreadMode = .single
        let units = ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false)
        XCTAssertEqual(units.map(\.firstPage), [0, 1])

        let chapterInfo = try XCTUnwrap(KavitaMockURLProtocol.requests.first { $0.url?.path == "/api/Reader/chapter-info" })
        XCTAssertEqual(chapterInfo.url?.queryValue(named: "extractPdf"), "true")
        XCTAssertEqual(chapterInfo.url?.queryValue(named: "includeDimensions"), "true")
        XCTAssertEqual(imageRequest.url?.queryValue(named: "extractPdf"), "true")
        XCTAssertEqual(imageRequest.url?.queryValue(named: "page"), "1")
        XCTAssertEqual(imageRequest.url?.queryValue(named: "apiKey"), "secret")
    }

    func testCollectionsAndReadingListsMapCounts() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Collection":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"title":"Favorites","itemCount":7}]"#)
            case "/api/ReadingList/all":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":4,"title":"Queue","summary":"Next","itemCount":3}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let client = makeClient()
        let collections = try await client.collections()
        let lists = try await client.readLists()
        XCTAssertEqual(collections.content.first?.name, "Favorites")
        XCTAssertEqual(collections.content.first?.itemCount, 7)
        XCTAssertEqual(lists.content.first?.name, "Queue")
        XCTAssertEqual(lists.content.first?.itemCount, 3)
    }

    func testServerErrorsRedactAuthKey() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, status: 400, body: #"{"message":"rejected secret"}"#)
        }
        do {
            _ = try await makeClient().libraries()
            XCTFail("Expected server error")
        } catch let error as KavitaClientError {
            XCTAssertEqual(error, .server(status: 400, message: "rejected [REDACTED]"))
        }
    }

    func testChapterOrderingDeduplicatesAllKavitaBuckets() throws {
        let chapter1 = #"{"id":1,"range":"1","minNumber":1,"sortOrder":2,"pages":10,"isSpecial":false,"pagesRead":0,"volumeId":1,"format":3}"#
        let chapter2 = #"{"id":2,"range":"2","minNumber":2,"sortOrder":1,"pages":10,"isSpecial":false,"pagesRead":0,"volumeId":1,"format":3}"#
        let data = Data("{\"specials\":[\(chapter1)],\"chapters\":[\(chapter2)],\"volumes\":[{\"id\":1,\"seriesId\":9,\"chapters\":[\(chapter1)]}],\"storylineChapters\":[],\"unreadCount\":2,\"totalCount\":2}".utf8)
        let detail = try JSONDecoder.kavita.decode(KavitaSeriesDetailDTO.self, from: data)
        XCTAssertEqual(detail.allChapters.map(\.id), [2, 1])
    }

    func testWholeVolumeArchivesUseParentVolumeNamesNumbersAndOrdering() throws {
        let volumeTwoChapter = #"{"id":20,"range":"-100000","minNumber":-100000,"sortOrder":-100000,"pages":180,"isSpecial":false,"title":"Chapter -100000","titleName":"","pagesRead":0,"volumeId":2,"volumeTitle":"Volume 2","format":3}"#
        let volumeOneChapter = #"{"id":10,"range":"-100000","minNumber":-100000,"sortOrder":-100000,"pages":170,"isSpecial":false,"title":"Chapter -100000","titleName":"","pagesRead":0,"volumeId":1,"volumeTitle":"Volume 1","format":3}"#
        let json = "{\"specials\":[],\"chapters\":[],\"volumes\":["
            + "{\"id\":2,\"seriesId\":9,\"name\":\"Volume 2\",\"number\":2,\"chapters\":[\(volumeTwoChapter)]},"
            + "{\"id\":1,\"seriesId\":9,\"name\":\"Volume 1\",\"number\":1,\"chapters\":[\(volumeOneChapter)]}"
            + "],\"storylineChapters\":[],\"unreadCount\":2,\"totalCount\":2}"
        let data = Data(json.utf8)
        let detail = try JSONDecoder.kavita.decode(KavitaSeriesDetailDTO.self, from: data)
        let serverID = ServerID()
        let books = detail.allChapterEntries.map { entry in
            entry.chapter.domain(
                serverID: serverID,
                seriesID: 9,
                libraryID: 3,
                libraryType: KavitaLibraryType.manga.rawValue,
                parentVolumeTitle: entry.volumeTitle,
                parentVolumeNumber: entry.volumeNumber
            )
        }

        XCTAssertEqual(books.map(\.displayTitle), ["Volume 1", "Volume 2"])
        XCTAssertEqual(books.map(\.number), ["1", "2"])
        XCTAssertEqual(books.map(\.numberSort), [1, 2])
    }

    func testDuplicateKavitaArchiveRowsShowOneVolumeAndKeepExistingProgress() throws {
        func chapter(id: Int, range: String, volume: Int, path: String, pagesRead: Int = 0) -> String {
            let number = range == "-100000" ? -100000 : 7
            return """
            {"id":\(id),"range":"\(range)","minNumber":\(number),"sortOrder":\(number),
             "pages":180,"isSpecial":false,"title":"Chapter \(range)","pagesRead":\(pagesRead),
             "volumeId":\(volume),"format":1,"files":[{"id":\(id),"pages":180,
             "bytes":1000,"format":1,"filePath":"\(path)"}]}
            """
        }
        let volumeOne = chapter(id: 10, range: "-100000", volume: 1, path: "/manga/Volume 01.cbz")
        let duplicateOne = chapter(id: 11, range: "7", volume: 1, path: "/manga/Volume 01.cbz", pagesRead: 45)
        let distinctChapter = chapter(id: 12, range: "8", volume: 1, path: "/manga/Chapter 08.cbz")
        let volumeTwo = chapter(id: 20, range: "-100000", volume: 2, path: "/manga/Volume 02.cbz")
        let duplicateTwo = chapter(id: 21, range: "7", volume: 2, path: "/manga/Volume 02.cbz")
        let detail = try JSONDecoder.kavita.decode(KavitaSeriesDetailDTO.self, from: Data("""
        {"volumes":[
          {"id":1,"seriesId":9,"name":"Volume 1","number":1,"chapters":[\(volumeOne),\(duplicateOne),\(distinctChapter)]},
          {"id":2,"seriesId":9,"name":"Volume 2","number":2,"chapters":[\(volumeTwo),\(duplicateTwo)]}
        ],"chapters":[\(duplicateOne),\(duplicateTwo)],"unreadCount":5,"totalCount":5}
        """.utf8))
        let serverID = ServerID()
        let books = detail.allChapterEntries.map { entry in
            entry.chapter.domain(
                serverID: serverID,
                seriesID: 9,
                libraryID: 3,
                parentVolumeTitle: entry.volumeTitle,
                parentVolumeNumber: entry.volumeNumber,
                displaysAsVolume: entry.displaysAsVolume
            )
        }
        XCTAssertEqual(books.count, 3)
        XCTAssertEqual(books.map(\.key.remoteID), ["11", "20", "12"])
        XCTAssertEqual(books.first?.displayTitle, "Volume 1")
        XCTAssertEqual(books.first?.number, "1")
        XCTAssertEqual(books.first?.trackerProgressUnit, .volume)
        XCTAssertEqual(books.first?.readPage, 46)
        XCTAssertEqual(books.filter { $0.displayTitle == "Volume 2" }.count, 1)
        XCTAssertTrue(books.contains { $0.key.remoteID == "12" })

        let series = try JSONDecoder.kavita.decode(KavitaSeriesDTO.self, from: Data(
            #"{"id":9,"name":"Example","pages":900,"pagesRead":45,"libraryId":3}"#.utf8
        )).domain(serverID: serverID, libraryType: KavitaLibraryType.manga.rawValue, detail: detail)
        XCTAssertEqual(series.booksCount, 3)
        XCTAssertEqual(series.booksInProgressCount, 1)
    }

    func testReaderNavigationSkipsDuplicateArchiveChapter() async throws {
        let first = #"{"id":10,"range":"-100000","minNumber":-100000,"sortOrder":-100000,"pages":180,"isSpecial":false,"pagesRead":0,"volumeId":1,"format":1,"files":[{"id":10,"pages":180,"bytes":1000,"format":1,"filePath":"/manga/Volume 01.cbz"}]}"#
        let duplicate = #"{"id":11,"range":"7","minNumber":7,"sortOrder":7,"pages":180,"isSpecial":false,"pagesRead":0,"volumeId":1,"format":1,"files":[{"id":11,"pages":180,"bytes":1000,"format":1,"filePath":"/manga/Volume 01.cbz"}]}"#
        let second = #"{"id":20,"range":"-100000","minNumber":-100000,"sortOrder":-100000,"pages":180,"isSpecial":false,"pagesRead":0,"volumeId":2,"format":1,"files":[{"id":20,"pages":180,"bytes":1000,"format":1,"filePath":"/manga/Volume 02.cbz"}]}"#
        let detail = """
        {"volumes":[
          {"id":1,"seriesId":9,"name":"Volume 1","number":1,"chapters":[\(first),\(duplicate)]},
          {"id":2,"seriesId":9,"name":"Volume 2","number":2,"chapters":[\(second)]}
        ],"chapters":[\(duplicate)],"unreadCount":3,"totalCount":3}
        """
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/9":
                return KavitaMockURLProtocol.response(request, body: #"{"id":9,"name":"Example","pages":360,"pagesRead":0,"libraryId":3}"#)
            case "/api/Series/series-detail":
                return KavitaMockURLProtocol.response(request, body: detail)
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":3,"name":"Manga","type":0}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let client = makeClient()
        let books = try await client.books(seriesID: "9").content
        XCTAssertEqual(books.map(\.displayTitle), ["Volume 1", "Volume 2"])
        let next = try await client.adjacentBook(from: try XCTUnwrap(books.first), next: true)
        XCTAssertEqual(next.key.remoteID, "20")
        XCTAssertEqual(next.displayTitle, "Volume 2")
        XCTAssertFalse(KavitaMockURLProtocol.requests.contains { $0.url?.path == "/api/Reader/next-chapter" })
    }

    func testVolumeArchiveFallbackNeverExposesKavitaSentinel() {
        let label = KavitaBookNaming.resolve(
            chapterTitle: "",
            titleName: nil,
            chapterNumber: "-100000.0",
            minNumber: -100_000,
            sortOrder: -100_000,
            volumeTitle: nil,
            volumeNumber: "7",
            fileName: "Example v07.cbz",
            fallbackID: "42"
        )

        XCTAssertEqual(label, KavitaBookLabel(
            title: "Volume 7",
            number: "7",
            sortOrder: 7,
            trackerProgressUnit: .volume
        ))
    }

    func testStandaloneBookSentinelUsesBookTitleInsteadOfVolumePlaceholder() {
        let catalogLabel = KavitaBookNaming.resolve(
            chapterTitle: "Angels' Blood",
            titleName: "Angels' Blood",
            chapterNumber: "Angels' Blood",
            minNumber: -100_000,
            sortOrder: -100_000,
            volumeTitle: "",
            volumeNumber: nil,
            fileName: "(1) Angels' Blood.epub",
            fallbackID: "234"
        )
        let hydratedLabel = KavitaBookNaming.resolve(
            chapterTitle: "Angels' Blood",
            titleName: nil,
            chapterNumber: "-100000.0",
            minNumber: -100_000,
            sortOrder: -100_000,
            volumeTitle: nil,
            volumeNumber: "-100000",
            fileName: "(1) Angels' Blood.epub",
            fallbackID: "234"
        )

        XCTAssertEqual(catalogLabel.title, "Angels' Blood")
        XCTAssertEqual(catalogLabel.number, "Angels' Blood")
        XCTAssertEqual(hydratedLabel.title, "Angels' Blood")
        XCTAssertEqual(hydratedLabel.number, "Angels' Blood")
    }

    func testKavitaFilePathProvidesAReadableFallbackName() throws {
        let json = #"{"id":234,"range":"-100000","minNumber":-100000,"sortOrder":-100000,"pages":55,"isSpecial":true,"title":"Chapter -100000","titleName":"","files":[{"id":1,"filePath":"/books/The Example Book.epub","pages":55,"bytes":1024,"format":3,"extension":".epub"}],"pagesRead":0,"volumeId":234,"volumeTitle":"","format":3}"#
        let chapter = try JSONDecoder.kavita.decode(KavitaChapterDTO.self, from: Data(json.utf8))
        let book = chapter.domain(serverID: ServerID(), seriesID: 81, libraryID: 2)

        XCTAssertEqual(book.displayTitle, "The Example Book")
        XCTAssertFalse(book.displayTitle.contains("100000"))
    }

    func testSeriesBooksUseNumericThenNaturalOrdering() {
        let serverID = ServerID()
        let seriesKey = SeriesKey(serverID: serverID, remoteID: "series")
        func book(id: String, number: String, numberSort: Double) -> Book {
            Book(
                key: BookKey(serverID: serverID, remoteID: id),
                seriesKey: seriesKey,
                title: "Volume \(number)",
                number: number,
                numberSort: numberSort,
                sizeBytes: 0,
                fileHash: id,
                mediaType: "application/epub+zip",
                pageCount: 1,
                readPage: nil,
                completed: false,
                readProgressModifiedAt: nil,
                lastModified: nil,
                contentKind: .epub
            )
        }

        let unordered = [
            book(id: "10", number: "10", numberSort: 0),
            book(id: "2", number: "2", numberSort: 0),
            book(id: "1", number: "1", numberSort: -1),
            book(id: "3", number: "3", numberSort: 3)
        ]
        XCTAssertEqual(SeriesBookOrdering.sorted(unordered).map(\.key.remoteID), ["1", "2", "10", "3"])
        XCTAssertEqual(SeriesBookOrdering.sorted(unordered, descending: true).map(\.key.remoteID), ["3", "10", "2", "1"])
        XCTAssertNil(SeriesBookOrdering.inProgressBook(in: unordered))
    }

    func testContinueReadingSelectsLatestIncompleteProviderCheckpoint() {
        let serverID = ServerID()
        let seriesKey = SeriesKey(serverID: serverID, remoteID: "series")
        func book(_ id: String, page: Int?, completed: Bool = false, date: Date?) -> Book {
            Book(key: BookKey(serverID: serverID, remoteID: id), seriesKey: seriesKey,
                 title: id, number: id, numberSort: Double(id)!, sizeBytes: 0,
                 fileHash: id, mediaType: "application/epub+zip", pageCount: 44,
                 readPage: page, completed: completed, readProgressModifiedAt: date,
                 lastModified: nil, contentKind: .epub)
        }
        let older = book("1", page: 1, date: Date(timeIntervalSince1970: 100))
        let latest = book("2", page: 14, date: Date(timeIntervalSince1970: 200))
        let completed = book("3", page: 44, completed: true, date: Date(timeIntervalSince1970: 300))
        let unread = book("4", page: nil, date: Date(timeIntervalSince1970: 400))
        let books = [completed, unread, latest, older]
        XCTAssertEqual(SeriesBookOrdering.inProgressBook(in: books)?.key, latest.key)
        XCTAssertEqual(SeriesBookOrdering.inProgressBook(in: Array(books.reversed()))?.key, latest.key)
        XCTAssertNil(SeriesBookOrdering.inProgressBook(in: [completed, unread]))
        let later = book("10", page: nil, date: nil)
        XCTAssertEqual(SeriesBookOrdering.readingTarget(in: [book("1", page: nil, date: nil), latest], selectedKind: .volume)?.key, latest.key)
        XCTAssertEqual(SeriesBookOrdering.readingTarget(in: [later, unread, completed], selectedKind: .volume)?.key, unread.key)
        XCTAssertEqual(SeriesBookOrdering.readingTarget(in: [later, unread], selectedKind: .volume)?.key, unread.key)
        XCTAssertNil(SeriesBookOrdering.readingTarget(in: [completed], selectedKind: .volume))
        XCTAssertNil(SeriesBookOrdering.readingTarget(in: [], selectedKind: .volume))
        let firstSection = book("5", page: 1, date: nil)
        let other = book("6", page: 2, date: nil)
        XCTAssertEqual(SeriesBookOrdering.inProgressBook(in: [other, firstSection])?.key, firstSection.key)
        XCTAssertEqual(SeriesBookOrdering.inProgressBook(in: [firstSection, other])?.key, firstSection.key)
    }

    func testCompleteKavitaSeriesUsesOneFullResponseBeyondTwoHundredBooks() async throws {
        let chapters = (1...205).map { index in
            "{\"id\":\(index),\"range\":\"\(index)\",\"minNumber\":\(index),\"sortOrder\":\(index),\"pages\":10,\"isSpecial\":false,\"pagesRead\":0,\"volumeId\":1,\"format\":3}"
        }.joined(separator: ",")
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/9":
                return KavitaMockURLProtocol.response(request, body: #"{"id":9,"libraryId":2,"name":"Long series","pages":2050,"pagesRead":0,"format":3}"#)
            case "/api/Series/series-detail":
                return KavitaMockURLProtocol.response(request, body: "{\"chapters\":[\(chapters)],\"unreadCount\":205,\"totalCount\":205}")
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Manga","type":0}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let backend = makeClient()
        let client = ServerClient(kavita: backend, profile: await backend.profile)
        let books = try await client.allBooks(seriesID: "9")
        XCTAssertEqual(books.count, 205)
        XCTAssertEqual(books.last?.key.remoteID, "205")
        XCTAssertEqual(KavitaMockURLProtocol.requests.filter { $0.url?.path == "/api/Series/series-detail" }.count, 1)
    }

    func testSeriesDetailsSharesResponsesAndReloadsProgress() async throws {
        func installHandler(rawPage: Int) {
            KavitaMockURLProtocol.handler = { request in
                switch request.url?.path {
                case "/api/Series/9":
                    return KavitaMockURLProtocol.response(request, body: #"{"id":9,"libraryId":2,"name":"Long series","pages":2050,"pagesRead":1}"#)
                case "/api/Series/metadata":
                    return KavitaMockURLProtocol.response(request, body: #"{"summary":"Full metadata","publicationStatus":2,"genres":[{"title":"Fantasy"}]}"#)
                case "/api/Series/series-detail":
                    let chapters = (1...205).reversed().map { index in
                        "{\"id\":\(index),\"range\":\"\(index)\",\"minNumber\":\(index),\"sortOrder\":\(index),\"pages\":10,\"isSpecial\":false,\"pagesRead\":\(rawPage),\"volumeId\":1,\"format\":3}"
                    }.joined(separator: ",")
                    return KavitaMockURLProtocol.response(request, body: "{\"chapters\":[\(chapters)],\"unreadCount\":205,\"totalCount\":205}")
                case "/api/Library/libraries":
                    return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Manga","type":0}]"#)
                default:
                    return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
                }
            }
        }
        installHandler(rawPage: 3)
        let backend = makeClient()
        let client = ServerClient(kavita: backend, profile: await backend.profile)
        let first = try await client.seriesDetails(id: "9")
        XCTAssertEqual(first.series.summary, "Full metadata")
        XCTAssertEqual(first.series.genres, ["Fantasy"])
        XCTAssertEqual(first.series.booksCount, 205)
        XCTAssertEqual(first.books.count, 205)
        XCTAssertEqual(first.books.first?.key.remoteID, "1")
        XCTAssertEqual(first.books.last?.key.remoteID, "205")
        XCTAssertEqual(first.books.first?.readPage, 4)
        XCTAssertEqual(first.books.first?.contentKind, .epub)
        XCTAssertEqual(first.books.first?.remoteContext.readingDirection, "RIGHT_TO_LEFT")
        for path in ["/api/Series/9", "/api/Series/metadata", "/api/Series/series-detail", "/api/Library/libraries"] {
            XCTAssertEqual(KavitaMockURLProtocol.requests.filter { $0.url?.path == path }.count, 1)
        }
        installHandler(rawPage: 6)
        let second = try await client.seriesDetails(id: "9")
        XCTAssertEqual(second.books.first?.readPage, 7)
        XCTAssertEqual(KavitaMockURLProtocol.requests.filter { $0.url?.path == "/api/Series/series-detail" }.count, 2)
    }

    func testSeriesDetailsPropagatesFailureAndCanRetry() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, status: 403, body: "{}")
        }
        let client = makeClient()
        do {
            _ = try await client.seriesDetails(id: "9")
            XCTFail("Expected failed detail load")
        } catch let error as KavitaClientError {
            XCTAssertEqual(error, .forbidden)
        }
        // No failed-response cache may poison a subsequent request.
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/Series/9": return KavitaMockURLProtocol.response(request, body: #"{"id":9,"libraryId":2,"pages":0,"pagesRead":0}"#)
            case "/api/Series/metadata": return KavitaMockURLProtocol.response(request, body: #"{"publicationStatus":0}"#)
            case "/api/Series/series-detail": return KavitaMockURLProtocol.response(request, body: #"{"chapters":[],"unreadCount":0,"totalCount":0}"#)
            default: return KavitaMockURLProtocol.response(request, body: "[]")
            }
        }
        let value = try await client.seriesDetails(id: "9")
        XCTAssertTrue(value.books.isEmpty)
        XCTAssertEqual(value.series.booksCount, 0)
    }

    func testReusedDateFormattersPreserveWireDateCompatibility() throws {
        let decoder = JSONDecoder.kavita
        let samples = ["2026-09-16T12:34:56Z", "2026-09-16T12:34:56.1234567Z",
                       "2026-09-16T08:34:56-04:00", "2026-09-16T12:34:56.1234567",
                       "2026-09-16T12:34:56", "0001-01-01T00:00:00"]
        for _ in 0..<3 {
            for value in samples {
                let decoded = try decoder.decode(Date.self, from: JSONEncoder().encode(value))
                let expected: Date?
                if let iso = APIWireDateParser.iso8601(value) {
                    expected = iso
                } else {
                    expected = ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSS", "yyyy-MM-dd'T'HH:mm:ss"].compactMap { format in
                        let formatter = DateFormatter()
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.calendar = Calendar(identifier: .gregorian)
                        formatter.timeZone = TimeZone(secondsFromGMT: 0)
                        formatter.dateFormat = format
                        return formatter.date(from: value)
                    }.first
                }
                XCTAssertEqual(decoded, expected, value)
            }
        }
        XCTAssertThrowsError(try decoder.decode(Date.self, from: Data(#""invalid-date""#.utf8)))
    }

    func testWantToReadListUsesPagedKavitaRouteAndMapsSeries() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/want-to-read/v2":
                let pagination = #"{"currentPage":1,"totalPages":1,"totalItems":1,"itemsPerPage":100}"#
                return KavitaMockURLProtocol.response(
                    request,
                    headers: ["Pagination": pagination],
                    body: #"[{"id":286,"name":"We Never Learn","pages":200,"pagesRead":0,"libraryId":2}]"#
                )
            case "/api/Library/libraries":
                return KavitaMockURLProtocol.response(request, body: #"[{"id":2,"name":"Manga","type":0}]"#)
            default:
                return KavitaMockURLProtocol.response(request, status: 404, body: "{}")
            }
        }
        let kavita = makeClient()
        let client = ServerClient(kavita: kavita, profile: await kavita.profile)

        let series = try await client.wantToReadSeries()

        XCTAssertEqual(series.map(\.key.remoteID), ["286"])
        XCTAssertEqual(series.first?.title, "We Never Learn")
        XCTAssertEqual(series.first?.readingDirection, "RIGHT_TO_LEFT")
        let request = try XCTUnwrap(KavitaMockURLProtocol.requests.first { $0.url?.path == "/api/want-to-read/v2" })
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.queryValue(named: "PageNumber"), "1")
        let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies["/api/want-to-read/v2"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((json["statements"] as? [Any])?.count, 0)
        XCTAssertEqual((json["sortOptions"] as? [String: Any])?["sortField"] as? Int, 1)
    }

    func testWantToReadMembershipAndUpdatesUseSeriesIDs() async throws {
        KavitaMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/want-to-read":
                return KavitaMockURLProtocol.response(request, body: "true")
            default:
                return KavitaMockURLProtocol.response(request, body: "")
            }
        }
        let client = makeClient()

        let included = try await client.isInWantToRead(seriesID: "286")
        try await client.setWantToRead(true, seriesID: "286")
        try await client.setWantToRead(false, seriesID: "286")

        XCTAssertTrue(included)
        let membership = try XCTUnwrap(KavitaMockURLProtocol.requests.first { $0.url?.path == "/api/want-to-read" })
        XCTAssertEqual(membership.url?.queryValue(named: "seriesId"), "286")
        for path in ["/api/want-to-read/add-series", "/api/want-to-read/remove-series"] {
            let body = try XCTUnwrap(KavitaMockURLProtocol.requestBodies[path], path)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["seriesIds"] as? [Int], [286], path)
        }
    }

    func testBulkReadStatusBatchesChaptersPerSeries() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "")
        }
        let client = makeClient()
        let books = [
            makeBook(chapterID: "5", seriesID: "3"),
            makeBook(chapterID: "6", seriesID: "3"),
            makeBook(chapterID: "11", seriesID: "9")
        ]

        try await client.setReadStatus(books: books, read: true)
        try await client.setReadStatus(books: Array(books.prefix(2)), read: false)

        let readBodies = try XCTUnwrap(KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-read"])
        let readJSON = try readBodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        XCTAssertEqual(readJSON.map { $0["seriesId"] as? Int }, [3, 9])
        XCTAssertEqual(readJSON.map { $0["chapterIds"] as? [Int] }, [[5, 6], [11]])
        XCTAssertEqual(readJSON.map { $0["generateReadingSession"] as? Bool }, [true, true])
        let unreadBody = try XCTUnwrap(KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-unread"]?.first)
        let unreadJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: unreadBody) as? [String: Any])
        XCTAssertEqual(unreadJSON["seriesId"] as? Int, 3)
        XCTAssertEqual(unreadJSON["chapterIds"] as? [Int], [5, 6])
        XCTAssertEqual(unreadJSON["volumeIds"] as? [Int], [])
    }

    @MainActor
    func testBulkReadStatusShowsOneToastAndRetainsCompletedCheckpoints() async throws {
        KavitaMockURLProtocol.handler = { request in
            KavitaMockURLProtocol.response(request, body: "")
        }
        let kavita = makeClient()
        let profile = await kavita.profile
        let client = ServerClient(kavita: kavita, profile: profile)
        let books = [
            makeBook(chapterID: "5", seriesID: "3", serverID: profile.id),
            makeBook(chapterID: "6", seriesID: "3", serverID: profile.id)
        ]
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))

        let result = await coordinator.setReadStatus(books: books, read: true, client: client)

        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.appliedBooks.map(\.id), books.map(\.id))
        XCTAssertEqual(KavitaMockURLProtocol.requestBodyLists["/api/Reader/mark-multiple-read"]?.count, 1)
        XCTAssertEqual(coordinator.syncNotice?.operation, .markRead(title: "2 books"))
        XCTAssertEqual(coordinator.syncNotice?.state, .succeeded)
        for book in books {
            XCTAssertEqual(coordinator.savedCheckpoint(for: book.key)?.completed, true)
        }
    }

    func testPageThumbnailRequestUsesZeroBasedKavitaRoute() async throws {
        let request = try await makeClient().pageThumbnailRequest(
            book: makeBook(chapterID: "2350", seriesID: "286"),
            zeroBasedPage: 4
        )

        XCTAssertEqual(request.url?.path, "/api/Reader/thumbnail")
        XCTAssertEqual(request.url?.queryValue(named: "chapterId"), "2350")
        XCTAssertEqual(request.url?.queryValue(named: "pageNum"), "4")
        XCTAssertEqual(request.url?.queryValue(named: "apiKey"), "secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
    }

    private func makeBook(chapterID: String, seriesID: String, serverID: ServerID = ServerID()) -> Book {
        Book(
            key: BookKey(serverID: serverID, remoteID: chapterID),
            seriesKey: SeriesKey(serverID: serverID, remoteID: seriesID),
            title: "Chapter \(chapterID)",
            number: chapterID,
            numberSort: Double(chapterID) ?? 0,
            sizeBytes: 0,
            fileHash: "revision",
            mediaType: "application/zip",
            pageCount: 20,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: .images,
            remoteContext: RemoteBookContext(seriesID: seriesID, volumeID: "4", libraryID: "2", chapterID: chapterID)
        )
    }

    private func makeClient() -> KavitaClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [KavitaMockURLProtocol.self]
        let profile = ServerProfile(
            id: ServerID(),
            name: "Kavita",
            baseURL: URL(string: "https://kavita.example.com")!,
            userID: "1",
            username: "reader",
            isActive: true,
            kind: .kavita
        )
        return KavitaClient(
            profile: profile,
            authKey: "secret",
            deviceID: "device",
            userAgent: "Tsundoku-iOS/Test",
            session: URLSession(configuration: configuration)
        )
    }

    private func makeBook(mediaType: String, serverID: ServerID = ServerID()) -> Book {
        return Book(
            key: BookKey(serverID: serverID, remoteID: "5"),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "3"),
            title: "Book",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "revision",
            mediaType: mediaType,
            pageCount: 10,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: mediaType == "application/epub+zip" ? .epub : .images,
            remoteContext: RemoteBookContext(seriesID: "3", volumeID: "4", libraryID: "2", chapterID: "5")
        )
    }
}

private final class KavitaMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var requestBodies: [String: Data] = [:]
    nonisolated(unsafe) static var requestBodyLists: [String: [Data]] = [:]
    private static let lock = NSLock()

    static func reset() {
        lock.withLock {
            handler = nil
            requests = []
            requestBodies = [:]
            requestBodyLists = [:]
        }
    }

    static func response(
        _ request: URLRequest,
        status: Int = 200,
        headers: [String: String] = [:],
        body: String
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: nil,
            headerFields: headers
        )!
        return (response, Data(body.utf8))
    }

    static func bodyData(for request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var result = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4_096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 4_096)
            guard count > 0 else { break }
            result.append(buffer, count: count)
        }
        return result
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let body = Self.bodyData(for: request)
            let callback = Self.lock.withLock { () -> ((URLRequest) throws -> (HTTPURLResponse, Data))? in
                Self.requests.append(request)
                if let body, let path = request.url?.path {
                    Self.requestBodies[path] = body
                    Self.requestBodyLists[path, default: []].append(body)
                }
                return Self.handler
            }
            let (response, data) = try XCTUnwrap(callback)(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension URL {
    func queryValue(named name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == name })?.value
    }
}

private extension NSLock {
    func withLock<T>(_ operation: () -> T) -> T {
        lock(); defer { unlock() }
        return operation()
    }
}
