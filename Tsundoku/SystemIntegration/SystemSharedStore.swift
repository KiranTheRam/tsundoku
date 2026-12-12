import ActivityKit
import Foundation
import Observation

struct DownloadLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let completedUnitCount: Int
        let totalUnitCount: Int
        let status: String

        var progress: Double {
            guard totalUnitCount > 0 else { return 0 }
            return min(1, max(0, Double(completedUnitCount) / Double(totalUnitCount)))
        }
    }

    let downloadID: String
    let seriesTitle: String
    let bookTitle: String
}

enum TsundokuSharedStore {
    static let appGroupIdentifier = "group.com.kramji12.KomgaReader"
    static let snapshotKey = "tsundoku.system.snapshot.v1"
    static let pendingRouteKey = "tsundoku.system.pending-route.v1"
    static let appearanceKey = "tsundoku.system.appearance.v1"
    static let widgetRefreshURL = URL(string: "tsundoku://widget-refresh")!

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static var containerURL: URL {
        if let shared = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            return shared
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "TsundokuSystemFallback", directoryHint: .isDirectory)
    }

    static var coverDirectory: URL {
        let directory = containerURL.appending(path: "WidgetCovers", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func coverURL(for seriesID: String) -> URL {
        let safeName = seriesID.map { character in
            character.isLetter || character.isNumber || character == "-" ? character : "_"
        }
        return coverDirectory.appending(path: String(safeName) + ".img")
    }

    static func loadSnapshot() -> TsundokuSystemSnapshot {
        guard let data = defaults.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(TsundokuSystemSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot.validatedForSystemUse
    }

    static func saveSnapshot(_ snapshot: TsundokuSystemSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: snapshotKey)
    }

    /// The app's theme and Light/Dark choice, which the widgets draw in.
    static func loadAppearance() -> AppAppearanceSettings {
        defaults.data(forKey: appearanceKey)
            .flatMap { try? JSONDecoder().decode(AppAppearanceSettings.self, from: $0) }
            ?? AppAppearanceSettings()
    }

    static func saveAppearance(_ settings: AppAppearanceSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: appearanceKey)
    }

    static func savePendingRoute(_ request: SystemNavigationRequest) {
        guard request.hasValidPayload else { return }
        guard let data = try? JSONEncoder().encode(request) else { return }
        defaults.set(data, forKey: pendingRouteKey)
    }

    static func pendingRoute() -> SystemNavigationRequest? {
        guard let data = defaults.data(forKey: pendingRouteKey),
              let request = try? JSONDecoder().decode(SystemNavigationRequest.self, from: data),
              request.hasValidPayload else {
            defaults.removeObject(forKey: pendingRouteKey)
            return nil
        }
        return request
    }

    static func clearPendingRoute(id: UUID) {
        guard pendingRoute()?.id == id else { return }
        defaults.removeObject(forKey: pendingRouteKey)
    }
}

struct SystemSeriesSummary: Codable, Hashable, Sendable, Identifiable {
    let serverID: String
    let seriesID: String
    let title: String

    var id: String { "\(serverID):series:\(seriesID)" }
    var coverURL: URL { TsundokuSharedStore.coverURL(for: id) }
    var hasValidNavigationIdentity: Bool {
        UUID(uuidString: serverID) != nil && !seriesID.isEmpty
    }
}

/// Which title leads a Continue Reading card or widget. A book with its own
/// name (a novel in a series) leads, over the series. A numbered label
/// ("Volume 3", "Ch. 12.5") or a book named like its series stays under or
/// behind the series name.
struct ResumeTitles: Equatable, Sendable {
    let primary: String
    let secondary: String?

    static func make(seriesTitle: String, bookTitle: String?, bookNumber: String?) -> ResumeTitles {
        let book = (bookTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if book.isEmpty || sameTitle(book, seriesTitle) {
            return ResumeTitles(primary: seriesTitle, secondary: nil)
        }
        if isNumberedLabel(book, number: bookNumber) {
            return ResumeTitles(primary: seriesTitle, secondary: book)
        }
        return ResumeTitles(primary: book, secondary: seriesTitle)
    }

    /// "Volume 3", "Vol. 3", "Chapter 12.5", "Book 2", "#4" or a bare number.
    static func isNumberedLabel(_ title: String, number: String?) -> Bool {
        if let number, sameTitle(title, number) { return true }
        let pattern = #"^(volume|vol\.?|chapter|ch\.?|book|issue|episode|part|#)?\s*\d+([.,]\d+)?$"#
        return title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(rhs.trimmingCharacters(in: .whitespacesAndNewlines),
                     options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

struct SystemResumeItem: Codable, Hashable, Sendable, Identifiable {
    let serverID: String
    let seriesID: String
    let bookID: String
    let seriesTitle: String
    let bookTitle: String
    let page: Int
    let pageCount: Int
    let readAt: Date
    /// The book's number, so "3" or "Volume 3" stays under the series name.
    /// Nil in items stored before widgets named books like Home.
    var bookNumber: String? = nil
    /// Kavita marks the book complete. Only then does progress read 100%.
    var completed: Bool? = nil

    /// An empty `bookID` marks a series whose resume book is not known yet;
    /// opening it lets the series page choose the book to resume.
    var id: String { bookID.isEmpty ? seriesEntityID : "\(serverID):book:\(bookID)" }
    var seriesEntityID: String { "\(serverID):series:\(seriesID)" }
    /// The book's own cover once the app has cached it, else the series'.
    var coverURL: URL {
        if let bookCoverURL, FileManager.default.fileExists(atPath: bookCoverURL.path) { return bookCoverURL }
        return seriesCoverURL
    }
    var seriesCoverURL: URL { TsundokuSharedStore.coverURL(for: seriesEntityID) }
    /// Where `PosterCache` keeps a book cover (`PosterCache.bookKey`).
    var bookCoverURL: URL? {
        bookID.isEmpty ? nil : TsundokuSharedStore.coverURL(for: "book-\(serverID):book:\(bookID)")
    }
    var titles: ResumeTitles {
        ResumeTitles.make(seriesTitle: seriesTitle, bookTitle: bookTitle, bookNumber: bookNumber)
    }
    var progress: Double {
        if completed == true { return 1 }
        guard pageCount > 0 else { return 0 }
        let fraction = min(1, max(0, Double(page) / Double(pageCount)))
        // As on Home, an open book on its last page is not yet complete.
        return completed == false ? min(fraction, 0.99) : fraction
    }

    var resumeBookID: String? { bookID.isEmpty ? nil : bookID }

    /// "Page 37 of 192", or "In progress" without a known page.
    var progressLabel: String {
        if pageCount > 0 { return "Page \(page) of \(pageCount)" }
        return page > 0 ? "Page \(page)" : "In progress"
    }

    var compactProgressLabel: String {
        if pageCount > 0 { return "p. \(page)/\(pageCount)" }
        return page > 0 ? "p. \(page)" : "In progress"
    }

    /// The second title (the book under a series, or the series under a
    /// book) and the progress, for rows with room for both.
    var detailLabel: String {
        titles.secondary.map { "\($0) · \(progressLabel)" } ?? progressLabel
    }

    var compactDetailLabel: String {
        titles.secondary.map { "\($0) · \(compactProgressLabel)" } ?? compactProgressLabel
    }

    var hasValidNavigationIdentity: Bool {
        UUID(uuidString: serverID) != nil && !seriesID.isEmpty
    }

    var resumeURL: URL {
        guard hasValidNavigationIdentity else { return TsundokuSharedStore.widgetRefreshURL }
        var components = URLComponents()
        components.scheme = "tsundoku"
        components.host = "read"
        components.queryItems = [
            URLQueryItem(name: "server", value: serverID),
            URLQueryItem(name: "series", value: seriesID)
        ] + (bookID.isEmpty ? [] : [URLQueryItem(name: "book", value: bookID)])
        return components.url ?? URL(string: "tsundoku://home")!
    }
}

struct DailyReadingStatistics: Codable, Equatable, Sendable, Identifiable {
    let date: Date
    let pages: Int

    var id: Date { date }
}

struct ReadingStatistics: Codable, Equatable, Sendable {
    let pagesToday: Int
    let pagesThisWeek: Int
    let currentWeek: [DailyReadingStatistics]
    /// Days with reading, from the start of last month, this year or the
    /// last `activityWeeks` weeks (whichever is earliest) to today: enough
    /// for the calendar and Activity widgets. Empty before build 179.
    let recentDays: [DailyReadingStatistics]
    /// The most weeks the Activity widget shows.
    static let activityWeeks = 53
    let goal: Int
    let currentStreak: Int
    let longestStreak: Int

    init(
        pagesToday: Int,
        pagesThisWeek: Int,
        currentWeek: [DailyReadingStatistics] = [],
        recentDays: [DailyReadingStatistics] = [],
        goal: Int = 0,
        currentStreak: Int = 0,
        longestStreak: Int = 0
    ) {
        self.pagesToday = pagesToday
        self.pagesThisWeek = pagesThisWeek
        self.currentWeek = currentWeek
        self.recentDays = recentDays
        self.goal = goal
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
    }

    private enum CodingKeys: String, CodingKey {
        case pagesToday, pagesThisWeek, currentWeek, recentDays, goal, currentStreak, longestStreak
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pagesToday = try values.decode(Int.self, forKey: .pagesToday)
        pagesThisWeek = try values.decode(Int.self, forKey: .pagesThisWeek)
        currentWeek = try values.decodeIfPresent([DailyReadingStatistics].self, forKey: .currentWeek) ?? []
        recentDays = try values.decodeIfPresent([DailyReadingStatistics].self, forKey: .recentDays) ?? []
        goal = try values.decodeIfPresent(Int.self, forKey: .goal) ?? 0
        currentStreak = try values.decodeIfPresent(Int.self, forKey: .currentStreak) ?? 0
        longestStreak = try values.decodeIfPresent(Int.self, forKey: .longestStreak) ?? 0
    }

    /// Pages on a day, from `recentDays` (or this week for older snapshots).
    func pages(on day: Date, calendar: Calendar) -> Int {
        let start = calendar.startOfDay(for: day)
        let days = recentDays.isEmpty ? currentWeek : recentDays
        return days.first { calendar.isDate($0.date, inSameDayAs: start) }?.pages ?? 0
    }

    /// Keep the stored length (which can exceed the calendar's retained
    /// history), but expire it after a missed day even without a new snapshot.
    func activeStreak(on day: Date, calendar: Calendar) -> Int {
        guard currentStreak > 0,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day)) else { return 0 }
        let days = recentDays.isEmpty ? currentWeek : recentDays
        guard let last = days.filter({ $0.pages > 0 }).map({ calendar.startOfDay(for: $0.date) }).max(),
              last == calendar.startOfDay(for: day) || last == yesterday else { return 0 }
        return currentStreak
    }

    static let zero = ReadingStatistics(pagesToday: 0, pagesThisWeek: 0)
}

struct TsundokuSystemSnapshot: Codable, Equatable, Sendable {
    var version = 1
    let series: [SystemSeriesSummary]
    let recentItems: [SystemResumeItem]
    let statistics: ReadingStatistics
    let generatedAt: Date

    static let empty = TsundokuSystemSnapshot(
        series: [],
        recentItems: [],
        statistics: .zero,
        generatedAt: .distantPast
    )

    var validatedForSystemUse: Self {
        Self(
            series: series.filter(\.hasValidNavigationIdentity),
            recentItems: recentItems.filter(\.hasValidNavigationIdentity),
            statistics: statistics,
            generatedAt: generatedAt
        )
    }
}

struct SystemNavigationRequest: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case series
        case search
    }

    let id: UUID
    let kind: Kind
    let serverID: String?
    let seriesID: String?
    let bookID: String?
    let query: String?

    init(
        id: UUID,
        kind: Kind,
        serverID: String?,
        seriesID: String?,
        bookID: String?,
        query: String?
    ) {
        self.id = id
        self.kind = kind
        self.serverID = serverID
        self.seriesID = seriesID
        self.bookID = bookID
        self.query = query
    }

    static func series(serverID: String, seriesID: String, bookID: String? = nil) -> Self {
        Self(
            id: UUID(),
            kind: .series,
            serverID: serverID,
            seriesID: seriesID,
            bookID: bookID,
            query: nil
        )
    }

    static func search(_ query: String) -> Self {
        Self(id: UUID(), kind: .search, serverID: nil, seriesID: nil, bookID: nil, query: query)
    }

    var hasValidPayload: Bool {
        switch kind {
        case .series:
            guard let serverID, UUID(uuidString: serverID) != nil,
                  let seriesID, !seriesID.isEmpty else { return false }
            return true
        case .search:
            return query != nil
        }
    }

    init?(url: URL) {
        guard url.scheme?.caseInsensitiveCompare("tsundoku") == .orderedSame else { return nil }
        let values = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            values.first { $0.name == name }?.value
        }
        switch url.host {
        case "read", "series":
            guard let serverID = value("server"), UUID(uuidString: serverID) != nil,
                  let seriesID = value("series"), !seriesID.isEmpty else { return nil }
            let bookID = value("book").flatMap { $0.isEmpty ? nil : $0 }
            self = .series(serverID: serverID, seriesID: seriesID, bookID: bookID)
        case "search":
            guard let query = value("query") else { return nil }
            self = .search(query)
        default:
            return nil
        }
    }
}

@MainActor @Observable
final class SystemNavigationRouter {
    static let shared = SystemNavigationRouter()

    private(set) var pendingRequest: SystemNavigationRequest?
    var errorMessage: String?

    private init() {}

    func submit(_ request: SystemNavigationRequest) {
        guard pendingRequest?.id != request.id else { return }
        pendingRequest = request
    }

    func complete(_ request: SystemNavigationRequest) {
        guard pendingRequest?.id == request.id else { return }
        pendingRequest = nil
        TsundokuSharedStore.clearPendingRoute(id: request.id)
    }

    func consumeStoredRequest() {
        guard let request = TsundokuSharedStore.pendingRoute() else { return }
        submit(request)
    }
}
