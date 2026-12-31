import Foundation

struct ReaderPresentation: Hashable, Sendable, Identifiable {
    let id: UUID
    let book: Book
    let seriesTitle: String
    let seriesReadingDirection: String
    let seriesTags: [String]
    let opensDownloadedPackage: Bool

    init(
        id: UUID = UUID(),
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String],
        opensDownloadedPackage: Bool = false
    ) {
        self.id = id
        self.book = book
        self.seriesTitle = seriesTitle
        self.seriesReadingDirection = seriesReadingDirection
        self.seriesTags = seriesTags
        self.opensDownloadedPackage = opensDownloadedPackage
    }
}

enum PagedDirection: String, Codable, CaseIterable, Sendable, Identifiable {
    case leftToRight
    case rightToLeft

    var id: String { rawValue }
    var title: String { self == .leftToRight ? "Left to right" : "Right to left" }
}

enum ReaderMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case pagedLeftToRight
    case pagedRightToLeft
    case verticalContinuous

    var id: String { rawValue }
    var title: String {
        switch self {
        case .pagedLeftToRight: "Paged · Left to right"
        case .pagedRightToLeft: "Paged · Right to left"
        case .verticalContinuous: "Vertical continuous"
        }
    }

    var direction: PagedDirection? {
        switch self {
        case .pagedLeftToRight: .leftToRight
        case .pagedRightToLeft: .rightToLeft
        case .verticalContinuous: nil
        }
    }
}

enum SpreadMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case automatic
    case single
    case double
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .single: "One page"
        case .double: "Two pages"
        }
    }
}

enum WidePagePolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    case fit
    case split
    var id: String { rawValue }
}

enum CropPolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case automatic
    var id: String { rawValue }
}

enum ReaderPreferenceScope {
    case series
    case global
}

protocol ScopedReaderPreferences: Codable, Equatable, Sendable {
    static var editableFields: [ReaderPreferenceField<Self>] { get }
    static var seriesRecordPrefix: String { get }
}

struct ReaderPreferenceField<Preferences> {
    let name: String
    let differs: (Preferences, Preferences) -> Bool
    let copy: (Preferences, inout Preferences) -> Void

    init<Value: Equatable>(_ name: String, _ keyPath: WritableKeyPath<Preferences, Value>) {
        self.name = name
        differs = { $0[keyPath: keyPath] != $1[keyPath: keyPath] }
        copy = { source, destination in destination[keyPath: keyPath] = source[keyPath: keyPath] }
    }
}

struct ReaderPreferenceOverrides<Preferences: ScopedReaderPreferences>: Codable {
    private var values: Preferences
    private var fields: Set<String> = []

    init(defaults: Preferences) {
        values = defaults
    }

    var isEmpty: Bool { fields.isEmpty }

    func applying(to defaults: Preferences) -> Preferences {
        var resolved = defaults
        for field in Preferences.editableFields where fields.contains(field.name) {
            field.copy(values, &resolved)
        }
        return resolved
    }

    /// Only fields changed in this edit are saved. A global save clears those
    /// fields from this series so that it immediately adopts the new defaults.
    mutating func save(
        _ draft: Preferences,
        comparedTo baseline: Preferences,
        scope: ReaderPreferenceScope,
        defaults: inout Preferences
    ) {
        for field in Preferences.editableFields where field.differs(draft, baseline) {
            switch scope {
            case .series:
                if field.differs(draft, defaults) {
                    field.copy(draft, &values)
                    fields.insert(field.name)
                } else {
                    fields.remove(field.name)
                }
            case .global:
                field.copy(draft, &defaults)
                fields.remove(field.name)
            }
        }
    }
}

struct ReaderPreferences: ScopedReaderPreferences, Hashable {
    static let seriesRecordPrefix = "imageReader.series.v1:"

    static var editableFields: [ReaderPreferenceField<Self>] {
        [
            .init("mode", \.mode),
            .init("edgeTapPageTurns", \.edgeTapPageTurns),
            .init("doubleTapToAdvance", \.doubleTapToAdvance),
            .init("spreadMode", \.spreadMode),
            .init("widePagePolicy", \.widePagePolicy),
            .init("cropPolicy", \.cropPolicy),
            .init("pageGap", \.pageGap),
            .init("showsStatusBar", \.showsStatusBar),
            .init("keepsCoverSingle", \.keepsCoverSingle),
            .init("brightness", \.brightness)
        ]
    }

    var mode: ReaderMode
    var edgeTapPageTurns: Bool
    var doubleTapToAdvance: Bool
    var advancesOnDoubleTap: Bool { mode == .verticalContinuous && doubleTapToAdvance }
    var spreadMode: SpreadMode
    var widePagePolicy: WidePagePolicy
    var cropPolicy: CropPolicy
    var pageGap: Double
    var showsStatusBar: Bool
    var keepsCoverSingle: Bool
    var brightness: Double

    init(
        mode: ReaderMode = .pagedRightToLeft,
        edgeTapPageTurns: Bool = true,
        doubleTapToAdvance: Bool = false,
        spreadMode: SpreadMode = .automatic,
        widePagePolicy: WidePagePolicy = .fit,
        cropPolicy: CropPolicy = .none,
        pageGap: Double = 8,
        showsStatusBar: Bool = false,
        keepsCoverSingle: Bool = true,
        brightness: Double = 1
    ) {
        self.mode = mode
        self.edgeTapPageTurns = edgeTapPageTurns
        self.doubleTapToAdvance = doubleTapToAdvance
        self.spreadMode = spreadMode
        self.widePagePolicy = widePagePolicy
        self.cropPolicy = cropPolicy
        self.pageGap = pageGap
        self.showsStatusBar = showsStatusBar
        self.keepsCoverSingle = keepsCoverSingle
        self.brightness = brightness
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mode = try values.decodeIfPresent(ReaderMode.self, forKey: .mode) ?? .pagedRightToLeft
        edgeTapPageTurns = try values.decodeIfPresent(Bool.self, forKey: .edgeTapPageTurns) ?? true
        doubleTapToAdvance = try values.decodeIfPresent(Bool.self, forKey: .doubleTapToAdvance) ?? false
        spreadMode = try values.decodeIfPresent(SpreadMode.self, forKey: .spreadMode) ?? .automatic
        widePagePolicy = try values.decodeIfPresent(WidePagePolicy.self, forKey: .widePagePolicy) ?? .fit
        cropPolicy = try values.decodeIfPresent(CropPolicy.self, forKey: .cropPolicy) ?? .none
        pageGap = try values.decodeIfPresent(Double.self, forKey: .pageGap) ?? 8
        showsStatusBar = try values.decodeIfPresent(Bool.self, forKey: .showsStatusBar) ?? false
        keepsCoverSingle = try values.decodeIfPresent(Bool.self, forKey: .keepsCoverSingle) ?? true
        brightness = try values.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
    }
}

struct TrackerManualItemProgress: Hashable, Codable, Sendable {
    var chapterProgress: Int?
    var volumeProgress: Int?

    init(chapterProgress: Int? = nil, volumeProgress: Int? = nil) {
        self.chapterProgress = chapterProgress.map { max(0, $0) }
        self.volumeProgress = volumeProgress.map { max(0, $0) }
    }

    var hasKnownDimension: Bool { chapterProgress != nil || volumeProgress != nil }
}

/// Rules name the tracker dimensions they control. Automatic rules store only
/// exceptions; an empty override explicitly excludes an item. The legacy cases
/// are decode-only migration markers: they are never evaluated or published
/// until a complete provider snapshot recovers their persisted item intent.
enum TrackerProgressRule: Hashable, Sendable {
    static let schemaVersion = 3

    case chaptersFromBookNumber(offset: Int)
    case chaptersFromCompletedItemCount(offset: Int)
    case volumesFromBookNumber(offset: Int)
    case volumesFromCompletedItemCount(offset: Int)
    case automatic(overrides: [String: TrackerManualItemProgress])
    case manualPerItem([String: TrackerManualItemProgress])
    case disabled
    case legacyBookNumber(offset: Int)
    case legacyCompletedBookCount(offset: Int)
    case legacyManualPerBook([String: Int])

    var needsMigration: Bool {
        switch self {
        case .legacyBookNumber, .legacyCompletedBookCount, .legacyManualPerBook: true
        default: false
        }
    }

    var isDisabled: Bool {
        if case .disabled = self { return true }
        return false
    }

    /// Legacy links did not persist a dimension in their rule. Book metadata
    /// does, so a homogeneous complete live snapshot can recover that intent;
    /// mixed or empty catalogs deliberately remain review-required.
    func resolvingLegacyIntent(using books: [TrackerBookProgress]) -> TrackerProgressRule? {
        guard needsMigration else { return self }
        let units = Set(books.map(\.trackerProgressUnit))
        guard units.count == 1, let unit = units.first else { return nil }
        switch (self, unit) {
        case (.legacyBookNumber(let offset), .chapter):
            return .chaptersFromBookNumber(offset: offset)
        case (.legacyBookNumber(let offset), .volume):
            return .volumesFromBookNumber(offset: offset)
        case (.legacyCompletedBookCount(let offset), .chapter):
            return .chaptersFromCompletedItemCount(offset: offset)
        case (.legacyCompletedBookCount(let offset), .volume):
            return .volumesFromCompletedItemCount(offset: offset)
        case (.legacyManualPerBook(let mapping), .chapter):
            return .manualPerItem(mapping.mapValues { TrackerManualItemProgress(chapterProgress: $0) })
        case (.legacyManualPerBook(let mapping), .volume):
            return .manualPerItem(mapping.mapValues { TrackerManualItemProgress(volumeProgress: $0) })
        default:
            return nil
        }
    }
}

extension TrackerProgressRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, offset, mappings
    }

    private enum Kind: String, Codable {
        case chaptersFromBookNumber
        case chaptersFromCompletedItemCount
        case volumesFromBookNumber
        case volumesFromCompletedItemCount
        case automatic
        case manualPerItem
        case disabled
        case legacyBookNumber
        case legacyCompletedBookCount
        case legacyManualPerBook
    }

    init(from decoder: Decoder) throws {
        let current = try decoder.container(keyedBy: CodingKeys.self)
        if current.contains(.schemaVersion) {
            let version = try current.decode(Int.self, forKey: .schemaVersion)
            guard version == 2 || version == Self.schemaVersion else {
                throw DecodingError.dataCorruptedError(
                    forKey: .schemaVersion,
                    in: current,
                    debugDescription: "Unsupported tracker progress rule version \(version)."
                )
            }
            let kind = try current.decode(Kind.self, forKey: .kind)
            let offset = try current.decodeIfPresent(Int.self, forKey: .offset) ?? 0
            switch kind {
            case .chaptersFromBookNumber: self = .chaptersFromBookNumber(offset: offset)
            case .chaptersFromCompletedItemCount: self = .chaptersFromCompletedItemCount(offset: offset)
            case .volumesFromBookNumber: self = .volumesFromBookNumber(offset: offset)
            case .volumesFromCompletedItemCount: self = .volumesFromCompletedItemCount(offset: offset)
            case .automatic:
                self = .automatic(overrides: try current.decode([String: TrackerManualItemProgress].self, forKey: .mappings))
            case .manualPerItem:
                self = .manualPerItem(
                    try current.decode([String: TrackerManualItemProgress].self, forKey: .mappings)
                )
            case .disabled: self = .disabled
            case .legacyBookNumber: self = .legacyBookNumber(offset: offset)
            case .legacyCompletedBookCount: self = .legacyCompletedBookCount(offset: offset)
            case .legacyManualPerBook:
                let values = try current.decode([String: TrackerManualItemProgress].self, forKey: .mappings)
                self = .legacyManualPerBook(values.compactMapValues(\.chapterProgress))
            }
            return
        }

        // Swift's synthesized enum representation used by builds through 90.
        let legacy = try decoder.container(keyedBy: TrackerRuleDynamicCodingKey.self)
        if let key = TrackerRuleDynamicCodingKey(stringValue: "bookNumber"), legacy.contains(key) {
            let value = try legacy.nestedContainer(keyedBy: TrackerRuleDynamicCodingKey.self, forKey: key)
            self = .legacyBookNumber(offset: try value.decode(Int.self, forKey: .init(stringValue: "offset")!))
            return
        }
        if let key = TrackerRuleDynamicCodingKey(stringValue: "completedBookCount"), legacy.contains(key) {
            let value = try legacy.nestedContainer(keyedBy: TrackerRuleDynamicCodingKey.self, forKey: key)
            self = .legacyCompletedBookCount(offset: try value.decode(Int.self, forKey: .init(stringValue: "offset")!))
            return
        }
        if let key = TrackerRuleDynamicCodingKey(stringValue: "manualPerBook"), legacy.contains(key) {
            let value = try legacy.nestedContainer(keyedBy: TrackerRuleDynamicCodingKey.self, forKey: key)
            let mapping = try value.decode(
                [String: Int].self,
                forKey: .init(stringValue: "_0")!
            )
            self = .legacyManualPerBook(mapping)
            return
        }
        throw DecodingError.dataCorrupted(
            .init(codingPath: decoder.codingPath, debugDescription: "Unknown tracker progress rule.")
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let version: Int
        if case .automatic = self { version = Self.schemaVersion } else { version = 2 }
        try container.encode(version, forKey: .schemaVersion)
        switch self {
        case .chaptersFromBookNumber(let offset):
            try container.encode(Kind.chaptersFromBookNumber, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .chaptersFromCompletedItemCount(let offset):
            try container.encode(Kind.chaptersFromCompletedItemCount, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .volumesFromBookNumber(let offset):
            try container.encode(Kind.volumesFromBookNumber, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .volumesFromCompletedItemCount(let offset):
            try container.encode(Kind.volumesFromCompletedItemCount, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .automatic(let overrides):
            try container.encode(Kind.automatic, forKey: .kind)
            try container.encode(overrides, forKey: .mappings)
        case .manualPerItem(let mappings):
            try container.encode(Kind.manualPerItem, forKey: .kind)
            try container.encode(mappings, forKey: .mappings)
        case .disabled:
            try container.encode(Kind.disabled, forKey: .kind)
        case .legacyBookNumber(let offset):
            try container.encode(Kind.legacyBookNumber, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .legacyCompletedBookCount(let offset):
            try container.encode(Kind.legacyCompletedBookCount, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .legacyManualPerBook(let mapping):
            try container.encode(Kind.legacyManualPerBook, forKey: .kind)
            try container.encode(
                mapping.mapValues { TrackerManualItemProgress(chapterProgress: $0) },
                forKey: .mappings
            )
        }
    }
}

private struct TrackerRuleDynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

struct TrackerBookProgress: Hashable, Codable, Sendable {
    let bookID: String
    let numberSort: Double
    let completed: Bool
    let trackerProgressUnit: TrackerProgressUnit
    let title: String?
    let number: String?
    let fileName: String?
    let isSpecial: Bool?

    init(
        bookID: String,
        numberSort: Double,
        completed: Bool,
        trackerProgressUnit: TrackerProgressUnit = .chapter,
        title: String? = nil,
        number: String? = nil,
        fileName: String? = nil,
        isSpecial: Bool? = nil
    ) {
        self.bookID = bookID
        self.numberSort = numberSort
        self.completed = completed
        self.trackerProgressUnit = trackerProgressUnit
        self.title = title
        self.number = number
        self.fileName = fileName
        self.isSpecial = isSpecial
    }
    init(book: Book) {
        self.init(bookID: book.key.remoteID, numberSort: book.numberSort, completed: book.completed,
                  trackerProgressUnit: book.trackerProgressUnit, title: book.title,
                  number: book.number, fileName: book.trackerFileName, isSpecial: book.trackerIsSpecial)
    }
}

struct TrackerDesiredState: Codable, Equatable, Sendable {
    let chapterProgress: Int?
    let volumeProgress: Int?
    let status: TrackerListStatus

    var hasKnownProgress: Bool { chapterProgress != nil || volumeProgress != nil }
}

struct TrackerProgressIssue: Equatable, Sendable {
    let message: String
    let blocksPublishing: Bool
}

struct TrackerProgressEvaluation: Equatable, Sendable {
    let desiredState: TrackerDesiredState?
    let issues: [TrackerProgressIssue]

    var canPublish: Bool {
        desiredState != nil && !issues.contains(where: \.blocksPublishing)
    }

    var notice: String? {
        let messages = issues.map(\.message)
        return messages.isEmpty ? nil : messages.joined(separator: " ")
    }
}

struct TrackerSeriesBookSnapshot: Equatable, Sendable {
    let bookID: String
    let numberSort: Double
    let currentPage: Int?
    let pageCount: Int
    let completed: Bool
    let trackerProgressUnit: TrackerProgressUnit
    var title: String? = nil
    var number: String? = nil
    var fileName: String? = nil
    var isSpecial: Bool? = nil

    var progress: TrackerBookProgress {
        TrackerBookProgress(
            bookID: bookID,
            numberSort: numberSort,
            completed: completed,
            trackerProgressUnit: trackerProgressUnit,
            title: title, number: number, fileName: fileName, isSpecial: isSpecial
        )
    }
}

/// A tracker update may only be calculated from this explicitly complete live
/// provider result. Cached rows never manufacture this proof.
struct TrackerSeriesSnapshot: Equatable, Sendable {
    let serverID: String
    let seriesID: String
    let books: [TrackerSeriesBookSnapshot]
    let expectedBookCount: Int
    let providerRevision: Date?
    let fetchedAt: Date
    let cameFromCompleteLiveResponse: Bool
    // Retain the actual provider catalog for presentation reconciliation only.
    // Publishing still requires the independently validated snapshot above.
    var liveSeries: Series? = nil
    var liveBooks: [Book]? = nil

    var canPublish: Bool {
        cameFromCompleteLiveResponse
            && expectedBookCount == books.count
            && Set(books.map(\.bookID)).count == books.count
    }

    static func live(series: Series, books: [Book], fetchedAt: Date = .now) -> TrackerSeriesSnapshot? {
        guard books.allSatisfy({ $0.seriesKey == series.key }) else { return nil }
        let ordered = books.sorted {
            if $0.numberSort != $1.numberSort { return $0.numberSort < $1.numberSort }
            return $0.key.remoteID.localizedStandardCompare($1.key.remoteID) == .orderedAscending
        }
        let snapshot = TrackerSeriesSnapshot(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID,
            books: ordered.map {
                TrackerSeriesBookSnapshot(
                    bookID: $0.key.remoteID,
                    numberSort: $0.numberSort,
                    currentPage: $0.readPage,
                    pageCount: $0.pageCount,
                    completed: $0.completed,
                    trackerProgressUnit: $0.trackerProgressUnit,
                    title: $0.title, number: $0.number, fileName: $0.trackerFileName, isSpecial: $0.trackerIsSpecial
                )
            },
            expectedBookCount: series.booksCount,
            providerRevision: series.lastModified,
            fetchedAt: fetchedAt,
            cameFromCompleteLiveResponse: true, liveSeries: series, liveBooks: books
        )
        return snapshot.canPublish ? snapshot : nil
    }
}

enum TrackerLinkState: String, Codable, Sendable {
    case pendingReconciliation
    case active
    case reviewRequired
    case needsRuleReview
}

enum TrackerInitialReconciliationDecision: String, Codable, Equatable, Sendable {
    case createRemoteEntry
    case alreadyEqual
    case providerAhead
    case reviewRequired
}

struct TrackerLinkReconciliation: Codable, Equatable, Sendable {
    let desiredChapterProgress: Int?
    let desiredVolumeProgress: Int?
    let desiredStatus: TrackerListStatus
    let remoteEntry: TrackerRemoteEntry?
    let decision: TrackerInitialReconciliationDecision
    let observedAt: Date
}

enum TrackerLinkOutcome: Equatable, Sendable {
    case linked
    case deferred
    case reviewRequired(TrackerLinkReconciliation)
    case ruleReviewRequired(String)
}

enum TrackerInitialReconciliationPolicy {
    static func decision(
        desired: TrackerDesiredState,
        remote: TrackerRemoteEntryResult
    ) -> TrackerInitialReconciliationDecision {
        guard case .entry(let entry) = remote else { return .createRemoteEntry }
        guard entry.status == .current || entry.status == .completed else { return .reviewRequired }

        let chapterComparison = desired.chapterProgress.map { entry.chapterProgress.compare(to: $0) }
        let volumeComparison = desired.volumeProgress.map { (entry.volumeProgress ?? 0).compare(to: $0) }
        let statusComparison: ComparisonResult = {
            if entry.status == desired.status { return .orderedSame }
            return entry.status == .completed ? .orderedDescending : .orderedAscending
        }()
        let comparisons = [chapterComparison, volumeComparison, statusComparison].compactMap { $0 }
        if comparisons.allSatisfy({ $0 == .orderedSame }) { return .alreadyEqual }
        if comparisons.allSatisfy({ $0 != .orderedDescending }) { return .providerAhead }
        return .reviewRequired
    }
}

struct TrackerProgressFingerprint: Equatable, Sendable {
    let value: String

    init(
        linkID: String,
        service: TrackerService,
        mediaID: Int,
        update: TrackerDesiredState,
        rule: TrackerProgressRule
    ) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let ruleRevision = ((try? encoder.encode(rule)) ?? Data()).base64EncodedString()
        value = [
            "v2", linkID, service.rawValue, String(mediaID), update.chapterProgress.map(String.init) ?? "-",
            update.volumeProgress.map(String.init) ?? "-", update.status.rawValue, ruleRevision
        ].joined(separator: "|")
    }
}

private extension Int {
    func compare(to other: Int) -> ComparisonResult {
        if self < other { return .orderedAscending }
        if self > other { return .orderedDescending }
        return .orderedSame
    }
}

enum TrackerProgressCalculator {
    private struct NumberProjection {
        let current: Int
        let total: Int
        let fullyAccounted: Bool
    }

    static func evaluate(
        rule: TrackerProgressRule,
        books: [TrackerBookProgress],
        trackerChapterTotal: Int? = nil,
        trackerVolumeTotal: Int? = nil
    ) -> TrackerProgressEvaluation {
        guard !rule.isDisabled else { return TrackerProgressEvaluation(desiredState: nil, issues: []) }
        guard !books.isEmpty else {
            return TrackerProgressEvaluation(
                desiredState: nil,
                issues: [TrackerProgressIssue(
                    message: "The live catalog has no eligible items, so progress cannot be derived safely.",
                    blocksPublishing: true
                )]
            )
        }
        guard !rule.needsMigration else {
            return TrackerProgressEvaluation(
                desiredState: nil,
                issues: [TrackerProgressIssue(
                    message: "Choose whether each item represents a chapter or a volume before progress can sync.",
                    blocksPublishing: true
                )]
            )
        }

        if case .automatic(let overrides) = rule {
            return TrackerAutomaticMapping.evaluate(books: books, overrides: overrides,
                chapterTotal: trackerChapterTotal, volumeTotal: trackerVolumeTotal)
        }

        var chapterProgress: Int?
        var volumeProgress: Int?
        var chapterTotal: Int?
        var volumeTotal: Int?
        var fullyAccounted = true
        var issues: [TrackerProgressIssue] = []

        switch rule {
        case .chaptersFromBookNumber(let offset):
            let projection = numberProjection(books: books, offset: offset)
            chapterProgress = projection.current
            chapterTotal = projection.total
            fullyAccounted = projection.fullyAccounted
        case .chaptersFromCompletedItemCount(let offset):
            chapterProgress = prefixCompletionCount(books) + offset
            chapterProgress = max(0, chapterProgress ?? 0)
            chapterTotal = max(0, books.count + offset)
        case .volumesFromBookNumber(let offset):
            let projection = numberProjection(books: books, offset: offset)
            volumeProgress = projection.current
            volumeTotal = projection.total
            fullyAccounted = projection.fullyAccounted
        case .volumesFromCompletedItemCount(let offset):
            volumeProgress = max(0, prefixCompletionCount(books) + offset)
            volumeTotal = max(0, books.count + offset)
        case .manualPerItem(let mapping):
            let ordered = orderedBooks(books)
            let currentMappings = ordered.compactMap { mapping[$0.bookID] }
            let controlledChapters = currentMappings.contains { $0.chapterProgress != nil }
            let controlledVolumes = currentMappings.contains { $0.volumeProgress != nil }
            guard controlledChapters || controlledVolumes else {
                return TrackerProgressEvaluation(
                    desiredState: nil,
                    issues: [TrackerProgressIssue(
                        message: "Custom mapping must provide at least one chapter or volume value.",
                        blocksPublishing: true
                    )]
                )
            }
            let completedPrefix = ordered.prefix { $0.completed }
            let missingCompleted = completedPrefix.contains { mapping[$0.bookID]?.hasKnownDimension != true }
            let missingAny = ordered.contains { mapping[$0.bookID]?.hasKnownDimension != true }
            let completedMappings = completedPrefix.compactMap { mapping[$0.bookID] }
            if controlledChapters {
                chapterProgress = completedMappings.compactMap(\.chapterProgress).max() ?? 0
                chapterTotal = currentMappings.compactMap(\.chapterProgress).max() ?? 0
            }
            if controlledVolumes {
                volumeProgress = completedMappings.compactMap(\.volumeProgress).max() ?? 0
                volumeTotal = currentMappings.compactMap(\.volumeProgress).max() ?? 0
            }
            fullyAccounted = !missingAny
            if missingCompleted {
                issues.append(TrackerProgressIssue(
                    message: "A completed item has no custom tracker value.",
                    blocksPublishing: true
                ))
            } else if missingAny {
                issues.append(TrackerProgressIssue(
                    message: "Every item needs a custom value before this series can be marked completed.",
                    blocksPublishing: false
                ))
            }
        case .automatic, .disabled, .legacyBookNumber, .legacyCompletedBookCount, .legacyManualPerBook:
            break
        }

        if !fullyAccounted {
            issues.append(TrackerProgressIssue(
                message: "Gaps, duplicate numbers, or decimal/special items prevent automatic completion.",
                blocksPublishing: false
            ))
        }
        if let trackerChapterTotal, trackerChapterTotal > 0, let chapterTotal,
           trackerChapterTotal != chapterTotal {
            issues.append(totalMismatchIssue(
                dimension: "chapter",
                provider: chapterTotal,
                tracker: trackerChapterTotal
            ))
        }
        if let trackerVolumeTotal, trackerVolumeTotal > 0, let volumeTotal,
           trackerVolumeTotal != volumeTotal {
            issues.append(totalMismatchIssue(
                dimension: "volume",
                provider: volumeTotal,
                tracker: trackerVolumeTotal
            ))
        }

        let allComplete = !books.isEmpty && books.allSatisfy(\.completed)
        let hasTotalMismatch = issues.contains { $0.message.contains("does not match the tracker total") }
        let status: TrackerListStatus = allComplete && fullyAccounted && !hasTotalMismatch
            ? .completed
            : .current
        return TrackerProgressEvaluation(
            desiredState: TrackerDesiredState(
                chapterProgress: chapterProgress,
                volumeProgress: volumeProgress,
                status: status
            ),
            issues: issues
        )
    }

    private static func orderedBooks(_ books: [TrackerBookProgress]) -> [TrackerBookProgress] {
        books.sorted {
            if $0.numberSort != $1.numberSort { return $0.numberSort < $1.numberSort }
            return $0.bookID.localizedStandardCompare($1.bookID) == .orderedAscending
        }
    }

    private static func prefixCompletionCount(_ books: [TrackerBookProgress]) -> Int {
        orderedBooks(books).prefix { $0.completed }.count
    }

    private static func numberProjection(
        books: [TrackerBookProgress],
        offset: Int
    ) -> NumberProjection {
        let mapped: [(book: TrackerBookProgress, value: Int)] = books.compactMap { book in
            guard book.numberSort.isFinite,
                  abs(book.numberSort.rounded() - book.numberSort) < 0.000_001 else { return nil }
            let value = Int(book.numberSort.rounded()) + offset
            return (book, value)
        }
        let grouped = Dictionary(grouping: mapped.filter { $0.value > 0 }, by: \.value)
        let uniqueValues = Set(grouped.compactMap { $0.value.count == 1 ? $0.key : nil })
        let maximum = uniqueValues.max() ?? 0
        let firstExpected = max(1, 1 + offset)
        let isSequential = maximum < firstExpected || uniqueValues == Set(firstExpected...maximum)
        let fullyAccounted = mapped.count == books.count
            && grouped.values.allSatisfy { $0.count == 1 }
            && isSequential
        var current = 0
        let precedingItemsAreComplete = mapped.filter { $0.value <= 0 }.allSatisfy { $0.book.completed }
        if precedingItemsAreComplete, maximum >= firstExpected {
            for value in firstExpected...maximum {
                guard let item = grouped[value]?.first, grouped[value]?.count == 1, item.book.completed else { break }
                current = value
            }
        }
        return NumberProjection(current: current, total: maximum, fullyAccounted: fullyAccounted)
    }

    private static func totalMismatchIssue(
        dimension: String,
        provider: Int,
        tracker: Int
    ) -> TrackerProgressIssue {
        TrackerProgressIssue(
            message: "The mapped \(dimension) total (\(provider)) does not match the tracker total (\(tracker)); progress can sync, but completion needs review.",
            blocksPublishing: false
        )
    }
}

struct ReadingCheckpoint: Hashable, Codable, Sendable {
    let book: BookKey
    var page: Int
    var pageCount: Int
    var completed: Bool
    var observedAt: Date
    var intentionalRegression: Bool
    var forceWrite: Bool?
    var remoteContext: RemoteBookContext?
    var epubLocator: String?
    var providerAcknowledgedAt: Date?

    init(
        book: BookKey,
        zeroBasedPage: Int,
        pageCount: Int,
        completed: Bool = false,
        observedAt: Date = .now,
        intentionalRegression: Bool = false,
        forceWrite: Bool = false,
        remoteContext: RemoteBookContext? = nil,
        epubLocator: String? = nil
    ) {
        self.book = book
        page = max(0, zeroBasedPage) + 1
        self.pageCount = pageCount
        self.completed = completed || page >= pageCount
        self.observedAt = observedAt
        self.intentionalRegression = intentionalRegression
        self.forceWrite = forceWrite ? true : nil
        self.remoteContext = remoteContext
        self.epubLocator = epubLocator
    }

    init(
        book: Book,
        zeroBasedPage: Int,
        pageCount: Int? = nil,
        completed: Bool = false,
        observedAt: Date = .now,
        intentionalRegression: Bool = false,
        forceWrite: Bool = false,
        epubLocator: String? = nil
    ) {
        self.init(
            book: book.key,
            zeroBasedPage: zeroBasedPage,
            pageCount: pageCount ?? book.pageCount,
            completed: completed,
            observedAt: observedAt,
            intentionalRegression: intentionalRegression,
            forceWrite: forceWrite,
            remoteContext: book.remoteContext,
            epubLocator: epubLocator
        )
        // EPUB positions count sections, not rendered pages. The reader decides
        // whether the last section has actually been finished.
        if book.contentKind == .epub { self.completed = completed }
    }
}

struct RemoteProgress: Hashable, Codable, Sendable {
    let position: Int?
    let completed: Bool
    let modifiedAt: Date?
    let epubLocator: String?
    var unreadEPUBLocator: String? = nil
}

struct SupersededProgressWrite: Codable {
    let checkpoint: ReadingCheckpoint
    let previousModifiedAt: Date?
    let startedAt: Date
    let acknowledgedAt: Date
    var normalizesFirstPageToUnread: Bool? = nil

    func matches(_ remote: RemoteProgress) -> Bool {
        guard let modifiedAt = remote.modifiedAt,
              modifiedAt > (previousModifiedAt ?? .distantPast),
              modifiedAt >= startedAt, modifiedAt <= acknowledgedAt else { return false }
        let locator = checkpoint.epubLocator?.nilIfEmpty
        if remote.position == nil, !remote.completed {
            if checkpoint.pageCount == 1, !checkpoint.completed, let locator {
                return remote.unreadEPUBLocator == locator
            }
            if normalizesFirstPageToUnread == true { return true }
        }
        return remote.position == checkpoint.page && remote.completed == checkpoint.completed
            && remote.epubLocator?.nilIfEmpty == locator
    }
}

enum EPUBReaderMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case paged
    case scrolling

    var id: String { rawValue }
    var title: String {
        switch self {
        case .paged: "Paged"
        case .scrolling: "Vertical scroll"
        }
    }
}

enum EPUBTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case dark
    case black
    case light
    case sepia

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum EPUBFontFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case publisher
    case system
    case serif
    case athelas
    case charter
    case iowanOldStyle
    case baskerville
    case libron

    var id: String { rawValue }
    var title: String {
        switch self {
        case .publisher: "Book default"
        case .system: "System Sans"
        case .serif: "New York"
        case .athelas: "Athelas"
        case .charter: "Charter"
        case .iowanOldStyle: "Iowan Old Style"
        case .baskerville: "Baskerville"
        case .libron: "Libron"
        }
    }

    var cssFamily: String {
        switch self {
        case .publisher: "inherit"
        case .system: "-apple-system, system-ui, sans-serif"
        case .serif: "ui-serif, \"New York\", Georgia, serif"
        case .athelas: "Athelas, Charter, Georgia, serif"
        case .charter: "Charter, \"Iowan Old Style\", Georgia, serif"
        case .iowanOldStyle: "\"Iowan Old Style\", Palatino, Georgia, serif"
        case .baskerville: "Baskerville, Georgia, serif"
        case .libron: "\"Tsundoku Libron\", \"Iowan Old Style\", Georgia, serif"
        }
    }
}

enum EPUBTextAlignment: String, Codable, CaseIterable, Sendable, Identifiable {
    case publisher
    case left
    case justified

    var id: String { rawValue }
    var title: String {
        switch self {
        case .publisher: "Book default"
        case .left: "Left"
        case .justified: "Justified"
        }
    }
}

enum EPUBParagraphStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case publisher
    case margin
    case indented

    var id: String { rawValue }
    var title: String {
        switch self {
        case .publisher: "Book default"
        case .margin: "Start at margin"
        case .indented: "Indented"
        }
    }
}

struct EPUBReaderPreferences: ScopedReaderPreferences, Hashable {
    static let seriesRecordPrefix = "epubReader.series.v1:"

    static var editableFields: [ReaderPreferenceField<Self>] {
        [
            .init("twoPageLandscape", \.twoPageLandscape),
            .init("mode", \.mode),
            .init("edgeTapPageTurns", \.edgeTapPageTurns),
            .init("doubleTapToAdvance", \.doubleTapToAdvance),
            .init("theme", \.theme),
            .init("fontFamily", \.fontFamily),
            .init("fontSize", \.fontSize),
            .init("lineHeight", \.lineHeight),
            .init("horizontalMargin", \.horizontalMargin),
            .init("textAlignment", \.textAlignment),
            .init("paragraphStyle", \.paragraphStyle),
            .init("characterSpacing", \.characterSpacing),
            .init("wordSpacing", \.wordSpacing)
        ]
    }

    var twoPageLandscape: Bool
    var mode: EPUBReaderMode
    var edgeTapPageTurns: Bool
    var doubleTapToAdvance: Bool
    var advancesOnDoubleTap: Bool { mode == .scrolling && doubleTapToAdvance }
    var theme: EPUBTheme
    var fontFamily: EPUBFontFamily
    var fontSize: Double
    var lineHeight: Double
    var horizontalMargin: Double
    var textAlignment: EPUBTextAlignment
    var paragraphStyle: EPUBParagraphStyle
    var characterSpacing: Double
    var wordSpacing: Double

    static var appDefault: Self { Self() }

    init(
        twoPageLandscape: Bool = true,
        mode: EPUBReaderMode = .paged,
        edgeTapPageTurns: Bool = true,
        doubleTapToAdvance: Bool = false,
        theme: EPUBTheme = .dark,
        fontFamily: EPUBFontFamily = .publisher,
        fontSize: Double = 18,
        lineHeight: Double = 1.55,
        horizontalMargin: Double = 24,
        textAlignment: EPUBTextAlignment = .publisher,
        paragraphStyle: EPUBParagraphStyle = .publisher,
        characterSpacing: Double = 0,
        wordSpacing: Double = 0
    ) {
        self.twoPageLandscape = twoPageLandscape
        self.mode = mode
        self.edgeTapPageTurns = edgeTapPageTurns
        self.doubleTapToAdvance = doubleTapToAdvance
        self.theme = theme
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineHeight = lineHeight
        self.horizontalMargin = horizontalMargin
        self.textAlignment = textAlignment
        self.paragraphStyle = paragraphStyle
        self.characterSpacing = characterSpacing
        self.wordSpacing = wordSpacing
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        twoPageLandscape = try values.decodeIfPresent(Bool.self, forKey: .twoPageLandscape) ?? true
        mode = try values.decodeIfPresent(EPUBReaderMode.self, forKey: .mode) ?? .paged
        edgeTapPageTurns = try values.decodeIfPresent(Bool.self, forKey: .edgeTapPageTurns) ?? true
        doubleTapToAdvance = try values.decodeIfPresent(Bool.self, forKey: .doubleTapToAdvance) ?? false
        theme = try values.decodeIfPresent(EPUBTheme.self, forKey: .theme) ?? .dark
        fontFamily = try values.decodeIfPresent(EPUBFontFamily.self, forKey: .fontFamily) ?? .publisher
        fontSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? 18
        lineHeight = try values.decodeIfPresent(Double.self, forKey: .lineHeight) ?? 1.55
        horizontalMargin = try values.decodeIfPresent(Double.self, forKey: .horizontalMargin) ?? 24
        textAlignment = try values.decodeIfPresent(EPUBTextAlignment.self, forKey: .textAlignment) ?? .publisher
        paragraphStyle = try values.decodeIfPresent(EPUBParagraphStyle.self, forKey: .paragraphStyle) ?? .publisher
        characterSpacing = try values.decodeIfPresent(Double.self, forKey: .characterSpacing) ?? 0
        wordSpacing = try values.decodeIfPresent(Double.self, forKey: .wordSpacing) ?? 0
    }
}

struct EPUBReaderPreset: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    var name: String
    var preferences: EPUBReaderPreferences

    init(id: UUID = UUID(), name: String, preferences: EPUBReaderPreferences) {
        self.id = id
        self.name = name
        self.preferences = preferences
    }
}

struct EPUBReaderSettings: Codable, Hashable, Sendable {
    var preferences: EPUBReaderPreferences
    var presets: [EPUBReaderPreset]

    init(
        preferences: EPUBReaderPreferences = EPUBReaderPreferences(),
        presets: [EPUBReaderPreset] = []
    ) {
        self.preferences = preferences
        self.presets = presets
    }

    static func normalizedPresetName(_ value: String) -> String {
        String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    @discardableResult
    mutating func savePreset(
        named proposedName: String,
        preferences: EPUBReaderPreferences,
        replacing presetID: UUID? = nil
    ) -> EPUBReaderPreset? {
        let name = Self.normalizedPresetName(proposedName)
        guard !name.isEmpty else { return nil }

        let existingIndex = presets.firstIndex { preset in
            preset.id == presetID || preset.name.caseInsensitiveCompare(name) == .orderedSame
        }
        let preset: EPUBReaderPreset
        if let existingIndex {
            preset = EPUBReaderPreset(id: presets[existingIndex].id, name: name, preferences: preferences)
            presets[existingIndex] = preset
        } else {
            preset = EPUBReaderPreset(name: name, preferences: preferences)
            presets.append(preset)
        }
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.preferences = preferences
        return preset
    }

    mutating func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
    }
}

enum ReaderProgressChoiceOrigin: Hashable, Sendable {
    case tsundoku
    case provider(String)

    var label: String {
        switch self {
        case .tsundoku: "Tsundoku"
        case .provider(let name): name
        }
    }
}

struct ReaderProgressChoice: Hashable, Sendable, Identifiable {
    let origin: ReaderProgressChoiceOrigin
    let oneBasedPage: Int

    var id: String {
        switch origin {
        case .tsundoku: "tsundoku"
        case .provider(let name): "provider:\(name)"
        }
    }

    var label: String { origin.label }
    var zeroBasedPage: Int { max(0, oneBasedPage - 1) }
}

struct ReaderProgressConflict: Hashable, Sendable {
    let local: ReaderProgressChoice
    let source: ReaderProgressChoice
    let pageCount: Int

    var choices: [ReaderProgressChoice] { [local, source] }
}

enum ReaderProgressConflictPolicy {
    static func conflict(
        localOneBasedPage: Int?,
        sourceOneBasedPage: Int?,
        sourceCompleted: Bool,
        sourceOrigin: ReaderProgressChoiceOrigin,
        pageCount: Int
    ) -> ReaderProgressConflict? {
        guard pageCount > 0 else { return nil }
        guard let localPage = localOneBasedPage else { return nil }
        let normalizedLocal = clamp(localPage, pageCount: pageCount)
        let normalizedSource = clamp(
            sourceCompleted ? pageCount : sourceOneBasedPage ?? 1,
            pageCount: pageCount
        )
        guard normalizedLocal != normalizedSource else { return nil }
        return ReaderProgressConflict(
            local: ReaderProgressChoice(origin: .tsundoku, oneBasedPage: normalizedLocal),
            source: ReaderProgressChoice(origin: sourceOrigin, oneBasedPage: normalizedSource),
            pageCount: pageCount
        )
    }

    private static func clamp(_ oneBasedPage: Int, pageCount: Int) -> Int {
        min(max(1, oneBasedPage), pageCount)
    }
}

enum ProgressConflictResolution: Equatable, Sendable {
    case keepRemote
    case pushLocal
    case pushCompletion
    case pushRegression
}

struct ProgressMergePolicy: Sendable {
    static func pendingTakesPrecedence(
        _ checkpoint: ReadingCheckpoint, over remoteModifiedAt: Date?, supersededWrite: Bool = false
    ) -> Bool {
        if checkpoint.forceWrite == true || checkpoint.intentionalRegression || supersededWrite { return true }
        guard let remoteModifiedAt else { return true }
        // A provider date can be rounded to the same timestamp as this
        // unsent reading event. Keep the durable user action on a tie.
        return checkpoint.observedAt >= remoteModifiedAt
    }

    func resolve(
        local: ReadingCheckpoint,
        remotePage: Int?,
        remoteCompleted: Bool,
        remoteObservedAt: Date?,
        remoteEPUBLocator: String? = nil,
        supersededWrite: Bool = false
    ) -> ProgressConflictResolution {
        if local.forceWrite == true {
            if local.completed { return .pushCompletion }
            guard let remotePage else { return .pushLocal }
            if remoteCompleted || local.page < remotePage { return .pushRegression }
            if local.page > remotePage { return .pushLocal }
            return local.epubLocator?.nilIfEmpty == remoteEPUBLocator?.nilIfEmpty
                ? .keepRemote
                : .pushLocal
        }
        if local.intentionalRegression { return .pushRegression }
        guard Self.pendingTakesPrecedence(local, over: remoteObservedAt, supersededWrite: supersededWrite) else {
            return .keepRemote
        }
        if local.completed { return .pushCompletion }
        guard let remotePage else { return .pushLocal }
        if remoteCompleted || local.page < remotePage { return .pushRegression }
        if local.page == remotePage {
            // An EPUB's provider page is its spine/section. Reading can advance
            // many rendered pages without changing that value, so a newer XPath
            // still needs to be written even when the section is unchanged.
            if let locator = local.epubLocator?.nilIfEmpty,
               locator != remoteEPUBLocator?.nilIfEmpty {
                return .pushLocal
            }
            return .keepRemote
        }
        return .pushLocal
    }
}


struct ReaderResumeLocation: Equatable {
    let page: Int
    let locator: String?

    static func resolve(
        remote: RemoteProgress?, pending: ReadingCheckpoint?, saved: ReadingCheckpoint?,
        historyPage: Int?, historyDate: Date?, supersededWrite: Bool = false,
        offlineFallbackPage: Int? = nil
    ) -> Self {
        if let pending, ProgressMergePolicy.pendingTakesPrecedence(
            pending, over: remote?.modifiedAt, supersededWrite: supersededWrite
        ) {
            return Self(page: pending.page, locator: pending.epubLocator)
        }
        if let remote {
            return Self(page: remote.position ?? 1, locator: remote.position == nil ? nil : remote.epubLocator)
        }
        if let saved {
            if let historyPage, let historyDate, historyDate > saved.observedAt, historyPage != saved.page {
                return Self(page: historyPage, locator: nil)
            }
            return Self(page: saved.page, locator: saved.epubLocator)
        }
        return Self(page: historyPage ?? offlineFallbackPage ?? 1, locator: nil)
    }

    func zeroBasedPage(pageCount: Int) -> Int {
        min(max(0, page - 1), max(0, pageCount - 1))
    }
}
