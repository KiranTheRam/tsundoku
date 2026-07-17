import Foundation

struct KomgaServerProfile: Hashable, Codable, Sendable, Identifiable {
    let id: ServerID
    var name: String
    var baseURL: URL
    var userID: String
    var username: String
    var isActive: Bool
}

struct Library: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let unavailable: Bool
}

struct KomgaCollection: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let ordered: Bool
    let seriesIDs: [String]
}

struct KomgaReadList: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let summary: String
    let ordered: Bool
    let bookIDs: [String]
}

struct Series: Hashable, Codable, Sendable, Identifiable {
    let key: SeriesKey
    let libraryID: String
    let title: String
    let summary: String
    let status: String
    let readingDirection: String
    let genres: [String]
    let tags: [String]
    let booksCount: Int
    let booksReadCount: Int
    let booksInProgressCount: Int
    let lastModified: Date?

    var id: String { key.id }
    var unreadCount: Int { max(0, booksCount - booksReadCount) }
    var progress: Double { booksCount == 0 ? 0 : Double(booksReadCount) / Double(booksCount) }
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

    var id: String { key.id }
    var displayTitle: String { title.isEmpty ? "Book \(number)" : title }
}

struct BookPage: Hashable, Codable, Sendable, Identifiable {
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
