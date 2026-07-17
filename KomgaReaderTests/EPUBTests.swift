import Foundation
import XCTest
@testable import KomgaReader

final class EPUBTests: XCTestCase {
    func testHTMLWrappingRemovesScriptsCredentialsAndRewritesResources() throws {
        let fragment = """
        <script>alert('bad')</script>
        <p onclick="bad()">Hello</p>
        <img src="https://kavita.example.com/api/Book/5/book-resources?apiKey=secret&file=Images%2Fcover.jpg">
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        XCTAssertFalse(prepared.html.localizedCaseInsensitiveContains("<script"))
        XCTAssertFalse(prepared.html.contains("onclick"))
        XCTAssertFalse(prepared.html.contains("secret"))
        XCTAssertTrue(prepared.html.contains("tsundoku-resource://remote/"))
        XCTAssertTrue(prepared.html.contains("Content-Security-Policy"))
        let remote = try XCTUnwrap(prepared.resources.values.first)
        XCTAssertFalse(remote.localizedCaseInsensitiveContains("apikey"))
        let components = try XCTUnwrap(URLComponents(string: remote))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "file" })?.value, "Images/cover.jpg")
    }

    func testCustomResourceURLRoundTripsWithoutCredential() throws {
        let remote = URL(string: "https://kavita.example.com/api/Book/5/book-resources?file=font.woff2")!
        let custom = EPUBDocumentBuilder.customResourceURL(for: remote)
        XCTAssertEqual(EPUBDocumentBuilder.remoteURL(from: custom), remote)
    }

    func testResourceSanitizerRejectsCrossOriginAndExecutableURLs() {
        let baseURL = URL(string: "https://kavita.example.com")!
        XCTAssertNil(EPUBResourceReference.sanitized("https://evil.example.com/payload.js", relativeTo: baseURL))
        XCTAssertNil(EPUBResourceReference.sanitized("javascript:alert(1)", relativeTo: baseURL))
        let safe = EPUBResourceReference.sanitized(
            "/api/Book/5/book-resources?apiKey=secret&file=style.css",
            relativeTo: baseURL
        )
        XCTAssertEqual(safe?.query, "file=style.css")

        let kavitaPath = EPUBResourceReference.sanitized(
            "//kavita.example.com/api/book/156/book-resources?apiKey=secret&file=..%2FImages%2FCover.jpg",
            relativeTo: baseURL
        )
        XCTAssertEqual(
            kavitaPath.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQuery },
            "file=..%2FImages%2FCover.jpg"
        )
    }

    func testResourceMIMETypeUsesKavitaFileQuery() throws {
        let remote = try XCTUnwrap(URL(
            string: "https://kavita.example.com/api/book/156/book-resources?file=..%2FImages%2FCover.jpg"
        ))
        XCTAssertEqual(EPUBDocumentBuilder.resourceMIMEType(for: remote), "image/jpeg")

        let font = try XCTUnwrap(URL(
            string: "https://kavita.example.com/api/book/156/book-resources?file=Fonts%2Freader.woff2"
        ))
        XCTAssertEqual(EPUBDocumentBuilder.resourceMIMEType(for: font), "font/woff2")
    }

    func testLegacyBackgroundDescriptorDefaultsToImagePage() throws {
        let serverID = ServerID()
        let current = DownloadTaskDescriptor(serverID: serverID, bookID: "book", page: 4)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any]
        )
        object.removeValue(forKey: "kind")
        object.removeValue(forKey: "resourceURL")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let descriptor = try JSONDecoder().decode(DownloadTaskDescriptor.self, from: legacy)
        XCTAssertEqual(descriptor.kind, .imagePage)
        XCTAssertEqual(descriptor.page, 4)
        XCTAssertNil(descriptor.resourceURL)
    }

    func testOfflineManifestRequiresAllSpinesAndResources() {
        var manifest = EPUBPackageManifest(
            bookID: "book",
            contentRevision: "revision",
            spineCount: 2,
            tableOfContents: [],
            resourceFiles: ["https://example.com/resource": "resource"],
            completedSpineIndexes: [0],
            completedResourceURLs: []
        )
        XCTAssertFalse(manifest.isComplete)
        manifest.completedSpineIndexes.insert(1)
        XCTAssertFalse(manifest.isComplete)
        manifest.completedResourceURLs.insert("https://example.com/resource")
        XCTAssertTrue(manifest.isComplete)
    }

    func testEPUBLocatorRoundTripsThroughCheckpoint() throws {
        let book = Book(
            key: BookKey(serverID: ServerID(), remoteID: "chapter"),
            seriesKey: SeriesKey(serverID: ServerID(), remoteID: "series"),
            title: "EPUB",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "revision",
            mediaType: "application/epub+zip",
            pageCount: 5,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: .epub
        )
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 2, epubLocator: "//body/main[1]/p[4]")
        let decoded = try JSONDecoder().decode(ReadingCheckpoint.self, from: JSONEncoder().encode(checkpoint))
        XCTAssertEqual(decoded.page, 3)
        XCTAssertEqual(decoded.epubLocator, "//body/main[1]/p[4]")
    }
}
