import CryptoKit
import Foundation

enum TrackerMatchOutcome: String, Codable, CaseIterable, Sendable {
    case linked
    case matchFoundNeedsProgressReview
    case matchFoundNeedsRuleReview
    case ambiguous
    case noMatch
    case temporarilyFailed
    case ignored

    var needsReview: Bool {
        self == .ambiguous
            || self == .matchFoundNeedsProgressReview
            || self == .matchFoundNeedsRuleReview
    }
}

enum TrackerMatchUserDecision: String, Codable, Sendable {
    case accepted
    case noSuitableMatch
    case useProviderProgress
    case keepUnlinked
    case reconsider
    case resolveRememberingExclusions
    case resolveCurrentExclusions

    var resolutionRememberExclusions: Bool? {
        switch self {
        case .resolveRememberingExclusions: true
        case .resolveCurrentExclusions: false
        default: nil
        }
    }
}

struct TrackerSeriesIdentity: Codable, Equatable, Sendable {
    let primaryTitle: String
    let alternateTitles: [String]
    let year: Int?
    let format: String?
    let creators: [String]
    let volumeCount: Int?
    let catalogRevision: String

    init(
        primaryTitle: String,
        alternateTitles: [String] = [],
        year: Int? = nil,
        format: String? = "MANGA",
        creators: [String] = [],
        volumeCount: Int? = nil,
        catalogRevision: String = ""
    ) {
        self.primaryTitle = primaryTitle
        self.alternateTitles = alternateTitles
        self.year = year
        self.format = format
        self.creators = creators
        self.volumeCount = volumeCount
        self.catalogRevision = catalogRevision
    }

    init(series: Series) {
        self.init(
            primaryTitle: series.title,
            alternateTitles: series.alternateTitles,
            year: series.publicationYear,
            format: series.libraryContentType == .manga ? "MANGA" : nil,
            creators: series.creators,
            volumeCount: series.booksCount > 0 ? series.booksCount : nil,
            catalogRevision: series.trackerIdentityRevision
        )
    }

    var allTitles: [String] {
        var seen = Set<String>()
        return ([primaryTitle] + alternateTitles).filter {
            !$0.isEmpty && seen.insert(TrackerMatchPolicy.normalized($0)).inserted
        }
    }

    var preferredSearchTitle: String? {
        allTitles.first { !TrackerMatchPolicy.normalized($0).isEmpty }
    }
}

struct TrackerMatchCandidate: Identifiable, Codable, Equatable, Sendable {
    var id: Int { media.id }
    let media: TrackerMedia
    let score: Double
    let matchedLocalTitle: String?
    let matchedRemoteTitle: String?
    let signals: [String]
    let contradictions: [String]

    var isStronglyContradicted: Bool { !contradictions.isEmpty }
}

struct TrackerMatchEvaluation: Equatable, Sendable {
    let candidates: [TrackerMatchCandidate]
    let automaticCandidate: TrackerMatchCandidate?
    let outcome: TrackerMatchOutcome
}

enum TrackerMatchPolicy {
    /// Increment when scoring or normalization changes so unchanged no-match
    /// records can be reconsidered without forcing every series through search.
    static let version = 1
    static let highConfidenceThreshold = 0.86
    static let requiredRunnerUpMargin = 0.15
    static let plausibleThreshold = 0.58

    static func confidentMatch(
        for seriesTitle: String,
        in candidates: [TrackerMedia]
    ) -> TrackerMedia? {
        evaluate(
            identity: TrackerSeriesIdentity(primaryTitle: seriesTitle),
            candidates: candidates
        ).automaticCandidate?.media
    }

    static func evaluate(
        identity: TrackerSeriesIdentity,
        candidates: [TrackerMedia]
    ) -> TrackerMatchEvaluation {
        let localTitles = identity.allTitles.map { ($0, normalized($0)) }
            .filter { !$0.1.isEmpty }
        guard !localTitles.isEmpty else {
            return TrackerMatchEvaluation(candidates: [], automaticCandidate: nil, outcome: .noMatch)
        }

        let scored = candidates.map { candidate in
            score(identity: identity, localTitles: localTitles, candidate: candidate)
        }
        .sorted {
            if $0.score == $1.score { return $0.media.id < $1.media.id }
            return $0.score > $1.score
        }
        let plausible = scored.filter { $0.score >= plausibleThreshold }
        guard let best = plausible.first else {
            return TrackerMatchEvaluation(candidates: scored, automaticCandidate: nil, outcome: .noMatch)
        }

        let runnerUpScore = plausible.dropFirst().first?.score ?? 0
        let hasMargin = best.score - runnerUpScore >= requiredRunnerUpMargin
        let canLink = best.score >= highConfidenceThreshold
            && hasMargin
            && !best.isStronglyContradicted
        return TrackerMatchEvaluation(
            candidates: scored,
            automaticCandidate: canLink ? best : nil,
            outcome: canLink ? .linked : .ambiguous
        )
    }

    static func normalized(_ title: String) -> String {
        let folded = title
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "ʼ", with: "")
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(String(scalar)) : " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func score(
        identity: TrackerSeriesIdentity,
        localTitles: [(original: String, normalized: String)],
        candidate: TrackerMedia
    ) -> TrackerMatchCandidate {
        let remoteTitles = candidate.allTitles.map { ($0, normalized($0)) }
            .filter { !$0.1.isEmpty }
        let titleMatches = localTitles.flatMap { local in
            remoteTitles.map { remote in
                (local.original, remote.0, similarity(local.normalized, remote.1))
            }
        }
        let titleMatch = titleMatches.max {
            if $0.2 == $1.2 { return $0.1.localizedStandardCompare($1.1) == .orderedDescending }
            return $0.2 < $1.2
        }
        var score = titleMatch?.2 ?? 0
        var signals: [String] = []
        var contradictions: [String] = []

        if score == 1 {
            signals.append("Exact normalized title")
        } else if score >= 0.82 {
            signals.append("Strong title similarity")
        } else if score >= plausibleThreshold {
            signals.append("Partial title similarity")
        }

        if let localYear = identity.year, let remoteYear = candidate.year {
            let difference = abs(localYear - remoteYear)
            if difference == 0 {
                score += 0.04
                signals.append("Publication year matches")
            } else if difference == 1 {
                score += 0.02
                signals.append("Publication years are adjacent")
            } else if difference >= 4 {
                score -= 0.18
                contradictions.append("Publication years differ by \(difference)")
            }
        }

        if let localFormat = identity.format, let remoteFormat = candidate.format {
            if formatsAreCompatible(localFormat, remoteFormat) {
                score += 0.02
                signals.append("Format is compatible")
            } else {
                score -= 0.25
                contradictions.append("Format is incompatible")
            }
        }

        if let localVolumes = identity.volumeCount,
           let remoteVolumes = candidate.volumeCount,
           localVolumes > 0, remoteVolumes > 0 {
            let difference = abs(localVolumes - remoteVolumes)
            if difference == 0 {
                score += 0.03
                signals.append("Volume count matches")
            } else if difference <= 2 {
                score += 0.01
                signals.append("Volume counts are close")
            } else if max(localVolumes, remoteVolumes) >= min(localVolumes, remoteVolumes) * 3 {
                score -= 0.06
                signals.append("Volume counts differ")
            }
        }

        let localCreators = Set(identity.creators.map(normalized).filter { !$0.isEmpty })
        let remoteCreators = Set(candidate.authors.map(normalized).filter { !$0.isEmpty })
        if !localCreators.isEmpty, !remoteCreators.isEmpty {
            if !localCreators.intersection(remoteCreators).isEmpty {
                score += 0.04
                signals.append("Creator matches")
            } else {
                score -= 0.04
                signals.append("Creators differ")
            }
        }

        return TrackerMatchCandidate(
            media: candidate,
            score: min(1, max(0, score)),
            matchedLocalTitle: titleMatch?.0,
            matchedRemoteTitle: titleMatch?.1,
            signals: signals,
            contradictions: contradictions
        )
    }

    private static func formatsAreCompatible(_ lhs: String, _ rhs: String) -> Bool {
        let local = normalized(lhs).replacingOccurrences(of: " ", with: "_")
        let remote = normalized(rhs).replacingOccurrences(of: " ", with: "_")
        if local == remote { return true }
        if local == "manga" {
            return ["manga", "one_shot", "oneshot", "doujinshi", "manhwa", "manhua", "oel"]
                .contains(remote)
        }
        return false
    }

    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        let leftTokens = Set(lhs.split(separator: " ").map(String.init))
        let rightTokens = Set(rhs.split(separator: " ").map(String.init))
        let tokenScore: Double
        if leftTokens.isEmpty || rightTokens.isEmpty {
            tokenScore = 0
        } else {
            tokenScore = (2 * Double(leftTokens.intersection(rightTokens).count))
                / Double(leftTokens.count + rightTokens.count)
        }
        let leftBigrams = bigrams(lhs)
        let rightBigrams = bigrams(rhs)
        let characterScore: Double
        if leftBigrams.isEmpty || rightBigrams.isEmpty {
            characterScore = 0
        } else {
            characterScore = (2 * Double(leftBigrams.intersection(rightBigrams).count))
                / Double(leftBigrams.count + rightBigrams.count)
        }
        // Preserve a meaningful confidence gap for a true normalized-title
        // match. Fuzzy title evidence can become automatic only when metadata
        // such as format, year, or creator corroborates it.
        return min(0.84, max(tokenScore, characterScore))
    }

    private static func bigrams(_ value: String) -> Set<String> {
        let compact = value.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 2 else { return compact.isEmpty ? [] : [compact] }
        let characters = Array(compact)
        return Set((0..<(characters.count - 1)).map { String(characters[$0...($0 + 1)]) })
    }
}

extension Series {
    var trackerIdentityRevision: String {
        let value = [
            "v\(TrackerMatchPolicy.version)", title,
            alternateTitles.joined(separator: "|"),
            publicationYear.map(String.init) ?? "-",
            creators.joined(separator: "|"),
            String(booksCount), lastModified?.timeIntervalSince1970.description ?? "-"
        ].joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
