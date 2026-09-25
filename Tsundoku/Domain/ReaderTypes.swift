import Foundation

struct ReaderPresentation: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    var book: Book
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

enum ReaderPresentationPersistence {
    static let key = "readerPresentation.active.v1"

    static func load(from defaults: UserDefaults) -> ReaderPresentation? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let presentation = try? JSONDecoder().decode(ReaderPresentation.self, from: data) else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return presentation
    }

    static func save(_ presentation: ReaderPresentation?, to defaults: UserDefaults) {
        guard let presentation,
              let data = try? JSONEncoder().encode(presentation) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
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

struct ReaderPreferences: Codable, Hashable, Sendable {
    var mode: ReaderMode
    var spreadMode: SpreadMode
    var widePagePolicy: WidePagePolicy
    var cropPolicy: CropPolicy
    var pageGap: Double
    var showsStatusBar: Bool
    var keepsCoverSingle: Bool
    var brightness: Double

    init(
        mode: ReaderMode = .pagedRightToLeft,
        spreadMode: SpreadMode = .automatic,
        widePagePolicy: WidePagePolicy = .fit,
        cropPolicy: CropPolicy = .none,
        pageGap: Double = 8,
        showsStatusBar: Bool = false,
        keepsCoverSingle: Bool = true,
        brightness: Double = 1
    ) {
        self.mode = mode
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
        spreadMode = try values.decodeIfPresent(SpreadMode.self, forKey: .spreadMode) ?? .automatic
        widePagePolicy = try values.decodeIfPresent(WidePagePolicy.self, forKey: .widePagePolicy) ?? .fit
        cropPolicy = try values.decodeIfPresent(CropPolicy.self, forKey: .cropPolicy) ?? .none
        pageGap = try values.decodeIfPresent(Double.self, forKey: .pageGap) ?? 8
        showsStatusBar = try values.decodeIfPresent(Bool.self, forKey: .showsStatusBar) ?? false
        keepsCoverSingle = try values.decodeIfPresent(Bool.self, forKey: .keepsCoverSingle) ?? true
        brightness = try values.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
    }
}

enum TrackerProgressRule: Hashable, Codable, Sendable {
    case bookNumber(offset: Int)
    case completedBookCount(offset: Int)
    case manualPerBook([String: Int])

    func progress(completedBooks: [TrackerBookProgress]) -> Int {
        switch self {
        case .bookNumber(let offset):
            let number = completedBooks.filter(\.completed).map(\.numberSort).max() ?? 0
            return max(0, Int(floor(number)) + offset)
        case .completedBookCount(let offset):
            return max(0, completedBooks.filter(\.completed).count + offset)
        case .manualPerBook(let mapping):
            return completedBooks.filter(\.completed).compactMap { mapping[$0.bookID] }.max() ?? 0
        }
    }
}

struct TrackerBookProgress: Hashable, Codable, Sendable {
    let bookID: String
    let numberSort: Double
    let completed: Bool
    let trackerProgressUnit: TrackerProgressUnit

    init(
        bookID: String,
        numberSort: Double,
        completed: Bool,
        trackerProgressUnit: TrackerProgressUnit = .chapter
    ) {
        self.bookID = bookID
        self.numberSort = numberSort
        self.completed = completed
        self.trackerProgressUnit = trackerProgressUnit
    }
}

struct TrackerProgressUpdate: Equatable, Sendable {
    let chapterProgress: Int
    let volumeProgress: Int?
    let completed: Bool
}

enum TrackerMatchPolicy {
    static func confidentMatch(
        for seriesTitle: String,
        in candidates: [TrackerMedia]
    ) -> TrackerMedia? {
        let query = normalized(seriesTitle)
        guard !query.isEmpty else { return nil }

        let scored = candidates.map { candidate in
            let titles = [candidate.title, candidate.alternateTitle].compactMap { $0 }
            let values = titles.map { similarity(query, normalized($0)) }
            return (candidate, values.max() ?? 0)
        }
        .sorted {
            if $0.1 == $1.1 { return $0.0.id < $1.0.id }
            return $0.1 > $1.1
        }

        guard let best = scored.first else { return nil }
        let runnerUp = scored.dropFirst().first?.1 ?? 0
        if best.1 == 1 { return runnerUp < 1 ? best.0 : nil }
        guard best.1 >= 0.82, best.1 - runnerUp >= 0.15 else { return nil }
        return best.0
    }

    private static func normalized(_ title: String) -> String {
        let folded = title
            .replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(String(scalar)) : " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        let left = Set(lhs.split(separator: " ").map(String.init))
        let right = Set(rhs.split(separator: " ").map(String.init))
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let overlap = left.intersection(right).count
        return (2 * Double(overlap)) / Double(left.count + right.count)
    }
}

struct TrackerPromptDecision: Codable, Equatable, Hashable, Sendable {
    let seriesID: String
    let handledAt: Date
}

struct TrackerPromptState: Codable, Equatable, Sendable {
    let decisions: [TrackerPromptDecision]
    let resetAt: Date?

    static let empty = TrackerPromptState(decisions: [], resetAt: nil)
}

enum TrackerPromptSyncPolicy {
    static func merge(_ lhs: TrackerPromptState, _ rhs: TrackerPromptState) -> TrackerPromptState {
        let resetAt = [lhs.resetAt, rhs.resetAt].compactMap { $0 }.max()
        var newest: [String: TrackerPromptDecision] = [:]
        for decision in lhs.decisions + rhs.decisions
            where decision.handledAt > (resetAt ?? .distantPast)
            && (newest[decision.seriesID]?.handledAt ?? .distantPast) < decision.handledAt {
            newest[decision.seriesID] = decision
        }
        return TrackerPromptState(
            decisions: newest.values.sorted { $0.seriesID < $1.seriesID },
            resetAt: resetAt
        )
    }
}

enum TrackerProgressCalculator {
    static func update(
        rule: TrackerProgressRule,
        books: [TrackerBookProgress]
    ) -> TrackerProgressUpdate {
        let volumeBooks = books.filter { $0.trackerProgressUnit == .volume }
        return TrackerProgressUpdate(
            chapterProgress: rule.progress(completedBooks: books),
            volumeProgress: volumeBooks.isEmpty ? nil : volumeBooks.filter(\.completed).count,
            completed: !books.isEmpty && books.allSatisfy(\.completed)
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
    }
}

struct RemoteProgress: Hashable, Codable, Sendable {
    let position: Int?
    let completed: Bool
    let modifiedAt: Date?
    let epubLocator: String?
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

struct EPUBReaderPreferences: Codable, Hashable, Sendable {
    var mode: EPUBReaderMode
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
        mode: EPUBReaderMode = .paged,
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
        self.mode = mode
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
        mode = try values.decodeIfPresent(EPUBReaderMode.self, forKey: .mode) ?? .paged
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
    case downloadedCopy

    var label: String {
        switch self {
        case .tsundoku: "Tsundoku"
        case .provider(let name): name
        case .downloadedCopy: "Downloaded copy"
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
        case .downloadedCopy: "downloaded-copy"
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

    static func defaultPage(
        localOneBasedPage: Int?,
        sourceOneBasedPage: Int?,
        sourceCompleted: Bool,
        pageCount: Int
    ) -> Int {
        guard pageCount > 0 else { return 0 }
        let oneBasedPage = localOneBasedPage
            ?? (sourceCompleted ? pageCount : sourceOneBasedPage)
            ?? 1
        return clamp(oneBasedPage, pageCount: pageCount) - 1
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
    func resolve(
        local: ReadingCheckpoint,
        remotePage: Int?,
        remoteCompleted: Bool,
        remoteObservedAt: Date?,
        remoteEPUBLocator: String? = nil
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
        if let remoteObservedAt, remoteObservedAt > local.observedAt { return .keepRemote }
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
        historyPage: Int?, historyDate: Date?
    ) -> Self {
        if let pending, pendingWins(pending, over: remote) {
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
        return Self(page: historyPage ?? 1, locator: nil)
    }

    static func pendingWins(_ pending: ReadingCheckpoint, over remote: RemoteProgress?) -> Bool {
        guard let modifiedAt = remote?.modifiedAt else { return true }
        return pending.observedAt > modifiedAt
    }

    func zeroBasedPage(pageCount: Int) -> Int {
        min(max(0, page - 1), max(0, pageCount - 1))
    }
}
