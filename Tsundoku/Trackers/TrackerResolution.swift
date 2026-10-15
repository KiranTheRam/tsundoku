import Foundation

struct TrackerResolutionScope: Equatable, Sendable, Identifiable, Codable {
    var id: String { "\(serverID):\(service?.rawValue ?? "all"):\(seriesID ?? "all")" }
    let serverID: String
    var service: TrackerService? = nil
    var seriesID: String? = nil
}

struct TrackerResolutionActivity: Equatable, Sendable {
    let scope: TrackerResolutionScope
    var processed = 0
    let total: Int
    var title: String
}

struct TrackerResolutionReport: Equatable, Sendable, Codable {
    let scope: TrackerResolutionScope
    var handled = 0
    var linked = 0
    var leftUnlinked = 0
    var paused = 0
    var newlyUnlinkedFiles: Set<String> = []
    var filesUnlinked: Int { newlyUnlinkedFiles.count }
    var waiting = 0
    var failed = 0
    var reconnect: Set<TrackerService> = []
    var remainingAttention: Int? = nil

    var summary: String {
        var parts = ["\(handled) series checked"]
        if linked > 0 { parts.append("\(linked) linked") }
        if leftUnlinked > 0 { parts.append("\(leftUnlinked) left unlinked") }
        if paused > 0 { parts.append("\(paused) progress sync paused") }
        if filesUnlinked > 0 { parts.append("\(filesUnlinked) \(filesUnlinked == 1 ? "file" : "files") left unlinked") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if failed > 0 { parts.append("\(failed) could not be resolved") }
        if !reconnect.isEmpty { parts.append("Reconnect " + reconnect.map(\.title).sorted().joined(separator: " and ")) }
        if let remainingAttention, remainingAttention > 0 { parts.append("\(remainingAttention) still need attention") }
        return parts.joined(separator: " · ")
    }
}

/// A relaxed identity choice still rejects unrelated titles and explicit
/// metadata contradictions. Candidate order is the existing ranked UI order.
enum TrackerResolutionPolicy {
    static func candidate(in candidates: [TrackerMatchCandidate]) -> TrackerMatchCandidate? {
        candidates.first { $0.score >= TrackerMatchPolicy.plausibleThreshold && !$0.isStronglyContradicted }
    }

    static func excludingUnrecognizedFiles(
        rule: TrackerProgressRule, books: [TrackerBookProgress], chapterTotal: Int?, volumeTotal: Int?
    ) -> TrackerProgressRule {
        let automatic: TrackerProgressRule
        switch rule {
        case .automatic: automatic = rule
        case .manualPerItem(let values): automatic = .automatic(overrides: values)
        case .chaptersFromBookNumber(let offset), .volumesFromBookNumber(let offset):
            var values: [String: TrackerManualItemProgress] = [:]
            for book in books {
                let detected = TrackerAutomaticMapping.resolve(book, chapterTotal: chapterTotal, volumeTotal: volumeTotal)
                guard detected.mapping != nil, book.numberSort.isFinite, book.numberSort.rounded() == book.numberSort,
                      book.numberSort >= 0, book.numberSort <= 100_000 else {
                    values[book.bookID] = .init()
                    continue
                }
                let sum = Int(book.numberSort).addingReportingOverflow(offset)
                guard !sum.overflow else { values[book.bookID] = .init(); continue }
                let value = sum.partialValue
                if case .chaptersFromBookNumber = rule { values[book.bookID] = .init(chapterProgress: value) }
                else { values[book.bookID] = .init(volumeProgress: value) }
            }
            automatic = .automatic(overrides: values)
        default: return rule
        }
        guard case .automatic(var overrides) = automatic else { return rule }
        for book in books {
            if case .unrecognized = TrackerAutomaticMapping.resolve(book, overrides: overrides,
                chapterTotal: chapterTotal, volumeTotal: volumeTotal) {
                overrides[book.bookID] = .init()
            }
        }
        return .automatic(overrides: overrides)
    }

    static func evaluation(rule: TrackerProgressRule, books: [TrackerBookProgress],
                           chapterTotal: Int?, volumeTotal: Int?) -> TrackerProgressEvaluation {
        if case .chaptersFromCompletedItemCount = rule, hasUnrecognizedFiles(books, chapterTotal, volumeTotal) {
            return ambiguousCountRule()
        }
        if case .volumesFromCompletedItemCount = rule, hasUnrecognizedFiles(books, chapterTotal, volumeTotal) {
            return ambiguousCountRule()
        }
        let evaluation = TrackerProgressCalculator.evaluate(rule: rule, books: books,
            trackerChapterTotal: chapterTotal, trackerVolumeTotal: volumeTotal)
        guard let desired = evaluation.desiredState, desired.status == .completed else { return evaluation }
        // Without known totals and complete numbered coverage, leave the entry
        // Current. Excluding an extra must not turn an incomplete catalog into
        // proof that the tracker series is complete.
        let mappings: [TrackerManualItemProgress]
        switch rule {
        case .automatic(let overrides):
            mappings = books.compactMap { TrackerAutomaticMapping.resolve($0, overrides: overrides,
                chapterTotal: chapterTotal, volumeTotal: volumeTotal).mapping }
        case .manualPerItem(let values): mappings = books.compactMap { values[$0.bookID] }
        default:
            return .init(desiredState: .init(chapterProgress: desired.chapterProgress,
                volumeProgress: desired.volumeProgress, status: evaluation.issues.isEmpty
                    && hasKnownTotals(desired, chapterTotal, volumeTotal) ? .completed : .current), issues: evaluation.issues)
        }
        func covers(_ key: KeyPath<TrackerManualItemProgress, Int?>, _ total: Int?) -> Bool {
            let values = Set(mappings.compactMap { $0[keyPath: key] }.filter { $0 > 0 })
            guard !values.isEmpty else { return true }
            guard let total, total > 0, total <= 100_000 else { return false }
            return values == Set(1...total)
        }
        let completed = hasKnownTotals(desired, chapterTotal, volumeTotal)
            && covers(\.chapterProgress, chapterTotal) && covers(\.volumeProgress, volumeTotal)
        return .init(desiredState: .init(chapterProgress: desired.chapterProgress,
            volumeProgress: desired.volumeProgress, status: completed ? .completed : .current), issues: evaluation.issues)
    }

    private static func hasUnrecognizedFiles(_ books: [TrackerBookProgress], _ chapters: Int?, _ volumes: Int?) -> Bool {
        books.contains {
            if case .unrecognized = TrackerAutomaticMapping.resolve($0, chapterTotal: chapters, volumeTotal: volumes) { return true }
            return false
        }
    }

    private static func ambiguousCountRule() -> TrackerProgressEvaluation {
        .init(desiredState: nil, issues: [.init(message: "An item-count rule could count extras as regular chapters or volumes. Progress sync was paused to preserve its mapping.", blocksPublishing: true)])
    }

    private static func hasKnownTotals(_ desired: TrackerDesiredState, _ chapters: Int?, _ volumes: Int?) -> Bool {
        (desired.chapterProgress == nil || (chapters ?? 0) > 0)
            && (desired.volumeProgress == nil || (volumes ?? 0) > 0)
    }
}

/// Device-local checkpoint of the user's original scope and choices. Remaining
/// service identities are captured once; resumption never adds newly arriving tasks.
struct TrackerResolutionJob: Codable, Sendable {
    struct Target: Codable, Sendable {
        let seriesID: String
        var services: [TrackerService]
    }
    let id: UUID
    let scope: TrackerResolutionScope
    let rememberExclusions: Bool
    var targets: [Target]?
    var orphanIDs: [String] = []
    var processed = 0
    var total = 0
    var report: TrackerResolutionReport

    init(scope: TrackerResolutionScope, rememberExclusions: Bool) {
        id = UUID()
        self.scope = scope
        self.rememberExclusions = rememberExclusions
        report = .init(scope: scope)
    }

    static let storageKey = "tracker.resolution.pending.v1"
    static func load(from defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: storageKey), let job = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return job
    }
    func save(to defaults: UserDefaults) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}
