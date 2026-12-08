import Foundation

enum ServerKind: String, Codable, Sendable {
    // Keep decoding older CloudKit and Keychain profiles without activating them.
    case retiredKomga = "komga"
    case kavita

    var title: String { rawValue.capitalized }
}

struct ServerProfile: Hashable, Codable, Sendable, Identifiable {
    let id: ServerID
    var name: String
    var baseURL: URL
    var userID: String
    var username: String
    var isActive: Bool
    var kind: ServerKind

    init(
        id: ServerID,
        name: String,
        baseURL: URL,
        userID: String,
        username: String,
        isActive: Bool,
        kind: ServerKind = .kavita
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.userID = userID
        self.username = username
        self.isActive = isActive
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, baseURL, userID, username, isActive, kind
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(ServerID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        baseURL = try values.decode(URL.self, forKey: .baseURL)
        userID = try values.decode(String.self, forKey: .userID)
        username = try values.decode(String.self, forKey: .username)
        isActive = try values.decode(Bool.self, forKey: .isActive)
        kind = try values.decodeIfPresent(ServerKind.self, forKey: .kind) ?? .retiredKomga
    }
}

enum LibraryContentType: String, Codable, Hashable, Sendable {
    case manga
    case other
}

enum AppThemeID: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case defaultTheme = "default"
    case screentone
    case spectrum
    case kissa

    var id: String { rawValue }

    var title: String {
        switch self {
        case .defaultTheme: "Default"
        case .screentone: "Screentone"
        case .spectrum: "Spectrum"
        case .kissa: "Kissa"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct AppAppearanceSettings: Codable, Equatable, Sendable {
    var version = 1
    var theme: AppThemeID = .defaultTheme
    var appearance: AppAppearanceMode = .system

    init(
        theme: AppThemeID = .defaultTheme,
        appearance: AppAppearanceMode = .system
    ) {
        self.theme = theme
        self.appearance = appearance
    }

    private enum CodingKeys: String, CodingKey {
        case version, theme, appearance
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        theme = try values.decodeIfPresent(AppThemeID.self, forKey: .theme) ?? .defaultTheme
        appearance = try values.decodeIfPresent(AppAppearanceMode.self, forKey: .appearance) ?? .system
    }
}

struct Library: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let unavailable: Bool
    let contentType: LibraryContentType?

    init(
        id: String,
        name: String,
        unavailable: Bool,
        contentType: LibraryContentType? = nil
    ) {
        self.id = id
        self.name = name
        self.unavailable = unavailable
        self.contentType = contentType
    }
}

struct CatalogCollection: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let ordered: Bool
    let itemCount: Int
}

struct CatalogReadingList: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let summary: String
    let ordered: Bool
    let itemCount: Int
}

enum BookContentKind: String, Codable, Hashable, Sendable {
    case images
    case epub
}

enum TrackerProgressUnit: String, Codable, Hashable, Sendable {
    case chapter
    case volume
}

enum ReaderSequence: Hashable, Codable, Sendable {
    case series(seriesID: String, volumeID: String?)
    case readingList(readingListID: String)
}

struct RemoteBookContext: Hashable, Codable, Sendable {
    let seriesID: String
    let volumeID: String?
    let libraryID: String?
    let chapterID: String
    let sequence: ReaderSequence
    let readingDirection: String?

    init(
        seriesID: String,
        volumeID: String? = nil,
        libraryID: String? = nil,
        chapterID: String,
        sequence: ReaderSequence? = nil,
        readingDirection: String? = nil
    ) {
        self.seriesID = seriesID
        self.volumeID = volumeID
        self.libraryID = libraryID
        self.chapterID = chapterID
        self.sequence = sequence ?? .series(seriesID: seriesID, volumeID: volumeID)
        self.readingDirection = readingDirection
    }
}

struct Series: Hashable, Codable, Sendable, Identifiable {
    let key: SeriesKey
    let libraryID: String
    let title: String
    let catalogSortTitle: String?
    let summary: String
    let status: String
    let readingDirection: String
    let genres: [String]
    let tags: [String]
    let booksCount: Int
    let booksReadCount: Int
    let booksInProgressCount: Int
    let lastModified: Date?
    let libraryContentType: LibraryContentType?
    let alternateTitles: [String]
    let publicationYear: Int?
    let creators: [String]
    let isHidden: Bool
    /// Pages across every book, as the provider counts them (EPUB sections
    /// for books). Nil for series cached before Tsundoku stored them.
    let pageCount: Int?
    /// Pages read across every book, on the same scale as `pageCount`.
    let pagesRead: Int?

    var id: String { key.id }
    var unreadCount: Int { max(0, booksCount - booksReadCount) }
    /// Kavita's series lists carry no book counts, so a series is recorded as
    /// one book until its details load. Only a real multi-book count earns an
    /// unread badge; otherwise every unread series would show "1".
    var showsUnreadBadge: Bool { booksCount > 1 && unreadCount > 0 }
    var progress: Double { booksCount == 0 ? 0 : Double(booksReadCount) / Double(booksCount) }
    /// How far through the whole series the reader is. Page totals include
    /// partly read books; book counts are the fallback for older caches.
    var readingProgress: Double { ReadingProgressPolicy.series(self) }

    init(
        key: SeriesKey,
        libraryID: String,
        title: String,
        catalogSortTitle: String? = nil,
        summary: String,
        status: String,
        readingDirection: String,
        genres: [String],
        tags: [String],
        booksCount: Int,
        booksReadCount: Int,
        booksInProgressCount: Int,
        lastModified: Date?,
        libraryContentType: LibraryContentType? = nil,
        alternateTitles: [String] = [],
        publicationYear: Int? = nil,
        creators: [String] = [],
        isHidden: Bool = false,
        pageCount: Int? = nil,
        pagesRead: Int? = nil
    ) {
        self.key = key
        self.libraryID = libraryID
        self.title = title
        self.catalogSortTitle = catalogSortTitle
        self.summary = summary
        self.status = status
        self.readingDirection = readingDirection
        self.genres = genres
        self.tags = tags
        self.booksCount = booksCount
        self.booksReadCount = booksReadCount
        self.booksInProgressCount = booksInProgressCount
        self.lastModified = lastModified
        self.libraryContentType = libraryContentType
        self.alternateTitles = alternateTitles
        self.publicationYear = publicationYear
        self.creators = creators
        self.isHidden = isHidden
        self.pageCount = pageCount
        self.pagesRead = pagesRead
    }

    private enum CodingKeys: String, CodingKey {
        case key, libraryID, title, catalogSortTitle, summary, status, readingDirection, genres, tags
        case booksCount, booksReadCount, booksInProgressCount, lastModified, libraryContentType
        case alternateTitles, publicationYear, creators, isHidden, pageCount, pagesRead
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(SeriesKey.self, forKey: .key)
        libraryID = try values.decode(String.self, forKey: .libraryID)
        title = try values.decode(String.self, forKey: .title)
        catalogSortTitle = try values.decodeIfPresent(String.self, forKey: .catalogSortTitle)
        summary = try values.decode(String.self, forKey: .summary)
        status = try values.decode(String.self, forKey: .status)
        readingDirection = try values.decode(String.self, forKey: .readingDirection)
        genres = try values.decode([String].self, forKey: .genres)
        tags = try values.decode([String].self, forKey: .tags)
        booksCount = try values.decode(Int.self, forKey: .booksCount)
        booksReadCount = try values.decode(Int.self, forKey: .booksReadCount)
        booksInProgressCount = try values.decode(Int.self, forKey: .booksInProgressCount)
        lastModified = try values.decodeIfPresent(Date.self, forKey: .lastModified)
        libraryContentType = try values.decodeIfPresent(LibraryContentType.self, forKey: .libraryContentType)
        alternateTitles = try values.decodeIfPresent([String].self, forKey: .alternateTitles) ?? []
        publicationYear = try values.decodeIfPresent(Int.self, forKey: .publicationYear)
        creators = try values.decodeIfPresent([String].self, forKey: .creators) ?? []
        isHidden = try values.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        pageCount = try values.decodeIfPresent(Int.self, forKey: .pageCount)
        pagesRead = try values.decodeIfPresent(Int.self, forKey: .pagesRead)
    }
}

/// Fractions shown by cover progress bars and detail headers.
enum ReadingProgressPolicy {
    static func series(_ series: Series) -> Double {
        if let pageCount = series.pageCount, pageCount > 0, let pagesRead = series.pagesRead {
            let fraction = clamp(Double(pagesRead) / Double(pageCount))
            // Unfinished books must not round the series up to complete.
            return series.booksReadCount < series.booksCount ? min(fraction, 0.99) : fraction
        }
        return clamp(series.progress)
    }

    /// Only a completed book reads as 100%. An open book on its last page
    /// (or a one-section EPUB) stays just below.
    static func book(_ book: Book) -> Double {
        if book.completed { return 1 }
        guard let page = book.readPage else { return 0 }
        return min(0.99, clamp(Double(page) / Double(max(1, book.pageCount))))
    }

    /// Whole percent for a cover label: never 0% once reading has started,
    /// never 100% before it is complete.
    static func percentLabel(_ fraction: Double) -> String {
        let value = clamp(fraction)
        let percent: Int
        if value >= 1 {
            percent = 100
        } else {
            percent = min(99, max(1, Int((value * 100).rounded())))
        }
        return "\(percent)%"
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}

enum SeriesCatalogOrdering {
    static func sorted(_ values: [Series]) -> [Series] {
        values.sorted(by: areInIncreasingOrder)
    }

    static func areInIncreasingOrder(_ lhs: Series, _ rhs: Series) -> Bool {
        let left = effectiveTitle(for: lhs)
        let right = effectiveTitle(for: rhs)
        let order = left.localizedStandardCompare(right)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.id < rhs.id
    }

    static func effectiveTitle(for series: Series) -> String {
        if let catalogSortTitle = series.catalogSortTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !catalogSortTitle.isEmpty {
            return catalogSortTitle
        }
        return effectiveTitle(series.title)
    }

    /// A title without a leading English article, as the catalog sorts it.
    static func effectiveTitle(_ value: String) -> String {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for article in ["the ", "an ", "a "] where title.lowercased().hasPrefix(article) {
            return String(title.dropFirst(article.count))
        }
        return title
    }
}

struct Book: Hashable, Codable, Sendable, Identifiable {
    let key: BookKey
    let seriesKey: SeriesKey
    let title: String
    let number: String
    let numberSort: Double
    let sizeBytes: Int64
    let fileHash: String
    let mediaType: String
    let pageCount: Int
    let readPage: Int?
    let completed: Bool
    let readProgressModifiedAt: Date?
    let lastModified: Date?
    let contentKind: BookContentKind
    let remoteContext: RemoteBookContext
    let contentRevision: String
    let trackerProgressUnit: TrackerProgressUnit
    let trackerFileName: String?
    let trackerIsSpecial: Bool?

    var id: String { key.id }
    var displayTitle: String { title.isEmpty ? "Book \(number)" : title }
    var readingProgress: Double { ReadingProgressPolicy.book(self) }

    init(
        key: BookKey,
        seriesKey: SeriesKey,
        title: String,
        number: String,
        numberSort: Double,
        sizeBytes: Int64,
        fileHash: String,
        mediaType: String,
        pageCount: Int,
        readPage: Int?,
        completed: Bool,
        readProgressModifiedAt: Date?,
        lastModified: Date?,
        contentKind: BookContentKind = .images,
        remoteContext: RemoteBookContext? = nil,
        contentRevision: String? = nil,
        trackerProgressUnit: TrackerProgressUnit = .chapter,
        trackerFileName: String? = nil,
        trackerIsSpecial: Bool? = nil
    ) {
        self.key = key
        self.seriesKey = seriesKey
        self.title = title
        self.number = number
        self.numberSort = numberSort
        self.sizeBytes = sizeBytes
        self.fileHash = fileHash
        self.mediaType = mediaType
        self.pageCount = pageCount
        self.readPage = readPage
        self.completed = completed
        self.readProgressModifiedAt = readProgressModifiedAt
        self.lastModified = lastModified
        self.contentKind = contentKind
        self.remoteContext = remoteContext ?? RemoteBookContext(
            seriesID: seriesKey.remoteID,
            chapterID: key.remoteID
        )
        self.contentRevision = contentRevision ?? fileHash
        self.trackerProgressUnit = trackerProgressUnit
        self.trackerFileName = trackerFileName
        self.trackerIsSpecial = trackerIsSpecial
    }

    private enum CodingKeys: String, CodingKey {
        case key, seriesKey, title, number, numberSort, sizeBytes, fileHash, mediaType
        case pageCount, readPage, completed, readProgressModifiedAt, lastModified
        case contentKind, remoteContext, contentRevision, trackerProgressUnit, trackerFileName, trackerIsSpecial
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(BookKey.self, forKey: .key)
        seriesKey = try values.decode(SeriesKey.self, forKey: .seriesKey)
        title = try values.decode(String.self, forKey: .title)
        number = try values.decode(String.self, forKey: .number)
        numberSort = try values.decode(Double.self, forKey: .numberSort)
        sizeBytes = try values.decode(Int64.self, forKey: .sizeBytes)
        fileHash = try values.decode(String.self, forKey: .fileHash)
        mediaType = try values.decode(String.self, forKey: .mediaType)
        pageCount = try values.decode(Int.self, forKey: .pageCount)
        readPage = try values.decodeIfPresent(Int.self, forKey: .readPage)
        completed = try values.decode(Bool.self, forKey: .completed)
        readProgressModifiedAt = try values.decodeIfPresent(Date.self, forKey: .readProgressModifiedAt)
        lastModified = try values.decodeIfPresent(Date.self, forKey: .lastModified)
        contentKind = try values.decodeIfPresent(BookContentKind.self, forKey: .contentKind) ?? .images
        remoteContext = try values.decodeIfPresent(RemoteBookContext.self, forKey: .remoteContext)
            ?? RemoteBookContext(seriesID: seriesKey.remoteID, chapterID: key.remoteID)
        contentRevision = try values.decodeIfPresent(String.self, forKey: .contentRevision) ?? fileHash
        trackerProgressUnit = try values.decodeIfPresent(TrackerProgressUnit.self, forKey: .trackerProgressUnit) ?? .chapter
        trackerFileName = try values.decodeIfPresent(String.self, forKey: .trackerFileName)
        trackerIsSpecial = try values.decodeIfPresent(Bool.self, forKey: .trackerIsSpecial)
    }

    func withSequence(_ sequence: ReaderSequence) -> Book {
        Book(
            key: key,
            seriesKey: seriesKey,
            title: title,
            number: number,
            numberSort: numberSort,
            sizeBytes: sizeBytes,
            fileHash: fileHash,
            mediaType: mediaType,
            pageCount: pageCount,
            readPage: readPage,
            completed: completed,
            readProgressModifiedAt: readProgressModifiedAt,
            lastModified: lastModified,
            contentKind: contentKind,
            remoteContext: RemoteBookContext(
                seriesID: remoteContext.seriesID,
                volumeID: remoteContext.volumeID,
                libraryID: remoteContext.libraryID,
                chapterID: remoteContext.chapterID,
                sequence: sequence,
                readingDirection: remoteContext.readingDirection
            ),
            contentRevision: contentRevision,
            trackerProgressUnit: trackerProgressUnit,
            trackerFileName: trackerFileName,
            trackerIsSpecial: trackerIsSpecial
        )
    }

    func withCatalogLabel(from catalogBook: Book) -> Book {
        guard key == catalogBook.key else { return self }
        return Book(
            key: key,
            seriesKey: seriesKey,
            title: catalogBook.title,
            number: catalogBook.number,
            numberSort: catalogBook.numberSort,
            sizeBytes: sizeBytes,
            fileHash: fileHash,
            mediaType: mediaType,
            pageCount: pageCount,
            readPage: readPage,
            completed: completed,
            readProgressModifiedAt: readProgressModifiedAt,
            lastModified: lastModified,
            contentKind: contentKind,
            remoteContext: remoteContext,
            contentRevision: contentRevision,
            trackerProgressUnit: catalogBook.trackerProgressUnit,
            trackerFileName: catalogBook.trackerFileName ?? trackerFileName,
            trackerIsSpecial: catalogBook.trackerIsSpecial ?? trackerIsSpecial
        )
    }
}

struct BookPage: Hashable, Codable, Sendable, Identifiable {
    /// Provider-neutral page identity. This is always one-based; request
    /// adapters convert to a provider's wire indexing at the network boundary.
    let number: Int
    let fileName: String
    let mediaType: String
    let width: Int?
    let height: Int?
    let sizeBytes: Int64?

    var id: Int { number }
    var aspectRatio: Double {
        guard let width, let height, height > 0 else { return 0.7 }
        return Double(width) / Double(height)
    }
    var isWide: Bool { aspectRatio > 1.2 }
}

struct PageResult<Element: Sendable>: Sendable {
    let content: [Element]
    let page: Int
    let totalPages: Int
    let totalElements: Int
    let isLast: Bool
}

enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)
}
