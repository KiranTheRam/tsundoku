import Foundation

/// AniList and MAL store chapter/volume counts, not individual file entries.
/// Detect each file's dimension independently and persist only user exceptions.
enum TrackerAutomaticMapping {
    enum Resolution: Equatable {
        case mapped(TrackerManualItemProgress)
        case excluded
        case unrecognized(String)

        var mapping: TrackerManualItemProgress? {
            if case .mapped(let value) = self { return value }
            return nil
        }

        var needsChoice: Bool {
            if case .unrecognized = self { return true }
            return false
        }

        var description: String {
            switch self {
            case .mapped(let value):
                var parts: [String] = []
                if let chapter = value.chapterProgress { parts.append("Chapter \(chapter)") }
                if let volume = value.volumeProgress { parts.append("Volume \(volume)") }
                return parts.joined(separator: " · ")
            case .excluded: return "Not linked"
            case .unrecognized(let reason): return reason
            }
        }
    }

    /// Keep the catalog order within each group so unresolved files are easy
    /// to find without shuffling the rest of the series.
    static func prioritizingUnrecognized<Item>(
        _ items: [Item],
        progress: (Item) -> TrackerBookProgress,
        overrides: [String: TrackerManualItemProgress],
        chapterTotal: Int?,
        volumeTotal: Int?
    ) -> [Item] {
        var unresolved: [Item] = []
        var resolved: [Item] = []
        for item in items {
            if resolve(progress(item), overrides: overrides,
                       chapterTotal: chapterTotal, volumeTotal: volumeTotal).needsChoice {
                unresolved.append(item)
            } else {
                resolved.append(item)
            }
        }
        return unresolved + resolved
    }

    static func resolve(
        _ book: TrackerBookProgress,
        overrides: [String: TrackerManualItemProgress] = [:],
        chapterTotal: Int? = nil,
        volumeTotal: Int? = nil
    ) -> Resolution {
        if let value = overrides[book.bookID] {
            return value.hasKnownDimension ? .mapped(value) : .excluded
        }
        let labels = [book.fileName, book.title].compactMap { $0 }
        // Specials must never be rounded down to a regular chapter.
        if book.isSpecial == true || labels.contains(where: { matches(specialPattern, in: $0).isEmpty == false }) {
            return .unrecognized("Extra or special: choose a value or leave unlinked")
        }
        for label in labels {
            let chapters = matches(chapterPattern, in: label)
            let volumes = matches(volumePattern, in: label)
            // A chapter filename can also name its containing volume. It does
            // not prove the entire volume has been read.
            let detected = chapters.isEmpty ? volumes : chapters
            if !detected.isEmpty {
                guard detected.count == 1, let raw = Double(detected[0]), raw.isFinite,
                      raw > 0, raw <= 100_000, raw.rounded() == raw else {
                    return .unrecognized("Number is ambiguous: choose a value or leave unlinked")
                }
                return bounded(Int(raw), unit: chapters.isEmpty ? .volume : .chapter,
                               chapterTotal: chapterTotal, volumeTotal: volumeTotal)
            }
        }
        // Structured provider metadata is the fallback for bare-number files.
        let raw = book.number.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? (book.number == nil ? book.numberSort : nil)
        guard let raw, raw.isFinite, raw > 0, raw <= 100_000, raw.rounded() == raw else {
            return .unrecognized("No standard chapter or volume number")
        }
        return bounded(Int(raw), unit: book.trackerProgressUnit,
                       chapterTotal: chapterTotal, volumeTotal: volumeTotal)
    }

    private static func bounded(
        _ number: Int,
        unit: TrackerProgressUnit,
        chapterTotal: Int?,
        volumeTotal: Int?
    ) -> Resolution {
        let total = unit == .volume ? volumeTotal : chapterTotal
        if let total, total > 0, number > total {
            return .unrecognized("Beyond the tracker total: choose a value or leave unlinked")
        }
        return .mapped(TrackerManualItemProgress(
            chapterProgress: unit == .chapter ? number : nil,
            volumeProgress: unit == .volume ? number : nil
        ))
    }

    static func evaluate(
        books: [TrackerBookProgress],
        overrides: [String: TrackerManualItemProgress],
        chapterTotal: Int?,
        volumeTotal: Int?
    ) -> TrackerProgressEvaluation {
        var mapped: [(book: TrackerBookProgress, value: TrackerManualItemProgress)] = []
        var unresolved = 0
        for book in books {
            switch resolve(book, overrides: overrides, chapterTotal: chapterTotal, volumeTotal: volumeTotal) {
            case .mapped(let value): mapped.append((book, value))
            case .unrecognized: unresolved += 1
            case .excluded: break
            }
        }
        guard !mapped.isEmpty else {
            return TrackerProgressEvaluation(desiredState: nil, issues: [TrackerProgressIssue(
                message: "No items have a tracker value. Map an exception or disable progress sync.",
                blocksPublishing: true
            )])
        }
        var issues: [TrackerProgressIssue] = []
        if unresolved > 0 {
            issues.append(TrackerProgressIssue(
                message: "\(unresolved) items have no automatic match and will not affect progress. Choose a value or leave them unlinked; completion waits for those choices.",
                blocksPublishing: false
            ))
        }
        func projection(_ key: KeyPath<TrackerManualItemProgress, Int?>, total: Int?) -> (current: Int?, complete: Bool) {
            let items = mapped.compactMap { item -> (book: TrackerBookProgress, number: Int)? in
                guard let number = item.value[keyPath: key] else { return nil }
                return (item.book, number)
            }
            guard !items.isEmpty else { return (nil, true) }
            let knownTotal = total.flatMap { $0 > 0 ? $0 : nil }
            if items.contains(where: { $0.number < 0 || $0.number > 100_000 || $0.number > (knownTotal ?? 100_000) }) {
                issues.append(TrackerProgressIssue(
                    message: "A manual value is outside the tracker total. Correct it or leave the item unlinked.",
                    blocksPublishing: true
                ))
            }
            // Split/duplicate files for one number count only when all parts
            // are complete. Chapters and whole-volume archives stay independent.
            let grouped = Dictionary(grouping: items, by: \.number)
            let current = grouped.filter { $0.value.allSatisfy { $0.book.completed } }.keys.max() ?? 0
            let maximum = grouped.keys.max() ?? 0
            let isComplete: Bool
            if let total, total > 0 {
                isComplete = current == total
            } else {
                isComplete = maximum > 0 && Set(grouped.keys.filter { $0 > 0 }) == Set(1...maximum)
                    && current == maximum
            }
            return (current, isComplete)
        }
        let chapters = projection(\.chapterProgress, total: chapterTotal)
        let volumes = projection(\.volumeProgress, total: volumeTotal)
        let complete = unresolved == 0 && mapped.allSatisfy { $0.book.completed }
            && chapters.complete && volumes.complete && !issues.contains(where: \.blocksPublishing)
        return TrackerProgressEvaluation(
            desiredState: TrackerDesiredState(chapterProgress: chapters.current, volumeProgress: volumes.current,
                                             status: complete ? .completed : .current),
            issues: issues
        )
    }

    // Capture decimals, ranges and suffixes together so they cannot become an
    // integer by truncation. Common compact filenames (v01/c012) are supported.
    private static let chapterPattern = #"(?i)(?:^|[^a-z0-9])(?:chapters?|ch|c)[\s._#-]*([0-9]+(?:\.[0-9]+)?(?:[-–][0-9]+)?[a-z]?)(?![a-z0-9])"#
    private static let volumePattern = #"(?i)(?:^|[^a-z0-9])(?:volumes?|vol|v)[\s._#-]*([0-9]+(?:\.[0-9]+)?(?:[-–][0-9]+)?[a-z]?)(?![a-z0-9])"#
    private static let specialPattern = #"(?i)(?:^|[^a-z])(?:specials?|extras?|bonus|omake|prologue|epilogue|one[ -]?shot)(?:$|[^a-z])"#

    private static let regexes = Dictionary(uniqueKeysWithValues:
        [chapterPattern, volumePattern, specialPattern].compactMap { pattern in
            (try? NSRegularExpression(pattern: pattern)).map { (pattern, $0) }
        })

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = regexes[pattern] else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            let range = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
            return Range(range, in: text).map { String(text[$0]) } ?? ""
        }
    }
}
