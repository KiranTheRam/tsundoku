import CryptoKit
import Foundation
import SwiftData
import XCTest
@testable import Tsundoku

@MainActor
final class TrackerLiveValidationTests: XCTestCase {
    func testConfigurationRequiresSeparateReadAndMutationApproval() throws {
        XCTAssertNil(try TrackerLiveConfiguration(environment: [:]))

        XCTAssertThrowsError(try TrackerLiveConfiguration(environment: [
            "TSUNDOKU_TRACKER_LIVE_MUTATIONS": "1"
        ]))

        let base = Self.fixtureEnvironment(mutations: false)
        let dryRun = try XCTUnwrap(TrackerLiveConfiguration(environment: base))
        XCTAssertFalse(dryRun.mutationsEnabled)

        var missingApproval = Self.fixtureEnvironment(mutations: true)
        missingApproval["TSUNDOKU_TRACKER_LIVE_APPROVAL"] = nil
        XCTAssertThrowsError(try TrackerLiveConfiguration(environment: missingApproval))

        let approved = try XCTUnwrap(TrackerLiveConfiguration(
            environment: Self.fixtureEnvironment(mutations: true)
        ))
        XCTAssertTrue(approved.mutationsEnabled)
        XCTAssertEqual(approved.aniList.target?.volumeProgress, 2)
        XCTAssertEqual(approved.myAnimeList.target?.chapterProgress, 4)
    }

    func testBaselineHashIsStableAndExcludesProviderTimestamps() throws {
        let first = AniListLiveEntry(
            listID: 9,
            mediaID: 42,
            status: "CURRENT",
            score: 80,
            progress: 3,
            progressVolumes: 1,
            repeatCount: 0,
            priority: 0,
            privateValue: false,
            notes: nil,
            hiddenFromStatusLists: false,
            startedAt: .init(year: 2026, month: 1, day: 2),
            completedAt: .init(year: nil, month: nil, day: nil),
            updatedAt: 10
        )
        let second = AniListLiveEntry(
            listID: 9,
            mediaID: 42,
            status: "CURRENT",
            score: 80,
            progress: 3,
            progressVolumes: 1,
            repeatCount: 0,
            priority: 0,
            privateValue: false,
            notes: nil,
            hiddenFromStatusLists: false,
            startedAt: .init(year: 2026, month: 1, day: 2),
            completedAt: .init(year: nil, month: nil, day: nil),
            updatedAt: 99
        )

        XCTAssertEqual(try first.semanticHash(), try second.semanticHash())
        XCTAssertEqual(first.semanticDifferences(from: second), [])
    }

    func testSanitizedLogNeverIncludesSuppliedSecrets() {
        let message = TrackerLiveLog.sanitized(
            "Authorization Bearer token-value callback?code=secret-code",
            secrets: ["token-value", "secret-code"]
        )
        XCTAssertFalse(message.contains("token-value"))
        XCTAssertFalse(message.contains("secret-code"))
        XCTAssertTrue(message.contains("Bearer [redacted]"))
        XCTAssertTrue(message.localizedCaseInsensitiveContains("code=[redacted]"))
    }

    func testLiveTrackerRoundTrip() async throws {
        guard let configuration = try TrackerLiveConfiguration(
            environment: ProcessInfo.processInfo.environment
        ) else {
            throw XCTSkip(
                "Live tracker validation is disabled. Set TSUNDOKU_TRACKER_LIVE_READS=1 and the approved IDs to run the dry-run."
            )
        }

        let persistentContainer = try AppModelContainer.make()
        let unexpectedMutations = try persistentContainer.mainContext.fetch(
            FetchDescriptor<TrackerMutationRecord>()
        )
        guard unexpectedMutations.isEmpty else {
            throw TrackerLiveFailure.preconditionFailed(
                "Unexpected pending tracker mutations exist. Resolve them before live validation."
            )
        }

        let credentials = CredentialStore()
        guard let aniListToken = try await credentials.trackerValue(
            kind: .aniListToken,
            account: "default"
        ), !aniListToken.isEmpty else {
            XCTFail("The configured simulator does not have a retained AniList test session.")
            return
        }
        guard let malToken = try await credentials.trackerValue(
            kind: .myAnimeListToken,
            account: "default"
        ), !malToken.isEmpty else {
            XCTFail("The configured simulator does not have a retained MyAnimeList test session.")
            return
        }
        let kavitaCredentials = try LiveKavitaCredentials.load(
            environment: ProcessInfo.processInfo.environment
        )

        let session = TrackerLiveURLSession.make()
        let aniListClient = AniListClient(token: aniListToken, session: session)
        let malClient = MyAnimeListClient(token: malToken, session: session)
        let aniListAPI = AniListLiveAPI(token: aniListToken, session: session)
        let malAPI = MALLiveAPI(token: malToken, session: session)
        let kavita = try LiveKavitaSession(
            configuration: configuration,
            credentials: kavitaCredentials
        )

        TrackerLiveLog.step("preflight", outcome: "started")
        async let aniListIdentity = aniListClient.identity()
        async let malIdentity = malClient.identity()
        let identities = try await (aniListIdentity, malIdentity)
        XCTAssertGreaterThan(identities.0.id, 0)
        XCTAssertFalse(identities.0.name.isEmpty)
        XCTAssertGreaterThan(identities.1.id, 0)
        XCTAssertFalse(identities.1.name.isEmpty)

        async let aniListSearch = aniListClient.search(title: configuration.aniList.searchQuery)
        async let malSearch = malClient.search(title: configuration.myAnimeList.searchQuery)
        let searchResults = try await (aniListSearch, malSearch)
        guard searchResults.0.contains(where: { $0.id == configuration.aniList.mediaID }) else {
            throw TrackerLiveFailure.preconditionFailed("The approved AniList media ID was not present in the approved search.")
        }
        guard searchResults.1.contains(where: { $0.id == configuration.myAnimeList.mediaID }) else {
            throw TrackerLiveFailure.preconditionFailed("The approved MyAnimeList media ID was not present in the approved search.")
        }

        async let aniListEntry = aniListAPI.entry(mediaID: configuration.aniList.mediaID)
        async let malEntry = malAPI.entry(mediaID: configuration.myAnimeList.mediaID)
        async let kavitaBaseline = kavita.captureBaseline()
        let captured = try await (aniListEntry, malEntry, kavitaBaseline)
        let baseline = TrackerLiveBaseline(
            capturedAt: .now,
            aniListIdentityHash: TrackerLiveHash.string("\(identities.0.id):\(identities.0.name)"),
            myAnimeListIdentityHash: TrackerLiveHash.string("\(identities.1.id):\(identities.1.name)"),
            aniListMediaID: configuration.aniList.mediaID,
            myAnimeListMediaID: configuration.myAnimeList.mediaID,
            aniListEntry: captured.0,
            myAnimeListEntry: captured.1,
            kavita: captured.2
        )
        let baselineURL = try TrackerLiveBaselineStore.persist(baseline)
        TrackerLiveLog.step(
            "baseline",
            outcome: "captured",
            metadata: [
                "anilist": try baseline.aniListSemanticHash(),
                "mal": try baseline.myAnimeListSemanticHash(),
                "kavita": try baseline.kavita.semanticHash(),
                "artifact": baselineURL.lastPathComponent
            ]
        )

        guard configuration.mutationsEnabled else {
            TrackerLiveLog.step("dry-run", outcome: "complete", metadata: configuration.sanitizedPlan)
            try await kavita.verifyRestored(to: baseline.kavita)
            return
        }

        let restoration = TrackerLiveRestoration(
            baseline: baseline,
            aniListAPI: aniListAPI,
            malAPI: malAPI,
            kavita: kavita
        )
        addTeardownBlock {
            try await restoration.restoreAll()
        }

        await restoration.markAniListForCleanup()
        try await Self.updateAniList(
            configuration: configuration.aniList,
            baseline: baseline.aniListEntry,
            client: aniListClient,
            api: aniListAPI
        )
        try await restoration.restoreAniList()

        await restoration.markMyAnimeListForCleanup()
        try await Self.updateMyAnimeList(
            configuration: configuration.myAnimeList,
            baseline: baseline.myAnimeListEntry,
            client: malClient,
            api: malAPI
        )
        try await restoration.restoreMyAnimeList()
        try await restoration.restoreKavita()

        try TrackerLiveBaselineStore.persistRestorationReceipt(
            for: baselineURL,
            hashes: [
                "anilist": try baseline.aniListSemanticHash(),
                "mal": try baseline.myAnimeListSemanticHash(),
                "kavita": try baseline.kavita.semanticHash()
            ]
        )
        TrackerLiveLog.step("cleanup", outcome: "verified")
    }

    private static func updateAniList(
        configuration: TrackerLiveServiceConfiguration,
        baseline: AniListLiveEntry?,
        client: AniListClient,
        api: AniListLiveAPI
    ) async throws {
        let target = try configuration.resolvedTarget(
            defaultStatus: baseline.map { TrackerListStatus(serviceValue: $0.status) } ?? .current
        )
        try ensureMutationChangesState(
            target: target,
            chapter: baseline?.progress,
            volume: baseline?.progressVolumes,
            status: baseline.map { TrackerListStatus(serviceValue: $0.status) }
        )
        TrackerLiveLog.step("anilist-update", outcome: "started", metadata: configuration.sanitizedTarget)
        let acknowledgement = try await client.update(
            mediaID: configuration.mediaID,
            desiredState: target
        )
        guard acknowledgement.mediaID == configuration.mediaID,
              acknowledgement.service == .aniList else {
            throw TrackerLiveFailure.readbackFailed("AniList did not acknowledge the approved media entry.")
        }
        let readback = try await api.entry(mediaID: configuration.mediaID)
        try verifyTarget(target, baseline: baseline, readback: readback, service: "AniList")
        TrackerLiveLog.step("anilist-update", outcome: "acknowledged")
    }

    private static func updateMyAnimeList(
        configuration: TrackerLiveServiceConfiguration,
        baseline: MALLiveEntry?,
        client: MyAnimeListClient,
        api: MALLiveAPI
    ) async throws {
        let target = try configuration.resolvedTarget(
            defaultStatus: baseline.map { TrackerListStatus(serviceValue: $0.status) } ?? .current
        )
        try ensureMutationChangesState(
            target: target,
            chapter: baseline?.numChaptersRead,
            volume: baseline?.numVolumesRead,
            status: baseline.map { TrackerListStatus(serviceValue: $0.status) }
        )
        TrackerLiveLog.step("mal-update", outcome: "started", metadata: configuration.sanitizedTarget)
        let acknowledgement = try await client.update(
            mediaID: configuration.mediaID,
            desiredState: target
        )
        guard acknowledgement.mediaID == configuration.mediaID,
              acknowledgement.service == .myAnimeList else {
            throw TrackerLiveFailure.readbackFailed("MyAnimeList did not acknowledge the approved media entry.")
        }
        let readback = try await api.entry(mediaID: configuration.mediaID)
        try verifyTarget(target, baseline: baseline, readback: readback, service: "MyAnimeList")
        TrackerLiveLog.step("mal-update", outcome: "acknowledged")
    }

    private static func ensureMutationChangesState(
        target: TrackerDesiredState,
        chapter: Int?,
        volume: Int?,
        status: TrackerListStatus?
    ) throws {
        let changesChapter = target.chapterProgress.map { $0 != (chapter ?? 0) } ?? false
        let changesVolume = target.volumeProgress.map { $0 != (volume ?? 0) } ?? false
        let changesStatus = status.map { target.status != $0 } ?? true
        guard changesChapter || changesVolume || changesStatus else {
            throw TrackerLiveFailure.preconditionFailed("The approved mutation would not change remote state.")
        }
    }

    private static func verifyTarget(
        _ target: TrackerDesiredState,
        baseline: AniListLiveEntry?,
        readback: AniListLiveEntry?,
        service: String
    ) throws {
        guard let readback else {
            throw TrackerLiveFailure.readbackFailed("\(service) did not return the updated entry.")
        }
        if let chapter = target.chapterProgress, readback.progress != chapter {
            throw TrackerLiveFailure.readbackFailed("\(service) chapter progress did not match the acknowledged update.")
        }
        if target.chapterProgress == nil, let baseline, readback.progress != baseline.progress {
            throw TrackerLiveFailure.readbackFailed("\(service) changed omitted chapter progress.")
        }
        if let volume = target.volumeProgress, readback.progressVolumes != volume {
            throw TrackerLiveFailure.readbackFailed("\(service) volume progress did not match the acknowledged update.")
        }
        if target.volumeProgress == nil, let baseline, readback.progressVolumes != baseline.progressVolumes {
            throw TrackerLiveFailure.readbackFailed("\(service) changed omitted volume progress.")
        }
        guard TrackerListStatus(serviceValue: readback.status) == target.status else {
            throw TrackerLiveFailure.readbackFailed("\(service) status did not match the acknowledged update.")
        }
    }

    private static func verifyTarget(
        _ target: TrackerDesiredState,
        baseline: MALLiveEntry?,
        readback: MALLiveEntry?,
        service: String
    ) throws {
        guard let readback else {
            throw TrackerLiveFailure.readbackFailed("\(service) did not return the updated entry.")
        }
        if let chapter = target.chapterProgress, readback.numChaptersRead != chapter {
            throw TrackerLiveFailure.readbackFailed("\(service) chapter progress did not match the acknowledged update.")
        }
        if target.chapterProgress == nil, let baseline, readback.numChaptersRead != baseline.numChaptersRead {
            throw TrackerLiveFailure.readbackFailed("\(service) changed omitted chapter progress.")
        }
        if let volume = target.volumeProgress, readback.numVolumesRead != volume {
            throw TrackerLiveFailure.readbackFailed("\(service) volume progress did not match the acknowledged update.")
        }
        if target.volumeProgress == nil, let baseline, readback.numVolumesRead != baseline.numVolumesRead {
            throw TrackerLiveFailure.readbackFailed("\(service) changed omitted volume progress.")
        }
        guard TrackerListStatus(serviceValue: readback.status) == target.status else {
            throw TrackerLiveFailure.readbackFailed("\(service) status did not match the acknowledged update.")
        }
    }

    private static func fixtureEnvironment(mutations: Bool) -> [String: String] {
        var values = [
            "TSUNDOKU_TRACKER_LIVE_READS": "1",
            "TSUNDOKU_TRACKER_LIVE_ANILIST_MEDIA_ID": "42",
            "TSUNDOKU_TRACKER_LIVE_ANILIST_SEARCH_QUERY": "Approved A",
            "TSUNDOKU_TRACKER_LIVE_MAL_MEDIA_ID": "84",
            "TSUNDOKU_TRACKER_LIVE_MAL_SEARCH_QUERY": "Approved B",
            "TSUNDOKU_TRACKER_LIVE_KAVITA_SERIES_ID": "6",
            "TSUNDOKU_TRACKER_LIVE_KAVITA_BOOK_ID": "7"
        ]
        if mutations {
            values["TSUNDOKU_TRACKER_LIVE_MUTATIONS"] = "1"
            values["TSUNDOKU_TRACKER_LIVE_APPROVAL"] = TrackerLiveConfiguration.requiredApproval
            values["TSUNDOKU_TRACKER_LIVE_ANILIST_TARGET_VOLUME"] = "2"
            values["TSUNDOKU_TRACKER_LIVE_MAL_TARGET_CHAPTER"] = "4"
        }
        return values
    }
}

private struct TrackerLiveConfiguration: Sendable {
    static let requiredApproval = "RAM_APPROVED_WORKSTREAM_06"

    let mutationsEnabled: Bool
    let aniList: TrackerLiveServiceConfiguration
    let myAnimeList: TrackerLiveServiceConfiguration
    let kavitaSeriesID: String
    let kavitaBookID: String

    init?(environment: [String: String]) throws {
        let readsEnabled = Self.flag("TSUNDOKU_TRACKER_LIVE_READS", environment: environment)
        let mutationsEnabled = Self.flag("TSUNDOKU_TRACKER_LIVE_MUTATIONS", environment: environment)
        if mutationsEnabled && !readsEnabled {
            throw TrackerLiveFailure.configuration("Mutation enablement requires the independent read enablement flag.")
        }
        guard readsEnabled else { return nil }

        self.mutationsEnabled = mutationsEnabled
        aniList = try Self.service(
            prefix: "TSUNDOKU_TRACKER_LIVE_ANILIST",
            environment: environment,
            mutationsEnabled: mutationsEnabled
        )
        myAnimeList = try Self.service(
            prefix: "TSUNDOKU_TRACKER_LIVE_MAL",
            environment: environment,
            mutationsEnabled: mutationsEnabled
        )
        kavitaSeriesID = try Self.required("TSUNDOKU_TRACKER_LIVE_KAVITA_SERIES_ID", environment: environment)
        kavitaBookID = try Self.required("TSUNDOKU_TRACKER_LIVE_KAVITA_BOOK_ID", environment: environment)

        if mutationsEnabled {
            let approval = try Self.required("TSUNDOKU_TRACKER_LIVE_APPROVAL", environment: environment)
            guard approval == Self.requiredApproval else {
                throw TrackerLiveFailure.configuration("The live mutation approval marker is missing or invalid.")
            }
        }
    }

    var sanitizedPlan: [String: String] {
        [
            "mode": mutationsEnabled ? "mutation" : "read-only",
            "anilist": aniList.target == nil ? "read/search only" : aniList.sanitizedTargetDescription,
            "mal": myAnimeList.target == nil ? "read/search only" : myAnimeList.sanitizedTargetDescription,
            "kavita": "baseline/readback only"
        ]
    }

    private static func service(
        prefix: String,
        environment: [String: String],
        mutationsEnabled: Bool
    ) throws -> TrackerLiveServiceConfiguration {
        let idString = try required("\(prefix)_MEDIA_ID", environment: environment)
        guard let mediaID = Int(idString), mediaID > 0 else {
            throw TrackerLiveFailure.configuration("\(prefix)_MEDIA_ID must be a positive integer.")
        }
        let target = TrackerLiveTarget(
            chapterProgress: try optionalNonnegativeInt("\(prefix)_TARGET_CHAPTER", environment: environment),
            volumeProgress: try optionalNonnegativeInt("\(prefix)_TARGET_VOLUME", environment: environment),
            status: try optionalStatus("\(prefix)_TARGET_STATUS", environment: environment)
        )
        let hasTarget = target.chapterProgress != nil || target.volumeProgress != nil || target.status != nil
        if mutationsEnabled {
            guard hasTarget else {
                throw TrackerLiveFailure.configuration("\(prefix) requires one approved target when mutations are enabled.")
            }
            guard !(target.chapterProgress != nil && target.volumeProgress != nil) else {
                throw TrackerLiveFailure.configuration("\(prefix) must change only one progress dimension per approved run.")
            }
        }
        return TrackerLiveServiceConfiguration(
            mediaID: mediaID,
            searchQuery: try required("\(prefix)_SEARCH_QUERY", environment: environment),
            target: hasTarget ? target : nil
        )
    }

    private static func flag(_ name: String, environment: [String: String]) -> Bool {
        normalized(environment[name] ?? environment["TEST_RUNNER_\(name)"]) == "1"
    }

    private static func required(_ name: String, environment: [String: String]) throws -> String {
        guard let value = usable(environment[name] ?? environment["TEST_RUNNER_\(name)"]) else {
            throw TrackerLiveFailure.configuration("Missing required live-validation setting \(name).")
        }
        return value
    }

    private static func optionalNonnegativeInt(
        _ name: String,
        environment: [String: String]
    ) throws -> Int? {
        guard let value = usable(environment[name] ?? environment["TEST_RUNNER_\(name)"]) else { return nil }
        guard let number = Int(value), number >= 0 else {
            throw TrackerLiveFailure.configuration("\(name) must be a nonnegative integer.")
        }
        return number
    }

    private static func optionalStatus(
        _ name: String,
        environment: [String: String]
    ) throws -> TrackerListStatus? {
        guard let value = usable(environment[name] ?? environment["TEST_RUNNER_\(name)"]) else { return nil }
        switch value.uppercased() {
        case "CURRENT", "READING": return .current
        case "COMPLETED": return .completed
        case "PLANNING", "PLAN_TO_READ": return .planning
        case "PAUSED", "ON_HOLD": return .paused
        case "DROPPED": return .dropped
        default: throw TrackerLiveFailure.configuration("\(name) has an unsupported status.")
        }
    }

    private static func usable(_ value: String?) -> String? {
        guard let normalized = normalized(value), !normalized.isEmpty, !normalized.contains("$(") else { return nil }
        return normalized
    }

    private static func normalized(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct TrackerLiveServiceConfiguration: Sendable {
    let mediaID: Int
    let searchQuery: String
    let target: TrackerLiveTarget?

    func resolvedTarget(defaultStatus: TrackerListStatus) throws -> TrackerDesiredState {
        guard let target else {
            throw TrackerLiveFailure.configuration("The approved mutation target was not supplied.")
        }
        return TrackerDesiredState(
            chapterProgress: target.chapterProgress,
            volumeProgress: target.volumeProgress,
            status: target.status ?? defaultStatus
        )
    }

    var sanitizedTarget: [String: String] {
        ["target": sanitizedTargetDescription]
    }

    var sanitizedTargetDescription: String {
        var values: [String] = []
        if let chapter = target?.chapterProgress { values.append("chapter=\(chapter)") }
        if let volume = target?.volumeProgress { values.append("volume=\(volume)") }
        if let status = target?.status { values.append("status=\(status.rawValue)") }
        return values.joined(separator: ",")
    }
}

private struct TrackerLiveTarget: Sendable {
    let chapterProgress: Int?
    let volumeProgress: Int?
    let status: TrackerListStatus?
}

private enum TrackerLiveFailure: LocalizedError {
    case configuration(String)
    case preconditionFailed(String)
    case invalidResponse(String)
    case readbackFailed(String)
    case cleanupFailed([String])

    var errorDescription: String? {
        switch self {
        case .configuration(let message),
             .preconditionFailed(let message),
             .invalidResponse(let message),
             .readbackFailed(let message): message
        case .cleanupFailed(let fields):
            "Live validation cleanup did not restore: \(fields.joined(separator: ", "))."
        }
    }
}

private enum TrackerLiveLog {
    static func step(_ name: String, outcome: String, metadata: [String: String] = [:]) {
        let suffix = metadata.keys.sorted().map { key in
            "\(key)=\(sanitized(metadata[key] ?? ""))"
        }.joined(separator: " ")
        print("[tracker-live] step=\(sanitized(name)) outcome=\(sanitized(outcome))\(suffix.isEmpty ? "" : " \(suffix)")")
    }

    static func sanitized(_ value: String, secrets: [String] = []) -> String {
        var result = secrets.filter { !$0.isEmpty }.reduce(value) { partial, secret in
            partial.replacingOccurrences(of: secret, with: "[redacted]")
        }
        result = result.replacingOccurrences(
            of: #"(?i)bearer\s+[^\s]+"#,
            with: "Bearer [redacted]",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?i)(code|token|key|secret)=([^&\s]+)"#,
            with: "$1=[redacted]",
            options: .regularExpression
        )
        result = result
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(result.prefix(240))
    }
}

private enum TrackerLiveURLSession {
    static func make() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }
}

private struct TrackerLiveBaseline: Codable, Sendable {
    let schemaVersion = 1
    let capturedAt: Date
    let aniListIdentityHash: String
    let myAnimeListIdentityHash: String
    let aniListMediaID: Int
    let myAnimeListMediaID: Int
    let aniListEntry: AniListLiveEntry?
    let myAnimeListEntry: MALLiveEntry?
    let kavita: KavitaLiveBaseline

    func aniListSemanticHash() throws -> String {
        try aniListEntry?.semanticHash() ?? TrackerLiveHash.string("missing")
    }

    func myAnimeListSemanticHash() throws -> String {
        try myAnimeListEntry?.semanticHash() ?? TrackerLiveHash.string("missing")
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, capturedAt, aniListIdentityHash, myAnimeListIdentityHash
        case aniListMediaID, myAnimeListMediaID
        case aniListEntry, myAnimeListEntry, kavita
    }
}

private enum TrackerLiveHash {
    static func encodable<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return data(try encoder.encode(value))
    }

    static func string(_ value: String) -> String { data(Data(value.utf8)) }

    private static func data(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

private enum TrackerLiveBaselineStore {
    static func persist(_ baseline: TrackerLiveBaseline) throws -> URL {
        let directory = try directoryURL()
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: baseline.capturedAt)
            .replacingOccurrences(of: ":", with: "-")
        let url = directory.appending(path: "baseline-\(stamp).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(baseline).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func persistRestorationReceipt(for baselineURL: URL, hashes: [String: String]) throws {
        let receipt = TrackerLiveRestorationReceipt(restoredAt: .now, semanticHashes: hashes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let url = baselineURL.deletingPathExtension().appendingPathExtension("restored.json")
        try encoder.encode(receipt).write(to: url, options: [.atomic, .completeFileProtection])
    }

    private static func directoryURL() throws -> URL {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw TrackerLiveFailure.configuration("The live-validation baseline directory is unavailable.")
        }
        let directory = base.appending(path: "TrackerLiveValidation", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private struct TrackerLiveRestorationReceipt: Codable {
    let restoredAt: Date
    let semanticHashes: [String: String]
}

private struct AniListFuzzyDate: Codable, Equatable, Sendable {
    let year: Int?
    let month: Int?
    let day: Int?

    var graphQLValue: Any {
        guard year != nil || month != nil || day != nil else { return NSNull() }
        var value: [String: Int] = [:]
        if let year { value["year"] = year }
        if let month { value["month"] = month }
        if let day { value["day"] = day }
        return value
    }
}

private struct AniListLiveEntry: Codable, Equatable, Sendable {
    let listID: Int
    let mediaID: Int
    let status: String
    let score: Double
    let progress: Int
    let progressVolumes: Int?
    let repeatCount: Int
    let priority: Int
    let privateValue: Bool
    let notes: String?
    let hiddenFromStatusLists: Bool
    let startedAt: AniListFuzzyDate
    let completedAt: AniListFuzzyDate
    let updatedAt: Int?

    enum CodingKeys: String, CodingKey {
        case listID = "id"
        case mediaID = "mediaId"
        case status, score, progress, progressVolumes
        case repeatCount = "repeat"
        case priority
        case privateValue = "private"
        case notes, hiddenFromStatusLists, startedAt, completedAt, updatedAt
    }

    func semanticHash() throws -> String { try TrackerLiveHash.encodable(semanticState) }

    func semanticDifferences(from other: AniListLiveEntry?) -> [String] {
        guard let other else { return ["existence"] }
        return semanticState.differences(from: other.semanticState)
    }

    private var semanticState: AniListSemanticState {
        AniListSemanticState(
            mediaID: mediaID,
            status: status,
            score: score,
            progress: progress,
            progressVolumes: progressVolumes,
            repeatCount: repeatCount,
            priority: priority,
            privateValue: privateValue,
            notes: notes,
            hiddenFromStatusLists: hiddenFromStatusLists,
            startedAt: startedAt,
            completedAt: completedAt
        )
    }
}

private struct AniListSemanticState: Codable, Equatable {
    let mediaID: Int
    let status: String
    let score: Double
    let progress: Int
    let progressVolumes: Int?
    let repeatCount: Int
    let priority: Int
    let privateValue: Bool
    let notes: String?
    let hiddenFromStatusLists: Bool
    let startedAt: AniListFuzzyDate
    let completedAt: AniListFuzzyDate

    func differences(from other: Self) -> [String] {
        var fields: [String] = []
        if mediaID != other.mediaID { fields.append("mediaID") }
        if status != other.status { fields.append("status") }
        if score != other.score { fields.append("score") }
        if progress != other.progress { fields.append("chapters") }
        if progressVolumes != other.progressVolumes { fields.append("volumes") }
        if repeatCount != other.repeatCount { fields.append("repeatCount") }
        if priority != other.priority { fields.append("priority") }
        if privateValue != other.privateValue { fields.append("privacy") }
        if notes != other.notes { fields.append("notes") }
        if hiddenFromStatusLists != other.hiddenFromStatusLists { fields.append("visibility") }
        if startedAt != other.startedAt { fields.append("startDate") }
        if completedAt != other.completedAt { fields.append("completionDate") }
        return fields
    }
}

private actor AniListLiveAPI {
    private let token: String
    private let session: URLSession

    init(token: String, session: URLSession) {
        self.token = token
        self.session = session
    }

    func entry(mediaID: Int) async throws -> AniListLiveEntry? {
        let query = """
        query ($mediaId: Int) {
          Media(id: $mediaId, type: MANGA) {
            mediaListEntry {
              id mediaId status score(format: POINT_100) progress progressVolumes repeat priority
              private notes hiddenFromStatusLists startedAt { year month day }
              completedAt { year month day } updatedAt
            }
          }
        }
        """
        let payload: AniListEntryPayload = try await graphQL(
            operation: "baseline",
            query: query,
            variables: ["mediaId": mediaID]
        )
        guard let media = payload.Media else {
            throw TrackerLiveFailure.invalidResponse("AniList returned no media.")
        }
        guard media.mediaListEntry?.mediaID == mediaID || media.mediaListEntry == nil else {
            throw TrackerLiveFailure.invalidResponse("AniList returned a different media entry.")
        }
        return media.mediaListEntry
    }

    func restore(_ baseline: AniListLiveEntry?, mediaID: Int) async throws {
        let current = try await entry(mediaID: mediaID)
        if let baseline, baseline.semanticDifferences(from: current).isEmpty { return }
        if baseline == nil, current == nil { return }
        guard let baseline else {
            guard let created = current else { return }
            let payload: AniListDeletePayload = try await graphQL(
                operation: "cleanup-delete",
                query: "mutation ($id: Int) { DeleteMediaListEntry(id: $id) { deleted } }",
                variables: ["id": created.listID]
            )
            guard payload.DeleteMediaListEntry.deleted else {
                throw TrackerLiveFailure.cleanupFailed(["AniList existence"])
            }
            return
        }

        let query = """
        mutation (
          $mediaId: Int, $progress: Int, $progressVolumes: Int, $status: MediaListStatus,
          $startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput
        ) {
          SaveMediaListEntry(
            mediaId: $mediaId, progress: $progress, progressVolumes: $progressVolumes,
            status: $status, startedAt: $startedAt, completedAt: $completedAt
          ) { mediaId }
        }
        """
        let volume: Any = baseline.progressVolumes.map { $0 as Any } ?? NSNull()
        let _: AniListRestorePayload = try await graphQL(
            operation: "cleanup-restore",
            query: query,
            variables: [
                "mediaId": baseline.mediaID,
                "progress": baseline.progress,
                "progressVolumes": volume,
                "status": baseline.status,
                "startedAt": baseline.startedAt.graphQLValue,
                "completedAt": baseline.completedAt.graphQLValue
            ]
        )
    }

    private func graphQL<Payload: Decodable>(
        operation: String,
        query: String,
        variables: [String: Any]
    ) async throws -> Payload {
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "variables": variables
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw TrackerLiveFailure.invalidResponse("AniList \(operation) returned an HTTP error.")
        }
        let envelope: AniListLiveEnvelope<Payload>
        do {
            envelope = try JSONDecoder().decode(AniListLiveEnvelope<Payload>.self, from: data)
        } catch {
            throw TrackerLiveFailure.invalidResponse("AniList \(operation) returned malformed data.")
        }
        guard envelope.errors?.isEmpty != false, let payload = envelope.data else {
            throw TrackerLiveFailure.invalidResponse("AniList \(operation) returned GraphQL errors.")
        }
        return payload
    }
}

private struct AniListLiveEnvelope<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [AniListLiveError]?
}

private struct AniListLiveError: Decodable { let message: String? }
private struct AniListEntryPayload: Decodable {
    let Media: MediaPayload?
    struct MediaPayload: Decodable { let mediaListEntry: AniListLiveEntry? }
}
private struct AniListDeletePayload: Decodable {
    struct Result: Decodable { let deleted: Bool }
    let DeleteMediaListEntry: Result
}
private struct AniListRestorePayload: Decodable {
    struct Result: Decodable { let mediaId: Int }
    let SaveMediaListEntry: Result
}

private struct MALLiveEntry: Codable, Equatable, Sendable {
    let status: String
    let score: Int
    let numVolumesRead: Int
    let numChaptersRead: Int
    let isRereading: Bool
    let startDate: String?
    let finishDate: String?
    let priority: Int
    let numTimesReread: Int
    let rereadValue: Int
    let tags: [String]
    let comments: String
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case status, score
        case numVolumesRead = "num_volumes_read"
        case numChaptersRead = "num_chapters_read"
        case isRereading = "is_rereading"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case priority
        case numTimesReread = "num_times_reread"
        case rereadValue = "reread_value"
        case tags, comments
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(String.self, forKey: .status)
        score = try values.decodeIfPresent(Int.self, forKey: .score) ?? 0
        numVolumesRead = try values.decodeIfPresent(Int.self, forKey: .numVolumesRead) ?? 0
        numChaptersRead = try values.decodeIfPresent(Int.self, forKey: .numChaptersRead) ?? 0
        isRereading = try values.decodeIfPresent(Bool.self, forKey: .isRereading) ?? false
        startDate = try values.decodeIfPresent(String.self, forKey: .startDate)
        finishDate = try values.decodeIfPresent(String.self, forKey: .finishDate)
        priority = try values.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        numTimesReread = try values.decodeIfPresent(Int.self, forKey: .numTimesReread) ?? 0
        rereadValue = try values.decodeIfPresent(Int.self, forKey: .rereadValue) ?? 0
        tags = try values.decodeIfPresent([String].self, forKey: .tags) ?? []
        comments = try values.decodeIfPresent(String.self, forKey: .comments) ?? ""
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(status, forKey: .status)
        try values.encode(score, forKey: .score)
        try values.encode(numVolumesRead, forKey: .numVolumesRead)
        try values.encode(numChaptersRead, forKey: .numChaptersRead)
        try values.encode(isRereading, forKey: .isRereading)
        try values.encodeIfPresent(startDate, forKey: .startDate)
        try values.encodeIfPresent(finishDate, forKey: .finishDate)
        try values.encode(priority, forKey: .priority)
        try values.encode(numTimesReread, forKey: .numTimesReread)
        try values.encode(rereadValue, forKey: .rereadValue)
        try values.encode(tags, forKey: .tags)
        try values.encode(comments, forKey: .comments)
        try values.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }

    func semanticHash() throws -> String { try TrackerLiveHash.encodable(semanticState) }

    func semanticDifferences(from other: MALLiveEntry?) -> [String] {
        guard let other else { return ["existence"] }
        return semanticState.differences(from: other.semanticState)
    }

    private var semanticState: MALSemanticState {
        MALSemanticState(
            status: status,
            score: score,
            numVolumesRead: numVolumesRead,
            numChaptersRead: numChaptersRead,
            isRereading: isRereading,
            startDate: startDate,
            finishDate: finishDate,
            priority: priority,
            numTimesReread: numTimesReread,
            rereadValue: rereadValue,
            tags: tags,
            comments: comments
        )
    }
}

private struct MALSemanticState: Codable, Equatable {
    let status: String
    let score: Int
    let numVolumesRead: Int
    let numChaptersRead: Int
    let isRereading: Bool
    let startDate: String?
    let finishDate: String?
    let priority: Int
    let numTimesReread: Int
    let rereadValue: Int
    let tags: [String]
    let comments: String

    func differences(from other: Self) -> [String] {
        var fields: [String] = []
        if status != other.status { fields.append("status") }
        if score != other.score { fields.append("score") }
        if numVolumesRead != other.numVolumesRead { fields.append("volumes") }
        if numChaptersRead != other.numChaptersRead { fields.append("chapters") }
        if isRereading != other.isRereading { fields.append("rereading") }
        if startDate != other.startDate { fields.append("startDate") }
        if finishDate != other.finishDate { fields.append("finishDate") }
        if priority != other.priority { fields.append("priority") }
        if numTimesReread != other.numTimesReread { fields.append("repeatCount") }
        if rereadValue != other.rereadValue { fields.append("rereadValue") }
        if tags != other.tags { fields.append("tags") }
        if comments != other.comments { fields.append("comments") }
        return fields
    }
}

private actor MALLiveAPI {
    private let token: String
    private let session: URLSession

    init(token: String, session: URLSession) {
        self.token = token
        self.session = session
    }

    func entry(mediaID: Int) async throws -> MALLiveEntry? {
        var components = URLComponents(string: "https://api.myanimelist.net/v2/manga/\(mediaID)")!
        components.queryItems = [.init(name: "fields", value: "my_list_status")]
        let (data, response) = try await perform(URLRequest(url: components.url!), operation: "baseline")
        guard (response as? HTTPURLResponse)?.statusCode != 404 else { return nil }
        let payload: MALEntryPayload
        do {
            payload = try JSONDecoder().decode(MALEntryPayload.self, from: data)
        } catch {
            throw TrackerLiveFailure.invalidResponse("MyAnimeList baseline returned malformed data.")
        }
        guard payload.id == mediaID else {
            throw TrackerLiveFailure.invalidResponse("MyAnimeList returned a different media entry.")
        }
        return payload.myListStatus
    }

    func restore(_ baseline: MALLiveEntry?, mediaID: Int) async throws {
        let current = try await entry(mediaID: mediaID)
        if let baseline, baseline.semanticDifferences(from: current).isEmpty { return }
        if baseline == nil, current == nil { return }
        guard let baseline else {
            var request = URLRequest(
                url: URL(string: "https://api.myanimelist.net/v2/manga/\(mediaID)/my_list_status")!
            )
            request.httpMethod = "DELETE"
            let (_, response) = try await perform(request, operation: "cleanup-delete", acceptsNotFound: true)
            guard let status = (response as? HTTPURLResponse)?.statusCode,
                  (200..<300).contains(status) || status == 404 else {
                throw TrackerLiveFailure.cleanupFailed(["MyAnimeList existence"])
            }
            return
        }

        var request = URLRequest(
            url: URL(string: "https://api.myanimelist.net/v2/manga/\(mediaID)/my_list_status")!
        )
        request.httpMethod = "PATCH"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "status", value: baseline.status),
            .init(name: "score", value: String(baseline.score)),
            .init(name: "num_volumes_read", value: String(baseline.numVolumesRead)),
            .init(name: "num_chapters_read", value: String(baseline.numChaptersRead)),
            .init(name: "is_rereading", value: baseline.isRereading ? "true" : "false"),
            .init(name: "start_date", value: baseline.startDate ?? ""),
            .init(name: "finish_date", value: baseline.finishDate ?? ""),
            .init(name: "priority", value: String(baseline.priority)),
            .init(name: "num_times_reread", value: String(baseline.numTimesReread)),
            .init(name: "reread_value", value: String(baseline.rereadValue)),
            .init(name: "tags", value: baseline.tags.joined(separator: ",")),
            .init(name: "comments", value: baseline.comments)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        _ = try await perform(request, operation: "cleanup-restore")
    }

    private func perform(
        _ request: URLRequest,
        operation: String,
        acceptsNotFound: Bool = false
    ) async throws -> (Data, URLResponse) {
        var authenticated = request
        authenticated.timeoutInterval = 20
        authenticated.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let result = try await session.data(for: authenticated)
        guard let http = result.1 as? HTTPURLResponse else {
            throw TrackerLiveFailure.invalidResponse("MyAnimeList \(operation) returned an invalid response.")
        }
        if acceptsNotFound && http.statusCode == 404 { return result }
        guard (200..<300).contains(http.statusCode) || (operation == "baseline" && http.statusCode == 404) else {
            throw TrackerLiveFailure.invalidResponse("MyAnimeList \(operation) returned an HTTP error.")
        }
        return result
    }
}

private struct MALEntryPayload: Decodable {
    let id: Int
    let myListStatus: MALLiveEntry?
    enum CodingKeys: String, CodingKey { case id; case myListStatus = "my_list_status" }
}

private struct LiveKavitaCredentials: Sendable {
    let url: URL
    let authKey: String

    static func load(environment: [String: String]) throws -> Self {
        let bundled = bundledCredentials()
        let urlString = firstUsable(
            environment["KAVITA_LIVE_URL"],
            environment["TEST_RUNNER_KAVITA_LIVE_URL"],
            bundled.url
        )
        let authKey = firstUsable(
            environment["KAVITA_LIVE_AUTH_KEY"],
            environment["TEST_RUNNER_KAVITA_LIVE_AUTH_KEY"],
            bundled.authKey
        )
        guard let urlString, let url = URL(string: urlString), url.scheme != nil, let authKey else {
            throw TrackerLiveFailure.configuration("Live Kavita credentials were not supplied to the test bundle.")
        }
        return Self(url: url, authKey: authKey)
    }

    private static func bundledCredentials() -> (url: String?, authKey: String?) {
        let bundles = [Bundle(for: TrackerLiveValidationTests.self), .main]
            + Bundle.allBundles + Bundle.allFrameworks
        let bundleCandidates = bundles.lazy.compactMap { bundle in
            bundle.url(forResource: "kavita_creds", withExtension: "txt")
                ?? bundle.bundleURL.appending(path: "kavita_creds.txt")
        }
        let hosted = Bundle.main.builtInPlugInsURL?
            .appending(path: "TsundokuTests.xctest", directoryHint: .isDirectory)
            .appending(path: "kavita_creds.txt")
        let file = (Array(bundleCandidates) + [hosted].compactMap { $0 })
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let file, let contents = try? String(contentsOf: file, encoding: .utf8) else {
            return (nil, nil)
        }
        var url: String?
        var authKey: String?
        for line in contents.split(whereSeparator: \.isNewline) {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = line[..<separator].filter { !$0.isWhitespace }.lowercased()
            let value = String(line[line.index(after: separator)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "url" { url = value }
            if key == "authkey" { authKey = value }
        }
        return (url, authKey)
    }

    private static func firstUsable(_ candidates: String?...) -> String? {
        candidates.first { value in
            guard let value else { return false }
            return !value.isEmpty && !value.contains("$(")
        } ?? nil
    }
}

private struct KavitaLiveBaseline: Codable, Sendable {
    let series: Series
    let book: Book
    let progress: RemoteProgress

    func semanticHash() throws -> String {
        try TrackerLiveHash.encodable(semanticState)
    }

    func differences(from other: KavitaLiveBaseline) -> [String] {
        semanticState.differences(from: other.semanticState)
    }

    private var semanticState: KavitaSemanticState {
        KavitaSemanticState(
            seriesID: series.key.remoteID,
            booksCount: series.booksCount,
            booksReadCount: series.booksReadCount,
            booksInProgressCount: series.booksInProgressCount,
            bookID: book.key.remoteID,
            position: progress.position,
            completed: progress.completed,
            epubLocator: progress.epubLocator
        )
    }
}

private struct KavitaSemanticState: Codable, Equatable {
    let seriesID: String
    let booksCount: Int
    let booksReadCount: Int
    let booksInProgressCount: Int
    let bookID: String
    let position: Int?
    let completed: Bool
    let epubLocator: String?

    func differences(from other: Self) -> [String] {
        var fields: [String] = []
        if seriesID != other.seriesID { fields.append("Kavita series") }
        if booksCount != other.booksCount { fields.append("Kavita book count") }
        if booksReadCount != other.booksReadCount { fields.append("Kavita read count") }
        if booksInProgressCount != other.booksInProgressCount { fields.append("Kavita in-progress count") }
        if bookID != other.bookID { fields.append("Kavita book") }
        if position != other.position { fields.append("Kavita position") }
        if completed != other.completed { fields.append("Kavita completion") }
        if epubLocator != other.epubLocator { fields.append("Kavita locator") }
        return fields
    }
}

private actor LiveKavitaSession {
    private let seriesID: String
    private let bookID: String
    private let client: KavitaClient

    init(configuration: TrackerLiveConfiguration, credentials: LiveKavitaCredentials) throws {
        seriesID = configuration.kavitaSeriesID
        bookID = configuration.kavitaBookID
        let profile = ServerProfile(
            id: ServerID(),
            name: "Tracker live validation",
            baseURL: credentials.url,
            userID: "",
            username: "",
            isActive: true,
            kind: .kavita
        )
        client = KavitaClient(
            profile: profile,
            authKey: credentials.authKey,
            deviceID: "tsundoku-tracker-live-validation",
            userAgent: "Tsundoku-iOS/TrackerLiveValidation"
        )
    }

    func captureBaseline() async throws -> KavitaLiveBaseline {
        _ = try await client.validateConnection()
        let series = try await client.series(id: seriesID)
        guard let book = try await client.books(seriesID: seriesID).content.first(where: {
            $0.key.remoteID == bookID
        }) else {
            throw TrackerLiveFailure.preconditionFailed("The approved Kavita book was not found in the approved series.")
        }
        return KavitaLiveBaseline(
            series: series,
            book: book,
            progress: try await client.remoteProgress(for: book)
        )
    }

    func restore(_ baseline: KavitaLiveBaseline) async throws {
        let current = try await client.remoteProgress(for: baseline.book)
        guard current.position != baseline.progress.position
            || current.completed != baseline.progress.completed
            || current.epubLocator != baseline.progress.epubLocator else { return }
        if baseline.progress.completed {
            try await client.markRead(book: baseline.book)
        } else if let position = baseline.progress.position {
            try await client.markProgress(
                book: baseline.book,
                position: position,
                completed: false,
                locator: baseline.progress.epubLocator
            )
        } else {
            try await client.markUnread(book: baseline.book)
        }
    }

    func verifyRestored(to baseline: KavitaLiveBaseline) async throws {
        let readback = try await captureBaseline()
        let differences = baseline.differences(from: readback)
        guard differences.isEmpty else { throw TrackerLiveFailure.cleanupFailed(differences) }
    }
}

private actor TrackerLiveRestoration {
    private let baseline: TrackerLiveBaseline
    private let aniListAPI: AniListLiveAPI
    private let malAPI: MALLiveAPI
    private let kavita: LiveKavitaSession
    private var aniListNeedsRestore = false
    private var myAnimeListNeedsRestore = false
    private var aniListRestored = false
    private var myAnimeListRestored = false
    private var kavitaRestored = false

    init(
        baseline: TrackerLiveBaseline,
        aniListAPI: AniListLiveAPI,
        malAPI: MALLiveAPI,
        kavita: LiveKavitaSession
    ) {
        self.baseline = baseline
        self.aniListAPI = aniListAPI
        self.malAPI = malAPI
        self.kavita = kavita
    }

    func markAniListForCleanup() {
        aniListNeedsRestore = true
        aniListRestored = false
    }

    func markMyAnimeListForCleanup() {
        myAnimeListNeedsRestore = true
        myAnimeListRestored = false
    }

    func restoreAniList() async throws {
        guard !aniListRestored else { return }
        if aniListNeedsRestore {
            try await aniListAPI.restore(
                baseline.aniListEntry,
                mediaID: baseline.aniListMediaID
            )
        }
        let readback = try await aniListAPI.entry(mediaID: baseline.aniListMediaID)
        let differences: [String]
        if let expected = baseline.aniListEntry {
            differences = expected.semanticDifferences(from: readback).map { "AniList \($0)" }
        } else {
            differences = readback == nil ? [] : ["AniList existence"]
        }
        guard differences.isEmpty else { throw TrackerLiveFailure.cleanupFailed(differences) }
        aniListNeedsRestore = false
        aniListRestored = true
        TrackerLiveLog.step("anilist-cleanup", outcome: "verified")
    }

    func restoreMyAnimeList() async throws {
        guard !myAnimeListRestored else { return }
        if myAnimeListNeedsRestore {
            try await malAPI.restore(
                baseline.myAnimeListEntry,
                mediaID: baseline.myAnimeListMediaID
            )
        }
        let readback = try await malAPI.entry(mediaID: baseline.myAnimeListMediaID)
        let differences: [String]
        if let expected = baseline.myAnimeListEntry {
            differences = expected.semanticDifferences(from: readback).map { "MyAnimeList \($0)" }
        } else {
            differences = readback == nil ? [] : ["MyAnimeList existence"]
        }
        guard differences.isEmpty else { throw TrackerLiveFailure.cleanupFailed(differences) }
        myAnimeListNeedsRestore = false
        myAnimeListRestored = true
        TrackerLiveLog.step("mal-cleanup", outcome: "verified")
    }

    func restoreKavita() async throws {
        guard !kavitaRestored else { return }
        try await kavita.restore(baseline.kavita)
        try await kavita.verifyRestored(to: baseline.kavita)
        kavitaRestored = true
        TrackerLiveLog.step("kavita-cleanup", outcome: "verified")
    }

    func restoreAll() async throws {
        var failures: [String] = []
        do { try await restoreAniList() } catch let TrackerLiveFailure.cleanupFailed(fields) {
            failures += fields
        } catch { failures.append("AniList") }
        do { try await restoreMyAnimeList() } catch let TrackerLiveFailure.cleanupFailed(fields) {
            failures += fields
        } catch { failures.append("MyAnimeList") }
        do { try await restoreKavita() } catch let TrackerLiveFailure.cleanupFailed(fields) {
            failures += fields
        } catch { failures.append("Kavita") }
        guard failures.isEmpty else { throw TrackerLiveFailure.cleanupFailed(failures) }
    }
}
