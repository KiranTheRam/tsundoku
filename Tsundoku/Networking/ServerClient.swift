import Foundation

struct ServerCapabilities: Hashable, Sendable {
    let supportsEPUB: Bool
    let supportsPasswordLogin: Bool
    let collectionsAreLibraryScoped: Bool
    let readingListsAreLibraryScoped: Bool
    let regressionRequiresReset: Bool
    let supportsSeriesReadStatus: Bool
    let supportsWantToRead: Bool
    /// Kavita renders a chapter's complete page-thumbnail set on the first
    /// thumbnail request. Let that request finish before fanning out.
    let pageThumbnailsNeedWarmup: Bool
}

enum ServerClientError: LocalizedError, Equatable {
    case mismatchedServer
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .mismatchedServer:
            "This item belongs to a different server than the active connection."
        case .unsupported(let message): message
        }
    }
}

struct ServerClient: Sendable {
    private enum Backend: Sendable {
        case komga(KomgaClient)
        case kavita(KavitaClient)
    }

    let profile: ServerProfile
    private let backend: Backend

    init(komga: KomgaClient, profile: ServerProfile) {
        self.profile = profile
        backend = .komga(komga)
    }

    init(kavita: KavitaClient, profile: ServerProfile) {
        self.profile = profile
        backend = .kavita(kavita)
    }

    var kind: ServerKind { profile.kind }
    var providerName: String { profile.kind.title }

    var capabilities: ServerCapabilities {
        switch kind {
        case .komga:
            ServerCapabilities(
                supportsEPUB: false,
                supportsPasswordLogin: true,
                collectionsAreLibraryScoped: true,
                readingListsAreLibraryScoped: true,
                regressionRequiresReset: true,
                supportsSeriesReadStatus: false,
                supportsWantToRead: false,
                pageThumbnailsNeedWarmup: false
            )
        case .kavita:
            ServerCapabilities(
                supportsEPUB: true,
                supportsPasswordLogin: false,
                collectionsAreLibraryScoped: false,
                readingListsAreLibraryScoped: false,
                regressionRequiresReset: false,
                supportsSeriesReadStatus: true,
                supportsWantToRead: true,
                pageThumbnailsNeedWarmup: true
            )
        }
    }

    func libraries() async throws -> [Library] {
        switch backend {
        case .komga(let client): try await client.libraries()
        case .kavita(let client): try await client.libraries()
        }
    }

    func collections(page: Int = 0, pageSize: Int = 100, libraryID: String? = nil) async throws -> PageResult<CatalogCollection> {
        switch backend {
        case .komga(let client): try await client.collections(page: page, pageSize: pageSize, libraryID: libraryID)
        case .kavita(let client): try await client.collections(page: page, pageSize: pageSize)
        }
    }

    func collectionSeries(collectionID: String, page: Int = 0, pageSize: Int = 100) async throws -> PageResult<Series> {
        switch backend {
        case .komga(let client): try await client.collectionSeries(collectionID: collectionID, page: page, pageSize: pageSize)
        case .kavita(let client): try await client.collectionSeries(collectionID: collectionID, page: page, pageSize: pageSize)
        }
    }

    func readLists(page: Int = 0, pageSize: Int = 100, libraryID: String? = nil) async throws -> PageResult<CatalogReadingList> {
        switch backend {
        case .komga(let client): try await client.readLists(page: page, pageSize: pageSize, libraryID: libraryID)
        case .kavita(let client): try await client.readLists(page: page, pageSize: pageSize)
        }
    }

    func readListBooks(readListID: String, page: Int = 0, pageSize: Int = 200) async throws -> PageResult<Book> {
        switch backend {
        case .komga(let client):
            let page = try await client.readListBooks(readListID: readListID, page: page, pageSize: pageSize)
            return PageResult(
                content: page.content.map { $0.withSequence(.readingList(readingListID: readListID)) },
                page: page.page,
                totalPages: page.totalPages,
                totalElements: page.totalElements,
                isLast: page.isLast
            )
        case .kavita(let client): return try await client.readListBooks(readListID: readListID, page: page, pageSize: pageSize)
        }
    }

    func series(
        page: Int = 0,
        pageSize: Int = 40,
        libraryID: String? = nil,
        search: String? = nil,
        sort: String = "metadata.titleSort,asc"
    ) async throws -> PageResult<Series> {
        switch backend {
        case .komga(let client): try await client.series(page: page, pageSize: pageSize, libraryID: libraryID, search: search, sort: sort)
        case .kavita(let client): try await client.series(page: page, pageSize: pageSize, libraryID: libraryID, search: search)
        }
    }

    func updatedSeries(page: Int = 0, pageSize: Int = 24, libraryID: String? = nil) async throws -> PageResult<Series> {
        switch backend {
        case .komga(let client): try await client.updatedSeries(page: page, pageSize: pageSize, libraryID: libraryID)
        case .kavita(let client): try await client.updatedSeries(page: page, pageSize: pageSize, libraryID: libraryID)
        }
    }

    func inProgressSeries(page: Int = 0, pageSize: Int = 20, libraryID: String? = nil) async throws -> PageResult<Series> {
        switch backend {
        case .komga(let client): try await client.inProgressSeries(page: page, pageSize: pageSize, libraryID: libraryID)
        case .kavita(let client): try await client.inProgressSeries(page: page, pageSize: pageSize, libraryID: libraryID)
        }
    }

    func series(id: String) async throws -> Series {
        switch backend {
        case .komga(let client): try await client.series(id: id)
        case .kavita(let client): try await client.series(id: id)
        }
    }

    /// Resolves a small ordered set for Home rails. Kavita has a native batch
    /// endpoint; Komga keeps its inexpensive single-request lookups concurrent.
    func series(ids: [String]) async -> [Series] {
        switch backend {
        case .kavita(let client):
            return (try? await client.series(ids: ids)) ?? []
        case .komga(let client):
            return await withTaskGroup(of: (Int, Series?).self, returning: [Series].self) { group in
                for (index, id) in ids.enumerated() {
                    group.addTask {
                        guard !Task.isCancelled else { return (index, nil) }
                        return (index, try? await client.series(id: id))
                    }
                }
                var values: [(Int, Series)] = []
                for await (index, series) in group {
                    if let series { values.append((index, series)) }
                }
                return values.sorted { $0.0 < $1.0 }.map(\.1)
            }
        }
    }

    func seriesDetails(id: String) async throws -> (series: Series, books: [Book]) {
        switch backend {
        case .kavita(let client):
            return try await client.seriesDetails(id: id)
        case .komga:
            async let series = series(id: id)
            async let books = allBooks(seriesID: id)
            return try await (series, books)
        }
    }

    func books(seriesID: String, page: Int = 0, pageSize: Int = 200) async throws -> PageResult<Book> {
        switch backend {
        case .komga(let client): try await client.books(seriesID: seriesID, page: page, pageSize: pageSize)
        case .kavita(let client): try await client.books(seriesID: seriesID, page: page, pageSize: pageSize)
        }
    }

    /// Kavita already returns the complete series/readlist in one response;
    /// avoid fetching and decoding that same response once per local slice.
    func allBooks(seriesID: String) async throws -> [Book] {
        if case .kavita(let client) = backend {
            return try await client.books(seriesID: seriesID, pageSize: Int.max).content
        }
        return try await CatalogPagination.loadAll { page in
            try await books(seriesID: seriesID, page: page)
        }
    }

    func allCollections(libraryID: String?) async throws -> [CatalogCollection] {
        if case .kavita(let client) = backend {
            return try await client.collections(pageSize: Int.max).content
        }
        return try await CatalogPagination.loadAll { page in
            try await collections(page: page, libraryID: libraryID)
        }
    }

    func allCollectionSeries(collectionID: String) async throws -> [Series] {
        try await CatalogPagination.loadAll { page in
            try await collectionSeries(collectionID: collectionID, page: page)
        }
    }

    func allReadLists(libraryID: String?) async throws -> [CatalogReadingList] {
        try await CatalogPagination.loadAll { page in
            try await readLists(page: page, libraryID: libraryID)
        }
    }

    func allReadListBooks(readListID: String) async throws -> [Book] {
        if case .kavita(let client) = backend {
            return try await client.readListBooks(readListID: readListID, pageSize: Int.max).content
        }
        return try await CatalogPagination.loadAll { page in
            try await readListBooks(readListID: readListID, page: page)
        }
    }

    func book(id: String) async throws -> Book {
        switch backend {
        case .komga(let client): try await client.book(id: id)
        case .kavita(let client): try await client.book(id: id)
        }
    }

    func adjacentBook(from book: Book, next: Bool) async throws -> Book {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga(let client): try await client.adjacentBook(from: book.key.remoteID, next: next)
        case .kavita(let client): try await client.adjacentBook(from: book, next: next)
        }
    }

    func pages(book: Book) async throws -> [BookPage] {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga(let client): try await client.pages(bookID: book.key.remoteID)
        case .kavita(let client): try await client.pages(book: book)
        }
    }

    private func posterData(seriesID: String) async throws -> Data {
        switch backend {
        case .komga(let client): try await client.posterData(seriesID: seriesID)
        case .kavita(let client): try await client.posterData(seriesID: seriesID)
        }
    }

    func posterData(for series: Series) async throws -> Data {
        try validateServerOwnership(series.key.serverID)
        return try await posterData(seriesID: series.key.remoteID)
    }

    func pageRequest(book: Book, zeroBasedPage: Int) async throws -> URLRequest {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga(let client):
            try await client.authenticatedRequest(
                path: "api/v1/books/\(book.key.remoteID)/pages/\(zeroBasedPage)",
                queryItems: [.init(name: "zero_based", value: "true")],
                accept: "image/*"
            )
        case .kavita(let client): try await client.pageRequest(book: book, zeroBasedPage: zeroBasedPage)
        }
    }

    func pageThumbnailRequest(book: Book, zeroBasedPage: Int) async throws -> URLRequest {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga(let client):
            // Komga's page-thumbnail route has no zero-based option.
            try await client.authenticatedRequest(
                path: "api/v1/books/\(book.key.remoteID)/pages/\(zeroBasedPage + 1)/thumbnail",
                accept: "image/*"
            )
        case .kavita(let client): try await client.pageThumbnailRequest(book: book, zeroBasedPage: zeroBasedPage)
        }
    }

    /// A server outage must not hold a local package behind long transport retries.
    func downloadedBookProgress(for book: Book) async -> RemoteProgress? {
        await OfflineResumeLookup.value { try await remoteProgress(for: book) }
    }

    func downloadedBookMetadata(for book: Book) async -> Book? {
        await OfflineResumeLookup.value { try await self.book(id: book.key.remoteID) }
    }

    func remoteProgress(for book: Book) async throws -> RemoteProgress {
        try validateServerOwnership(book.key.serverID)
        switch backend {
        case .komga(let client):
            let remote = try await client.book(id: book.key.remoteID)
            return RemoteProgress(
                position: remote.readPage,
                completed: remote.completed,
                modifiedAt: remote.readProgressModifiedAt,
                epubLocator: nil
            )
        case .kavita(let client): return try await client.remoteProgress(for: book)
        }
    }

    func markProgress(book: Book, position: Int, completed: Bool = false, locator: String? = nil) async throws {
        try validateServerOwnership(book.key.serverID)
        switch backend {
        case .komga(let client): try await client.markProgress(bookID: book.key.remoteID, page: position, completed: completed)
        case .kavita(let client): try await client.markProgress(book: book, position: position, completed: completed, locator: locator)
        }
    }

    func markRead(book: Book) async throws {
        try validateServerOwnership(book.key.serverID)
        switch backend {
        case .komga(let client): try await client.markProgress(bookID: book.key.remoteID, page: book.pageCount, completed: true)
        case .kavita(let client): try await client.markRead(book: book)
        }
    }

    func markUnread(book: Book) async throws {
        try validateServerOwnership(book.key.serverID)
        switch backend {
        case .komga(let client): try await client.markUnread(bookID: book.key.remoteID)
        case .kavita(let client): try await client.markUnread(book: book)
        }
    }

    /// Applies one explicit read state to several books. Report each confirmed
    /// subset before starting the next request so a partial failure (or app
    /// termination) cannot leave acknowledged books with stale local progress.
    func setReadStatus(
        books: [Book],
        read: Bool,
        onApplied: @MainActor @Sendable ([Book]) async -> Void = { _ in }
    ) async throws {
        for book in books { try validateServerOwnership(book.key.serverID) }
        switch backend {
        case .komga(let client):
            for book in books {
                try Task.checkCancellation()
                if read {
                    try await client.markProgress(bookID: book.key.remoteID, page: book.pageCount, completed: true)
                } else {
                    try await client.markUnread(bookID: book.key.remoteID)
                }
                await onApplied([book])
            }
        case .kavita(let client):
            try await client.setReadStatus(books: books, read: read, onApplied: onApplied)
        }
    }

    func wantToReadSeries() async throws -> [Series] {
        switch backend {
        case .komga:
            throw ServerClientError.unsupported("Want to Read is available only for Kavita.")
        case .kavita(let client):
            return try await CatalogPagination.loadAll { page in
                try await client.wantToReadSeries(page: page)
            }
        }
    }

    func isInWantToRead(_ series: Series) async throws -> Bool {
        try validateServerOwnership(series.key.serverID)
        switch backend {
        case .komga:
            throw ServerClientError.unsupported("Want to Read is available only for Kavita.")
        case .kavita(let client):
            return try await client.isInWantToRead(seriesID: series.key.remoteID)
        }
    }

    func setWantToRead(_ included: Bool, series: Series) async throws {
        try validateServerOwnership(series.key.serverID)
        switch backend {
        case .komga:
            throw ServerClientError.unsupported("Want to Read is available only for Kavita.")
        case .kavita(let client):
            try await client.setWantToRead(included, seriesID: series.key.remoteID)
        }
    }

    func setReadStatus(series: Series, read: Bool) async throws {
        try validateServerOwnership(series.key.serverID)
        switch backend {
        case .komga:
            throw ServerClientError.unsupported("Komga series-level read status is not supported.")
        case .kavita(let client):
            try await client.setReadStatus(seriesID: series.key.remoteID, read: read)
        }
    }

    func epubInfo(book: Book) async throws -> KavitaBookInfoDTO {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga: throw ServerClientError.unsupported("Komga does not expose prepared EPUB content.")
        case .kavita(let client): try await client.epubInfo(book: book)
        }
    }

    func epubTableOfContents(book: Book) async throws -> [EPUBTableOfContentsItem] {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga: throw ServerClientError.unsupported("Komga does not expose prepared EPUB content.")
        case .kavita(let client): try await client.epubTableOfContents(book: book)
        }
    }

    func epubPage(book: Book, index: Int) async throws -> String {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga: throw ServerClientError.unsupported("Komga does not expose prepared EPUB content.")
        case .kavita(let client): try await client.epubPage(book: book, index: index)
        }
    }

    func epubPageRequest(book: Book, index: Int) async throws -> URLRequest {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga: throw ServerClientError.unsupported("Komga does not expose prepared EPUB content.")
        case .kavita(let client): try await client.epubPageRequest(book: book, index: index)
        }
    }

    func epubResourceRequest(book: Book, reference: String) async throws -> URLRequest {
        try validateServerOwnership(book.key.serverID)
        return switch backend {
        case .komga: throw ServerClientError.unsupported("Komga does not expose prepared EPUB content.")
        case .kavita(let client): try await client.epubResourceRequest(book: book, reference: reference)
        }
    }

    func data(for request: URLRequest) async throws -> Data {
        switch backend {
        case .komga: throw ServerClientError.unsupported("This resource request is unavailable for Komga.")
        case .kavita(let client): try await client.data(for: request)
        }
    }

    private func validateServerOwnership(_ serverID: ServerID) throws {
        guard serverID == profile.id else { throw ServerClientError.mismatchedServer }
    }
}

/// Follow provider pagination without silently truncating a catalog or looping
/// forever when a server repeats a page or returns an empty non-final page.
enum CatalogPagination {
    static func loadAll<Element: Sendable>(
        load: (Int) async throws -> PageResult<Element>
    ) async throws -> [Element] {
        var values: [Element] = []
        var page = 0
        while true {
            try Task.checkCancellation()
            let result = try await load(page)
            try Task.checkCancellation()
            guard result.page == page, result.isLast || !result.content.isEmpty else {
                throw ServerClientError.unsupported("The server returned inconsistent catalog pages. Please refresh and try again.")
            }
            values.append(contentsOf: result.content)
            if result.isLast { return values }
            page += 1
        }
    }
}


private enum OfflineResumeLookup {
    static func value<Value: Sendable>(_ operation: @escaping @Sendable () async throws -> Value) async -> Value? {
        try? await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(2))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next()
        }
    }
}
