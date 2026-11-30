import Foundation
import XCTest
@testable import Tsundoku

final class DTOTests: XCTestCase {
    override func setUp() {
        super.setUp()
        KomgaMockURLProtocol.reset()
    }

    func testCompleteKomgaSeriesAndReadlistsIncludeBooksBeyondFirstPage() async throws {
        KomgaMockURLProtocol.handler = { request in
            let page = Int(request.url?.queryValue(named: "page") ?? "0") ?? 0
            let start = page * 200
            let books = (start..<min(205, start + 200)).map { index in
                ["id": "b\(index)", "seriesId": "s1", "seriesTitle": "Series", "name": "Book \(index)",
                 "fileHash": "hash", "sizeBytes": 123,
                 "metadata": ["title": "Book \(index)", "number": "\(index)", "numberSort": index],
                 "media": ["mediaType": "application/zip", "pagesCount": 12, "status": "READY"]] as [String: Any]
            }
            let payload: [String: Any] = ["content": books, "number": page, "totalPages": 2,
                                          "totalElements": 205, "last": page == 1]
            let body = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
            return KomgaMockURLProtocol.response(request, body: body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [KomgaMockURLProtocol.self]
        let profile = ServerProfile(id: ServerID(), name: "Komga", baseURL: URL(string: "https://komga.example.com")!,
                                    userID: "reader", username: "reader", isActive: true)
        let client = ServerClient(komga: KomgaClient(profile: profile, apiKey: "test",
                                                    session: URLSession(configuration: configuration)), profile: profile)
        let books = try await client.allBooks(seriesID: "s1")
        XCTAssertEqual(books.count, 205)
        XCTAssertEqual(books.last?.key.remoteID, "b204")
        let readlist = try await client.allReadListBooks(readListID: "list")
        XCTAssertEqual(readlist.count, 205)
        XCTAssertEqual(readlist.last?.key.remoteID, "b204")
        XCTAssertEqual(readlist.last?.remoteContext.sequence, .readingList(readingListID: "list"))
    }

    func testKomgaCombinedDetailsStillLoadsEveryBookPage() async throws {
        KomgaMockURLProtocol.handler = { request in
            if request.url?.path == "/api/v1/series/s1" {
                return KomgaMockURLProtocol.response(request, body: #"{"id":"s1","libraryId":"lib","name":"Series","metadata":{"title":"Series","summary":"Summary","status":"ONGOING","readingDirection":"RIGHT_TO_LEFT","genres":[],"tags":[],"links":[]},"booksCount":201,"booksReadCount":0,"booksInProgressCount":0}"#)
            }
            let page = Int(request.url?.queryValue(named: "page") ?? "0") ?? 0
            let books = (page * 200..<min(201, (page + 1) * 200)).map { index in
                ["id": "b\(index)", "seriesId": "s1", "seriesTitle": "Series", "name": "Book",
                 "fileHash": "hash", "sizeBytes": 123,
                 "metadata": ["title": "Book", "number": "\(index)", "numberSort": index],
                 "media": ["mediaType": "application/zip", "pagesCount": 12, "status": "READY"]] as [String: Any]
            }
            let payload: [String: Any] = ["content": books, "number": page, "totalPages": 2,
                                          "totalElements": 201, "last": page == 1]
            return KomgaMockURLProtocol.response(request, body: String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [KomgaMockURLProtocol.self]
        let profile = ServerProfile(id: ServerID(), name: "Komga", baseURL: URL(string: "https://komga.example.com")!,
                                    userID: "reader", username: "reader", isActive: true)
        let client = ServerClient(komga: KomgaClient(profile: profile, apiKey: "test",
                                                    session: URLSession(configuration: configuration)), profile: profile)
        let value = try await client.seriesDetails(id: "s1")
        XCTAssertEqual(value.series.summary, "Summary")
        XCTAssertEqual(value.books.count, 201)
        XCTAssertEqual(value.books.last?.key.remoteID, "b200")
    }

    func testKomgaServerMessagesRedactAPIKeys() {
        XCTAssertEqual(
            KomgaClient.redact("Rejected secret-key", secret: "secret-key"),
            "Rejected [REDACTED]"
        )
    }

    func testBookDTOProgressDecoding() throws {
        let data = Data(#"{"id":"b1","seriesId":"s1","seriesTitle":"Series","name":"Book","fileHash":"hash","sizeBytes":123,"metadata":{"title":"Volume 1","number":"1","numberSort":1},"media":{"mediaType":"application/zip","pagesCount":12,"status":"READY"},"readProgress":{"page":4,"completed":false,"lastModified":"2026-01-01T12:00:00Z"},"lastModified":"2026-01-01T12:00:00Z"}"#.utf8)
        let dto = try JSONDecoder.komga.decode(KomgaBookDTO.self, from: data)
        let book = dto.domain(serverID: ServerID())
        XCTAssertEqual(book.pageCount, 12)
        XCTAssertEqual(book.readPage, 4)
        XCTAssertNotNil(book.readProgressModifiedAt)
        XCTAssertFalse(book.completed)
        // Older payloads without a library still decode.
        XCTAssertNil(book.remoteContext.libraryID)
        XCTAssertEqual(book.remoteContext.seriesID, "s1")
        XCTAssertEqual(book.remoteContext.chapterID, "b1")
    }

    func testKomgaBookKeepsItsLibraryForDownloadFiltering() throws {
        let data = Data(#"{"id":"b1","seriesId":"s1","libraryId":"lib7","seriesTitle":"Series","name":"Book","fileHash":"hash","sizeBytes":123,"metadata":{"title":"Volume 1","number":"1","numberSort":1},"media":{"mediaType":"application/zip","pagesCount":12,"status":"READY"},"lastModified":"2026-01-01T12:00:00Z"}"#.utf8)
        let book = try JSONDecoder.komga.decode(KomgaBookDTO.self, from: data).domain(serverID: ServerID())
        XCTAssertEqual(book.remoteContext.libraryID, "lib7")
    }

    func testKomgaInProgressSeriesUsesReadStatusAndReadDateSort() async throws {
        KomgaMockURLProtocol.handler = { request in
            KomgaMockURLProtocol.response(
                request,
                body: #"{"content":[{"id":"sao","libraryId":"library","name":"SAO","metadata":{"title":"SAO","summary":"","status":"ONGOING","readingDirection":"LEFT_TO_RIGHT","genres":[],"tags":[],"links":[]},"booksCount":20,"booksReadCount":18,"booksInProgressCount":1}],"number":0,"totalPages":1,"totalElements":1,"last":true}"#
            )
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [KomgaMockURLProtocol.self]
        let profile = ServerProfile(
            id: ServerID(),
            name: "Komga",
            baseURL: URL(string: "https://komga.example.com")!,
            userID: "reader",
            username: "reader",
            isActive: true
        )
        let client = KomgaClient(
            profile: profile,
            apiKey: "secret",
            session: URLSession(configuration: configuration)
        )

        let result = try await client.inProgressSeries(pageSize: 20, libraryID: "library")

        XCTAssertEqual(result.content.map(\.key.remoteID), ["sao"])
        let request = try XCTUnwrap(KomgaMockURLProtocol.request)
        XCTAssertEqual(request.url?.queryValue(named: "sort"), "readDate,desc")
        let body = try XCTUnwrap(KomgaMockURLProtocol.requestBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let condition = try XCTUnwrap(object["condition"] as? [String: Any])
        let allOf = try XCTUnwrap(condition["allOf"] as? [[String: Any]])
        XCTAssertEqual(allOf.count, 2)
        let readStatus = try XCTUnwrap(allOf[0]["readStatus"] as? [String: Any])
        XCTAssertEqual(readStatus["operator"] as? String, "is")
        XCTAssertEqual(readStatus["value"] as? String, "IN_PROGRESS")
        let library = try XCTUnwrap(allOf[1]["libraryId"] as? [String: Any])
        XCTAssertEqual(library["value"] as? String, "library")
    }
}

private final class KomgaMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    nonisolated(unsafe) static var request: URLRequest?
    nonisolated(unsafe) static var requestBody: Data?
    private static let lock = NSLock()

    static func reset() {
        lock.withLock {
            handler = nil
            request = nil
            requestBody = nil
        }
    }

    static func response(
        _ request: URLRequest,
        status: Int = 200,
        body: String
    ) -> (HTTPURLResponse, Data) {
        (
            HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            )!,
            Data(body.utf8)
        )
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
            let callback = Self.lock.withLock { () -> ((URLRequest) throws -> (HTTPURLResponse, Data))? in
                Self.request = request
                Self.requestBody = Self.bodyData(for: request)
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
