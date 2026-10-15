import Foundation

enum TrackerService: String, Codable, CaseIterable, Identifiable, Sendable {
    case aniList
    case myAnimeList
    var id: String { rawValue }
    var title: String { self == .aniList ? "AniList" : "MyAnimeList" }
}

struct TrackerMedia: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let title: String
    let alternateTitle: String?
    let total: Int?
    let nativeTitle: String?
    let alternateTitles: [String]
    let coverURL: URL?
    let year: Int?
    let format: String?
    let status: String?
    let chapterCount: Int?
    let volumeCount: Int?
    let siteURL: URL?
    let authors: [String]

    init(
        id: Int,
        title: String,
        alternateTitle: String?,
        total: Int?,
        nativeTitle: String? = nil,
        alternateTitles: [String] = [],
        coverURL: URL? = nil,
        year: Int? = nil,
        format: String? = nil,
        status: String? = nil,
        chapterCount: Int? = nil,
        volumeCount: Int? = nil,
        siteURL: URL? = nil,
        authors: [String] = []
    ) {
        self.id = id
        self.title = title
        self.alternateTitle = alternateTitle
        self.total = total
        self.nativeTitle = nativeTitle
        self.alternateTitles = alternateTitles
        self.coverURL = coverURL
        self.year = year
        self.format = format
        self.status = status
        self.chapterCount = chapterCount ?? total
        self.volumeCount = volumeCount
        self.siteURL = siteURL
        self.authors = authors
    }

    var allTitles: [String] {
        var seen = Set<String>()
        return ([title, alternateTitle, nativeTitle].compactMap { $0 } + alternateTitles)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

enum TrackerFailureKind: String, Codable, Sendable {
    case authentication
    case rateLimit
    case transient
    case validation
    case permanent

    var retriesAutomatically: Bool { self == .rateLimit || self == .transient }
}

enum TrackerClientError: LocalizedError, Sendable {
    case notConfigured(String)
    case invalidResponse
    case authentication(String)
    case rateLimited(Date?)
    case transient(String)
    case validation(String)
    case permanent(String)
    case service(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let service):
            "\(service) sign-in is not configured in this build. A custom Client ID can be added under Advanced."
        case .invalidResponse:
            "The tracker returned an invalid response."
        case .authentication(let message), .transient(let message), .validation(let message),
             .permanent(let message), .service(let message):
            sanitizeTrackerMessage(message)
        case .rateLimited(let date):
            date.map { "Tracker rate limited until \($0.formatted())." } ?? "Tracker rate limited the request."
        }
    }

    var failureKind: TrackerFailureKind {
        switch self {
        case .authentication, .notConfigured: .authentication
        case .rateLimited: .rateLimit
        case .invalidResponse, .transient: .transient
        case .validation: .validation
        case .permanent, .service: .permanent
        }
    }
}

struct TrackerIdentity: Codable, Equatable, Sendable {
    let id: Int
    let name: String
}

struct TrackerAccountSession: Codable, Equatable, Sendable {
    let identity: TrackerIdentity
    let verifiedAt: Date
    let expiresAt: Date?
}

enum TrackerConnectionState: Equatable, Sendable {
    case notConfigured
    case signedOut
    case checking(TrackerIdentity?)
    case connecting
    case connected(TrackerAccountSession)
    case reconnectRequired(TrackerIdentity?, String)
    case temporarilyUnavailable(TrackerIdentity?, String)
    case rateLimited(TrackerIdentity?, Date)

    var identity: TrackerIdentity? {
        switch self {
        case .connected(let session): session.identity
        case .checking(let identity),
             .reconnectRequired(let identity, _),
             .temporarilyUnavailable(let identity, _),
             .rateLimited(let identity, _): identity
        case .notConfigured, .signedOut, .connecting: nil
        }
    }

    var lastSuccessfulCheck: Date? {
        if case .connected(let session) = self { return session.verifiedAt }
        return nil
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

enum TrackerListStatus: String, Codable, Equatable, Sendable {
    case current = "CURRENT"
    case completed = "COMPLETED"
    case planning = "PLANNING"
    case paused = "PAUSED"
    case dropped = "DROPPED"

    init(serviceValue: String) {
        switch serviceValue.uppercased() {
        case "COMPLETED": self = .completed
        case "PLANNING", "PLAN_TO_READ": self = .planning
        case "PAUSED", "ON_HOLD": self = .paused
        case "DROPPED": self = .dropped
        default: self = .current
        }
    }

    var aniListValue: String { rawValue }

    var myAnimeListValue: String {
        switch self {
        case .current: "reading"
        case .completed: "completed"
        case .planning: "plan_to_read"
        case .paused: "on_hold"
        case .dropped: "dropped"
        }
    }
}

struct TrackerRemoteEntry: Codable, Equatable, Sendable {
    let mediaID: Int
    let chapterProgress: Int
    let volumeProgress: Int?
    let status: TrackerListStatus
    let updatedAt: Date?
}

enum TrackerRemoteEntryResult: Equatable, Sendable {
    case missing
    case entry(TrackerRemoteEntry)
}

struct TrackerUpdateAcknowledgement: Equatable, Sendable {
    let service: TrackerService
    let mediaID: Int
    let chapterProgress: Int?
    let volumeProgress: Int?
    let status: TrackerListStatus
    let acknowledgedAt: Date
}

protocol TrackerClient: Sendable {
    func search(title: String) async throws -> [TrackerMedia]
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult
    func media(mediaID: Int) async throws -> TrackerMedia?
    func update(
        mediaID: Int,
        desiredState: TrackerDesiredState
    ) async throws -> TrackerUpdateAcknowledgement
    func identity() async throws -> TrackerIdentity
}

extension TrackerClient {
    func media(mediaID: Int) async throws -> TrackerMedia? { nil }
}

actor AniListClient: TrackerClient {
    private let token: String
    private let session: URLSession

    init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    func search(title: String) async throws -> [TrackerMedia] {
        let query = "query ($search: String) { Page(perPage: 15) { media(search: $search, type: MANGA) { id chapters volumes format status siteUrl startDate { year } coverImage { medium } synonyms title { userPreferred romaji english native } staff(sort: RELEVANCE, perPage: 8) { edges { role node { name { full } } } } } } }"
        let response: AniListSearchResponse.Payload = try await graphQL(query: query, variables: ["search": title])
        return response.Page.media.map(\.trackerMedia)
    }

    func media(mediaID: Int) async throws -> TrackerMedia? {
        let query = "query ($id: Int) { Media(id: $id, type: MANGA) { id chapters volumes format status siteUrl startDate { year } coverImage { medium } synonyms title { userPreferred romaji english native } staff(sort: RELEVANCE, perPage: 8) { edges { role node { name { full } } } } } }"
        let response: AniListMediaResponse = try await graphQL(query: query, variables: ["id": mediaID])
        guard let media = response.Media else { throw TrackerClientError.permanent("This tracker entry is no longer available.") }
        guard media.id == mediaID else { throw TrackerClientError.invalidResponse }
        return media.trackerMedia
    }

    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult {
        // mediaListEntry is scoped to the authenticated account. A MediaList
        // lookup filtered only by mediaId can return another user’s progress.
        let query = "query ($mediaId: Int) { Media(id: $mediaId, type: MANGA) { mediaListEntry { mediaId progress progressVolumes status updatedAt } } }"
        let payload: AniListEntryResponse.Payload = try await graphQL(
            query: query,
            variables: ["mediaId": mediaID]
        )
        guard let media = payload.Media else { throw TrackerClientError.invalidResponse }
        guard let entry = media.mediaListEntry else { return .missing }
        guard entry.mediaId == mediaID else { throw TrackerClientError.invalidResponse }
        return .entry(TrackerRemoteEntry(
            mediaID: entry.mediaId,
            chapterProgress: entry.progress,
            volumeProgress: entry.progressVolumes,
            status: TrackerListStatus(serviceValue: entry.status),
            updatedAt: entry.updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        ))
    }

    func update(
        mediaID: Int,
        desiredState: TrackerDesiredState
    ) async throws -> TrackerUpdateAcknowledgement {
        let query = "mutation ($mediaId: Int, $progress: Int, $progressVolumes: Int, $status: MediaListStatus) { SaveMediaListEntry(mediaId: $mediaId, progress: $progress, progressVolumes: $progressVolumes, status: $status) { mediaId progress progressVolumes status updatedAt } }"
        var variables: [String: Any] = [
            "mediaId": mediaID,
            "status": desiredState.status.aniListValue
        ]
        if let chapterProgress = desiredState.chapterProgress { variables["progress"] = chapterProgress }
        if let volumeProgress = desiredState.volumeProgress { variables["progressVolumes"] = volumeProgress }
        let payload: AniListUpdateResponse.Payload = try await graphQL(query: query, variables: variables)
        guard let entry = payload.SaveMediaListEntry,
              entry.mediaId == mediaID,
              desiredState.chapterProgress == nil || entry.progress == desiredState.chapterProgress,
              entry.status == desiredState.status.aniListValue,
              desiredState.volumeProgress == nil || entry.progressVolumes == desiredState.volumeProgress else {
            throw TrackerClientError.invalidResponse
        }
        return TrackerUpdateAcknowledgement(
            service: .aniList,
            mediaID: mediaID,
            chapterProgress: entry.progress,
            volumeProgress: entry.progressVolumes,
            status: TrackerListStatus(serviceValue: entry.status),
            acknowledgedAt: entry.updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? .now
        )
    }

    func identity() async throws -> TrackerIdentity {
        let response: AniListViewerResponse.Payload = try await graphQL(
            query: "query { Viewer { id name } }",
            variables: [:]
        )
        return TrackerIdentity(id: response.Viewer.id, name: response.Viewer.name)
    }

    private func graphQL<Payload: Decodable>(query: String, variables: [String: Any]) async throws -> Payload {
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        try validateTrackerResponse(response, data: data, redacting: [token])

        let envelope: AniListGraphQLEnvelope<Payload>
        do {
            envelope = try JSONDecoder().decode(AniListGraphQLEnvelope<Payload>.self, from: data)
        } catch {
            throw TrackerClientError.invalidResponse
        }
        if let errors = envelope.errors, !errors.isEmpty { throw aniListError(from: errors, redacting: [token]) }
        guard let payload = envelope.data else { throw TrackerClientError.invalidResponse }
        return payload
    }
}

actor MyAnimeListClient: TrackerClient {
    private var token: String
    private let refreshAccessToken: (@Sendable () async throws -> String)?
    private let session: URLSession

    init(
        token: String,
        refreshAccessToken: (@Sendable () async throws -> String)? = nil,
        session: URLSession = .shared
    ) {
        self.token = token
        self.refreshAccessToken = refreshAccessToken
        self.session = session
    }

    func search(title: String) async throws -> [TrackerMedia] {
        var components = URLComponents(string: "https://api.myanimelist.net/v2/manga")!
        components.queryItems = [
            .init(name: "q", value: title), .init(name: "limit", value: "15"),
            .init(
                name: "fields",
                value: "alternative_titles,main_picture,start_date,media_type,status,num_chapters,num_volumes,authors"
            )
        ]
        let (data, _) = try await perform(URLRequest(url: components.url!))
        let result = try JSONDecoder().decode(MALSearchResponse.self, from: data)
        return result.data.map { $0.node.trackerMedia }
    }

    func media(mediaID: Int) async throws -> TrackerMedia? {
        var components = URLComponents(string: "https://api.myanimelist.net/v2/manga/\(mediaID)")!
        components.queryItems = [.init(name: "fields", value: "alternative_titles,main_picture,start_date,media_type,status,num_chapters,num_volumes,authors")]
        let (data, _) = try await perform(URLRequest(url: components.url!))
        let media = try JSONDecoder().decode(MALSearchResponse.Node.self, from: data)
        guard media.id == mediaID else { throw TrackerClientError.invalidResponse }
        return media.trackerMedia
    }

    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult {
        var components = URLComponents(string: "https://api.myanimelist.net/v2/manga/\(mediaID)")!
        components.queryItems = [.init(name: "fields", value: "my_list_status")]
        let (data, _) = try await perform(URLRequest(url: components.url!))
        let response = try JSONDecoder().decode(MALEntryResponse.self, from: data)
        guard response.id == mediaID else { throw TrackerClientError.invalidResponse }
        guard let entry = response.myListStatus else { return .missing }
        return .entry(TrackerRemoteEntry(
            mediaID: mediaID,
            chapterProgress: entry.numChaptersRead,
            volumeProgress: entry.numVolumesRead,
            status: TrackerListStatus(serviceValue: entry.status),
            updatedAt: entry.updatedAt.flatMap(parseTrackerDate)
        ))
    }

    func update(
        mediaID: Int,
        desiredState: TrackerDesiredState
    ) async throws -> TrackerUpdateAcknowledgement {
        var request = URLRequest(url: URL(string: "https://api.myanimelist.net/v2/manga/\(mediaID)/my_list_status")!)
        request.httpMethod = "PATCH"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [.init(name: "status", value: desiredState.status.myAnimeListValue)]
        if let chapterProgress = desiredState.chapterProgress {
            form.queryItems?.append(.init(name: "num_chapters_read", value: String(chapterProgress)))
        }
        if let volumeProgress = desiredState.volumeProgress {
            form.queryItems?.append(.init(name: "num_volumes_read", value: String(volumeProgress)))
        }
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        let (data, _) = try await perform(request)
        let entry = try JSONDecoder().decode(MALListStatus.self, from: data)
        guard desiredState.chapterProgress == nil || entry.numChaptersRead == desiredState.chapterProgress,
              entry.status == desiredState.status.myAnimeListValue,
              desiredState.volumeProgress == nil || entry.numVolumesRead == desiredState.volumeProgress else {
            throw TrackerClientError.invalidResponse
        }
        return TrackerUpdateAcknowledgement(
            service: .myAnimeList,
            mediaID: mediaID,
            chapterProgress: entry.numChaptersRead,
            volumeProgress: entry.numVolumesRead,
            status: TrackerListStatus(serviceValue: entry.status),
            acknowledgedAt: entry.updatedAt.flatMap(parseTrackerDate) ?? .now
        )
    }

    func identity() async throws -> TrackerIdentity {
        var components = URLComponents(string: "https://api.myanimelist.net/v2/users/@me")!
        components.queryItems = [.init(name: "fields", value: "id,name")]
        let (data, _) = try await perform(URLRequest(url: components.url!))
        let user = try JSONDecoder().decode(MALUserResponse.self, from: data)
        return TrackerIdentity(id: user.id, name: user.name)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var authenticatedRequest = authenticated(request)
        var result = try await session.data(for: authenticatedRequest)
        if (result.1 as? HTTPURLResponse)?.statusCode == 401, let refreshAccessToken {
            token = try await refreshAccessToken()
            authenticatedRequest = authenticated(request)
            result = try await session.data(for: authenticatedRequest)
        }
        try validateTrackerResponse(result.1, data: result.0, redacting: [token])
        return result
    }

    private func authenticated(_ request: URLRequest) -> URLRequest {
        var copy = request
        copy.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return copy
    }
}

private func validateTrackerResponse(
    _ response: URLResponse,
    data: Data,
    redacting secrets: [String] = []
) throws {
    guard let http = response as? HTTPURLResponse else { throw TrackerClientError.invalidResponse }
    guard !(200..<300).contains(http.statusCode) else { return }
    let message = trackerErrorMessage(from: data, redacting: secrets)
    switch http.statusCode {
    case 401, 403:
        throw TrackerClientError.authentication(message ?? "Tracker authorization was rejected. Reconnect the account.")
    case 429:
        let date = http.value(forHTTPHeaderField: "Retry-After")
            .flatMap(Double.init)
            .map { Date().addingTimeInterval($0) }
        throw TrackerClientError.rateLimited(date)
    case 408, 425, 500...599:
        throw TrackerClientError.transient(message ?? "The tracker is temporarily unavailable.")
    case 400, 404, 409, 422:
        throw TrackerClientError.validation(message ?? "The tracker rejected this update.")
    default:
        throw TrackerClientError.permanent(message ?? "The tracker rejected the request.")
    }
}

private func trackerErrorMessage(from data: Data, redacting secrets: [String]) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    for key in ["message", "error_description", "error"] {
        if let value = object[key] as? String, !value.isEmpty {
            return sanitizeTrackerMessage(value, redacting: secrets)
        }
    }
    return nil
}

private func sanitizeTrackerMessage(_ message: String, redacting secrets: [String] = []) -> String {
    let redacted = secrets.filter { !$0.isEmpty }.reduce(message) { value, secret in
        value.replacingOccurrences(of: secret, with: "[redacted]")
    }
    let singleLine = redacted
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard singleLine.count > 240 else { return singleLine }
    return String(singleLine.prefix(240)) + "…"
}

private struct AniListGraphQLEnvelope<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [AniListGraphQLError]?
}

private struct AniListGraphQLError: Decodable {
    struct Extensions: Decodable { let status: Int?; let code: String? }
    let message: String
    let status: Int?
    let extensions: Extensions?
}

private func aniListError(
    from errors: [AniListGraphQLError],
    redacting secrets: [String]
) -> TrackerClientError {
    let error = errors[0]
    let status = error.status ?? error.extensions?.status
    let message = sanitizeTrackerMessage(error.message, redacting: secrets)
    if status == 401 || status == 403 || error.extensions?.code == "UNAUTHENTICATED" {
        return .authentication(message)
    }
    if status == 429 { return .rateLimited(nil) }
    if let status, status >= 500 { return .transient(message) }
    if status == 400 || status == 404 || status == 409 || status == 422 {
        return .validation(message)
    }
    return .permanent(message)
}

private struct AniListSearchResponse {
    struct Payload: Decodable { let Page: PagePayload }
    struct PagePayload: Decodable { let media: [Media] }
    struct Media: Decodable {
        struct PartialDate: Decodable { let year: Int? }
        struct Cover: Decodable { let medium: String? }
        struct Staff: Decodable {
            struct Edge: Decodable {
                struct Node: Decodable {
                    struct Name: Decodable { let full: String }
                    let name: Name
                }
                let role: String?
                let node: Node
            }
            let edges: [Edge]
        }
        let id: Int
        let chapters: Int?
        let volumes: Int?
        let format: String?
        let status: String?
        let siteUrl: String?
        let startDate: PartialDate?
        let coverImage: Cover?
        let synonyms: [String]?
        let title: Titles
        let staff: Staff?
    }
    struct Titles: Decodable {
        let userPreferred: String
        let romaji: String?
        let english: String?
        let native: String?
    }
}

private struct AniListViewerResponse {
    struct Payload: Decodable { let Viewer: ViewerPayload }
    struct ViewerPayload: Decodable { let id: Int; let name: String }
}

private struct AniListEntryFields: Decodable {
    let mediaId: Int
    let progress: Int
    let progressVolumes: Int?
    let status: String
    let updatedAt: Int?
}

private struct AniListEntryResponse {
    struct Payload: Decodable { let Media: MediaPayload? }
    struct MediaPayload: Decodable { let mediaListEntry: AniListEntryFields? }
}

private struct AniListUpdateResponse {
    struct Payload: Decodable { let SaveMediaListEntry: AniListEntryFields? }
}

private struct MALSearchResponse: Decodable {
    struct Result: Decodable { let node: Node }
    struct Node: Decodable {
        struct Alternate: Decodable { let en: String?; let ja: String?; let synonyms: [String]? }
        struct Picture: Decodable { let medium: String?; let large: String? }
        struct Author: Decodable {
            struct Person: Decodable {
                let firstName: String?
                let lastName: String?
                enum CodingKeys: String, CodingKey {
                    case firstName = "first_name"
                    case lastName = "last_name"
                }
            }
            let node: Person
        }
        let id: Int
        let title: String
        let alternativeTitles: Alternate?
        let mainPicture: Picture?
        let startDate: String?
        let mediaType: String?
        let status: String?
        let numChapters: Int?
        let numVolumes: Int?
        let authors: [Author]?
        enum CodingKeys: String, CodingKey {
            case id, title
            case alternativeTitles = "alternative_titles"
            case mainPicture = "main_picture"
            case startDate = "start_date"
            case mediaType = "media_type"
            case status
            case numChapters = "num_chapters"
            case numVolumes = "num_volumes"
            case authors
        }
    }
    let data: [Result]
}

private struct MALUserResponse: Decodable { let id: Int; let name: String }

private struct MALEntryResponse: Decodable {
    let id: Int
    let myListStatus: MALListStatus?
    enum CodingKeys: String, CodingKey { case id; case myListStatus = "my_list_status" }
}

private struct MALListStatus: Decodable {
    let status: String
    let numChaptersRead: Int
    let numVolumesRead: Int?
    let updatedAt: String?
    enum CodingKeys: String, CodingKey {
        case status
        case numChaptersRead = "num_chapters_read"
        case numVolumesRead = "num_volumes_read"
        case updatedAt = "updated_at"
    }
}

private func parseTrackerDate(_ value: String) -> Date? {
    ISO8601DateFormatter().date(from: value)
}

private struct AniListMediaResponse: Decodable { let Media: AniListSearchResponse.Media? }

private extension AniListSearchResponse.Media {
    var trackerMedia: TrackerMedia {
        TrackerMedia(
                id: self.id,
                title: self.title.userPreferred,
                alternateTitle: self.title.english ?? self.title.romaji,
                total: self.chapters,
                nativeTitle: self.title.native,
                alternateTitles: (self.synonyms ?? []) + [self.title.romaji].compactMap { $0 },
                coverURL: self.coverImage?.medium.flatMap(URL.init(string:)),
                year: self.startDate?.year,
                format: self.format,
                status: self.status,
                chapterCount: self.chapters,
                volumeCount: self.volumes,
                siteURL: self.siteUrl.flatMap(URL.init(string:)),
                authors: self.staff?.edges.compactMap { edge in
                    guard edge.role?.localizedCaseInsensitiveContains("story") == true
                        || edge.role?.localizedCaseInsensitiveContains("art") == true else { return nil }
                    return edge.node.name.full
                } ?? []
            )
    }
}

private extension MALSearchResponse.Node {
    var trackerMedia: TrackerMedia {
        TrackerMedia(
                id: self.id,
                title: self.title,
                alternateTitle: self.alternativeTitles?.en ?? self.alternativeTitles?.ja,
                total: self.numChapters,
                nativeTitle: self.alternativeTitles?.ja,
                alternateTitles: self.alternativeTitles?.synonyms ?? [],
                coverURL: (self.mainPicture?.medium ?? self.mainPicture?.large).flatMap(URL.init(string:)),
                year: self.startDate.flatMap { Int($0.prefix(4)) },
                format: self.mediaType,
                status: self.status,
                chapterCount: self.numChapters,
                volumeCount: self.numVolumes,
                siteURL: URL(string: "https://myanimelist.net/manga/\(self.id)"),
                authors: self.authors?.map { author in
                    [author.node.firstName, author.node.lastName]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                }.filter { !$0.isEmpty } ?? []
            )
    }
}
