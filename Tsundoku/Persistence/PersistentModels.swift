import Foundation
import CryptoKit
import SwiftData

@Model final class ServerProfileRecord {
    var id: String = ""
    var name: String = ""
    var baseURL: String = ""
    var userID: String = ""
    var username: String = ""
    var isActive: Bool = false
    var providerRaw: String = ServerKind.retiredKomga.rawValue
    var modifiedAt: Date = Date()

    init(profile: ServerProfile) {
        id = profile.id.description
        name = profile.name
        baseURL = profile.baseURL.absoluteString
        userID = profile.userID
        username = profile.username
        isActive = profile.isActive
        providerRaw = profile.kind.rawValue
        modifiedAt = .now
    }

    var value: ServerProfile? {
        guard let serverID = ServerID(string: id), let url = URL(string: baseURL) else { return nil }
        return ServerProfile(
            id: serverID,
            name: name,
            baseURL: url,
            userID: userID,
            username: username,
            isActive: isActive,
            kind: ServerKind(rawValue: providerRaw) ?? .retiredKomga
        )
    }
}

@Model final class PreferenceRecord {
    var id: String = "global"
    var serverID: String?
    var seriesID: String?
    var encodedPreferences: Data = Data()
    var modifiedAt: Date = Date()

    init(id: String, serverID: String? = nil, seriesID: String? = nil, preferences: ReaderPreferences) {
        self.id = id
        self.serverID = serverID
        self.seriesID = seriesID
        encodedPreferences = (try? JSONEncoder().encode(preferences)) ?? Data()
    }

    init(id: String, encodedValue: Data) {
        self.id = id
        encodedPreferences = encodedValue
    }
}

@Model final class BookmarkRecord {
    var id: String = ""
    var serverID: String = ""
    var bookID: String = ""
    var page: Int = 0
    var locator: String?
    var title: String = ""
    var createdAt: Date = Date()

    init(key: PageKey, title: String) {
        id = key.id
        serverID = key.book.serverID.description
        bookID = key.book.remoteID
        page = key.index
        self.title = title
    }

    init(book: BookKey, page: Int, locator: String, title: String) {
        let locatorID = SHA256.hash(data: Data(locator.utf8)).map { String(format: "%02x", $0) }.joined()
        id = "\(book.id):epub:\(page):\(locatorID)"
        serverID = book.serverID.description
        bookID = book.remoteID
        self.page = page
        self.locator = locator
        self.title = title
    }
}

@Model final class HistoryRecord {
    var id: String = UUID().uuidString
    var serverID: String = ""
    var seriesID: String = ""
    var bookID: String = ""
    var seriesTitle: String = ""
    var bookTitle: String = ""
    var page: Int = 0
    var readAt: Date = Date()

    init(book: Book, seriesTitle: String, page: Int) {
        serverID = book.key.serverID.description
        seriesID = book.seriesKey.remoteID
        bookID = book.key.remoteID
        self.seriesTitle = seriesTitle
        bookTitle = book.displayTitle
        self.page = page
    }
}

@Model final class CachedSeriesRecord {
    var id: String = ""
    var serverID: String = ""
    var remoteID: String = ""
    var libraryID: String = ""
    var title: String = ""
    var payload: Data = Data()
    var cachedAt: Date = Date()

    init(series: Series, encoded: Data? = nil) {
        id = series.id
        serverID = series.key.serverID.description
        remoteID = series.key.remoteID
        libraryID = series.libraryID
        title = series.title
        payload = encoded ?? (try? JSONEncoder().encode(series)) ?? Data()
    }
}

@Model final class CachedBookRecord {
    var id: String = ""
    var serverID: String = ""
    var remoteID: String = ""
    var seriesID: String = ""
    var payload: Data = Data()
    var cachedAt: Date = Date()

    init(book: Book) {
        id = book.id
        serverID = book.key.serverID.description
        remoteID = book.key.remoteID
        seriesID = book.seriesKey.remoteID
        payload = (try? JSONEncoder().encode(book)) ?? Data()
    }
}

@Model final class PendingProgressRecord {
    var id: String = ""
    var serverID: String = ""
    var bookID: String = ""
    var payload: Data = Data()
    var attempts: Int = 0
    var nextAttemptAt: Date = Date()
    var lastError: String?

    // A server-directed cooldown survives navigation and app relaunch.
    var rateLimitedUntil: Date?
    var supersededWritePayload: Data?

    init(checkpoint: ReadingCheckpoint) {
        id = checkpoint.book.id
        serverID = checkpoint.book.serverID.description
        bookID = checkpoint.book.remoteID
        payload = (try? JSONEncoder().encode(checkpoint)) ?? Data()
    }
}

enum DownloadState: String, Codable, CaseIterable {
    case queued, downloading, paused, complete, failed
}

@Model final class DownloadRecord {
    var id: String = ""
    var serverID: String = ""
    var bookID: String = ""
    var seriesTitle: String = ""
    var bookTitle: String = ""
    var bookPayload: Data = Data()
    var seriesReadingDirection: String = "RIGHT_TO_LEFT"
    var seriesTagsPayload: Data = Data()
    var fileHash: String = ""
    var contentKindRaw: String = BookContentKind.images.rawValue
    var pageCount: Int = 0
    var completedPages: Int = 0
    var sizeBytes: Int64 = 0
    var enqueuedAt: Date?
    var stateRaw: String = DownloadState.queued.rawValue
    var lastError: String?
    var updatedAt: Date = Date()

    init(
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String = "RIGHT_TO_LEFT",
        seriesTags: [String] = []
    ) {
        enqueuedAt = .now
        id = book.id
        serverID = book.key.serverID.description
        bookID = book.key.remoteID
        self.seriesTitle = seriesTitle
        bookTitle = book.displayTitle
        bookPayload = (try? JSONEncoder().encode(book)) ?? Data()
        self.seriesReadingDirection = seriesReadingDirection
        seriesTagsPayload = (try? JSONEncoder().encode(seriesTags)) ?? Data()
        // Download packages are invalidated by the provider's content revision,
        // which may be more precise than its underlying file hash.
        fileHash = book.contentRevision
        contentKindRaw = book.contentKind.rawValue
        pageCount = book.pageCount
    }

    var state: DownloadState {
        get { DownloadState(rawValue: stateRaw) ?? .failed }
        set { stateRaw = newValue.rawValue }
    }


    var contentKind: BookContentKind {
        get { BookContentKind(rawValue: contentKindRaw) ?? .images }
        set { contentKindRaw = newValue.rawValue }
    }

    var book: Book? { try? JSONDecoder().decode(Book.self, from: bookPayload) }
    var seriesTags: [String] { (try? JSONDecoder().decode([String].self, from: seriesTagsPayload)) ?? [] }
}

@Model final class TrackerLinkRecord {
    var id: String = ""
    var serverID: String = ""
    var seriesID: String = ""
    var service: String = ""
    var mediaID: Int = 0
    var mediaTitle: String = ""
    var mediaChapterCount: Int?
    var mediaVolumeCount: Int?
    var encodedRule: Data = Data()
    var lastPushedProgress: Int = 0
    var lastAcknowledgedFingerprint: String?
    /// Existing records migrate to active, but a newly created link explicitly
    /// starts pending until its remote entry has been read and reconciled.
    var stateRaw: String = TrackerLinkState.active.rawValue
    var reconciliationPayload: Data = Data()
    var mappingNotice: String?
    /// Resolve-for-me choices are mirrored with the link; paused links retain
    /// their original rule so users can reconsider without losing mappings.
    var resolutionPolicyEnabled: Bool = false
    var automaticallyExcludeUnrecognizedFiles: Bool = false
    var excludesCurrentUnrecognizedFiles: Bool = false
    var progressSyncPaused: Bool = false
    var resolutionNeedsMetadataRefresh: Bool = false
    var resolutionRetryAt: Date?
    var updatedAt: Date = Date()

    init(
        serverID: ServerID,
        seriesID: String,
        service: String,
        mediaID: Int,
        mediaTitle: String,
        mediaChapterCount: Int? = nil,
        mediaVolumeCount: Int? = nil,
        rule: TrackerProgressRule,
        state: TrackerLinkState = .pendingReconciliation
    ) {
        id = "\(serverID):\(seriesID):\(service)"
        self.serverID = serverID.description
        self.seriesID = seriesID
        self.service = service
        self.mediaID = mediaID
        self.mediaTitle = mediaTitle
        self.mediaChapterCount = mediaChapterCount
        self.mediaVolumeCount = mediaVolumeCount
        encodedRule = (try? JSONEncoder().encode(rule)) ?? Data()
        stateRaw = state.rawValue
    }
}

/// CloudKit may temporarily contain duplicate logical links. All readers and
/// writers use the newest complete decision; never merge fields from older rows.
extension TrackerLinkRecord {
    static func authoritative(_ records: [TrackerLinkRecord]) -> [TrackerLinkRecord] {
        Dictionary(grouping: records, by: \.id).values.compactMap { rows in
            rows.max {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt < $1.updatedAt }
                return String(describing: $0.persistentModelID) < String(describing: $1.persistentModelID)
            }
        }.sorted { $0.id < $1.id }
    }
}

@Model final class TrackerMutationRecord {
    var id: String = UUID().uuidString
    var service: String = ""
    var mediaID: Int = 0
    var progress: Int?
    var volumeProgress: Int?
    var status: String = "CURRENT"
    var linkID: String = ""
    var fingerprint: String = ""
    var attempts: Int = 0
    var nextAttemptAt: Date = Date()
    var lastError: String?
    var failureKindRaw: String?
    var automaticRetryStopped: Bool = false
    var updatedAt: Date = Date()

    init(
        service: String,
        mediaID: Int,
        progress: Int?,
        volumeProgress: Int? = nil,
        status: String,
        linkID: String = "",
        fingerprint: String = ""
    ) {
        self.service = service
        self.mediaID = mediaID
        self.progress = progress
        self.volumeProgress = volumeProgress
        self.status = status
        self.linkID = linkID
        self.fingerprint = fingerprint
    }
}

/// Device-local library matching state. Ambiguous candidates intentionally stay
/// local: they are derived cache and can be rebuilt, while accepted links keep
/// using the existing CloudKit/Keychain mirror.
@Model final class TrackerMatchRecord {
    var id: String = ""
    var serverID: String = ""
    var seriesID: String = ""
    var service: String = ""
    var seriesTitle: String = ""
    var query: String = ""
    var identityRevision: String = ""
    var seriesPayload: Data = Data()
    var identityPayload: Data = Data()
    var outcomeRaw: String = TrackerMatchOutcome.noMatch.rawValue
    var candidatesPayload: Data = Data()
    var matchedMediaID: Int?
    var attemptedAt: Date = Date()
    var retryCount: Int = 0
    var nextRetryAt: Date?
    var lastError: String?
    var userDecisionRaw: String?
    var userDecisionAt: Date?
    var matchingPolicyVersion: Int = TrackerMatchPolicy.version

    init(
        series: Series,
        service: TrackerService,
        identity: TrackerSeriesIdentity,
        outcome: TrackerMatchOutcome,
        candidates: [TrackerMatchCandidate] = [],
        matchedMediaID: Int? = nil,
        attemptedAt: Date = .now
    ) {
        id = Self.id(serverID: series.key.serverID.description, seriesID: series.key.remoteID, service: service)
        serverID = series.key.serverID.description
        seriesID = series.key.remoteID
        self.service = service.rawValue
        seriesTitle = series.title
        query = identity.preferredSearchTitle ?? ""
        identityRevision = identity.catalogRevision
        seriesPayload = (try? JSONEncoder().encode(series)) ?? Data()
        identityPayload = (try? JSONEncoder().encode(identity)) ?? Data()
        outcomeRaw = outcome.rawValue
        candidatesPayload = (try? JSONEncoder().encode(candidates)) ?? Data()
        self.matchedMediaID = matchedMediaID
        self.attemptedAt = attemptedAt
        matchingPolicyVersion = TrackerMatchPolicy.version
    }

    static func id(serverID: String, seriesID: String, service: TrackerService) -> String {
        "\(serverID):\(seriesID):\(service.rawValue)"
    }

    var outcome: TrackerMatchOutcome {
        get { TrackerMatchOutcome(rawValue: outcomeRaw) ?? .temporarilyFailed }
        set { outcomeRaw = newValue.rawValue }
    }

    var series: Series? { try? JSONDecoder().decode(Series.self, from: seriesPayload) }
    var identity: TrackerSeriesIdentity? {
        try? JSONDecoder().decode(TrackerSeriesIdentity.self, from: identityPayload)
    }
    var candidates: [TrackerMatchCandidate] {
        (try? JSONDecoder().decode([TrackerMatchCandidate].self, from: candidatesPayload)) ?? []
    }
}

extension PendingProgressRecord: Identifiable {}
extension DownloadRecord: Identifiable {}
extension TrackerMutationRecord: Identifiable {}
extension TrackerMatchRecord: Identifiable {}


/// Device-local resume state survives acknowledgement of the outbound queue.
@Model final class ResumeCheckpointRecord {
    var id: String = ""
    var serverID: String = ""
    var seriesID: String = ""
    var payload: Data = Data()

    init(checkpoint: ReadingCheckpoint) {
        id = checkpoint.book.id
        serverID = checkpoint.book.serverID.description
        seriesID = checkpoint.remoteContext?.seriesID ?? ""
        payload = (try? JSONEncoder().encode(checkpoint)) ?? Data()
    }
}
