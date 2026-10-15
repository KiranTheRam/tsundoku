import Foundation
import SwiftData

enum TrackerAttentionCategory: Int, CaseIterable, Sendable {
    case needsAttention, waiting, ignored

    var title: String {
        switch self {
        case .needsAttention: "Needs attention"
        case .waiting: "Waiting to sync"
        case .ignored: "Skipped"
        }
    }
}

struct TrackerAttentionTask: Identifiable, Sendable {
    enum Action: Sendable {
        case match(String)
        case mapping(String)
        case progress(String)
        case update(TrackerPendingUpdateSummary)
        case refresh(String)
    }
    let id: String
    let title: String
    let detail: String?
    let category: TrackerAttentionCategory
    let action: Action
}

struct TrackerAttentionService: Identifiable, Sendable {
    var id: TrackerService { service }
    let service: TrackerService
    let status: String
    let tasks: [TrackerAttentionTask]
}

struct TrackerAttentionSeries: Identifiable, Sendable {
    let id: String
    let serverID: String
    let seriesID: String
    let title: String
    let series: Series?
    let services: [TrackerAttentionService]

    var tasks: [TrackerAttentionTask] { services.flatMap(\.tasks) }
    var category: TrackerAttentionCategory { category(for: nil) }

    func category(for service: TrackerService?) -> TrackerAttentionCategory {
        services.filter { service == nil || $0.service == service }.flatMap(\.tasks)
            .map(\.category).min(by: { $0.rawValue < $1.rawValue }) ?? .waiting
    }
}

struct TrackerAttentionCounts {
    let total: Int
    private let services: [TrackerService: Int]

    init(groups: [TrackerAttentionSeries], unassigned: [TrackerPendingUpdateSummary] = []) {
        let orphaned = unassigned.filter { $0.needsReconnect || !$0.canRetry }
        total = groups.filter { $0.category == .needsAttention }.count + orphaned.count
        services = Dictionary(uniqueKeysWithValues: TrackerService.allCases.map { service in
            (service, groups.filter { group in
                group.services.contains { $0.service == service && $0.tasks.contains { $0.category == .needsAttention } }
            }.count + orphaned.filter { $0.service == service }.count)
        })
    }

    func count(for service: TrackerService) -> Int { services[service] ?? 0 }
}

/// A read-only projection. Link state takes precedence over older scanner
/// results, and server/series identity (never title) determines grouping.
enum TrackerAttentionBuilder {
    static func groups(
        serverID: String?,
        serviceFilter: TrackerService? = nil,
        matches: [TrackerMatchRecord],
        links: [TrackerLinkRecord],
        updates: [TrackerPendingUpdateSummary],
        series: [Series],
        books: [Book]
    ) -> [TrackerAttentionSeries] {
        guard let serverID else { return [] }
        let matches = matches.filter { $0.serverID == serverID }
        let links = TrackerLinkRecord.authoritative(links.filter { $0.serverID == serverID })
        let updates = updates.filter { $0.serverID == serverID && $0.seriesID != nil }
        let cached = Dictionary(series.filter { $0.key.serverID.description == serverID }
            .map { ($0.key.remoteID, $0) }, uniquingKeysWith: { first, _ in first })
        let bookGroups = Dictionary(grouping: books.filter { $0.key.serverID.description == serverID },
                                    by: { $0.seriesKey.remoteID })
        let matchGroups = Dictionary(grouping: matches, by: \.seriesID)
        let linkGroups = Dictionary(grouping: links, by: \.seriesID)
        let updateGroups = Dictionary(grouping: updates, by: { $0.seriesID! })
        let ids = Set(matchGroups.keys).union(linkGroups.keys).union(updateGroups.keys)
        return ids.compactMap { seriesID in
            let matches = matchGroups[seriesID] ?? []
            let links = linkGroups[seriesID] ?? []
            let updates = updateGroups[seriesID] ?? []
            let local = cached[seriesID] ?? matches.first { $0.seriesID == seriesID }?.series
                ?? updates.first { $0.seriesID == seriesID }?.series
            let serviceRows = TrackerService.allCases.compactMap { service -> TrackerAttentionService? in
                let link = links.filter { $0.seriesID == seriesID && $0.service == service.rawValue }
                    .max { $0.updatedAt < $1.updatedAt }
                let match = matches.filter { $0.seriesID == seriesID && $0.service == service.rawValue }
                    .max { $0.attemptedAt < $1.attemptedAt }
                let pending = updates.filter { $0.seriesID == seriesID && $0.service == service }
                guard link != nil || match != nil || !pending.isEmpty else { return nil }
                var tasks: [TrackerAttentionTask] = []
                if let link, link.progressSyncPaused {
                    tasks.append(.init(id: "paused:\(link.id)", title: "Reconsider paused progress sync",
                        detail: link.mappingNotice, category: .ignored, action: .mapping(link.id)))
                } else if let link {
                    switch TrackerLinkState(rawValue: link.stateRaw) {
                    case .reviewRequired:
                        tasks.append(.init(id: "progress:\(link.id)", title: "Review progress difference",
                            detail: "Choose whether to use content-server progress or keep this tracker unlinked.",
                            category: .needsAttention, action: .progress(link.id)))
                    case .needsRuleReview:
                        tasks.append(mappingTask(link, title: "Choose chapter or volume mapping"))
                    case .pendingReconciliation, .none:
                        tasks.append(.init(id: "refresh:\(link.id)", title: link.resolutionNeedsMetadataRefresh ? "Waiting for tracker resolution" : "Open series to refresh progress",
                            detail: link.resolutionNeedsMetadataRefresh ? link.mappingNotice : "The saved link needs a complete live content-server refresh.",
                            category: .waiting, action: .refresh(link.id)))
                    case .active:
                        if let rule = try? JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule),
                           !rule.isDisabled, let localBooks = bookGroups[seriesID], !localBooks.isEmpty {
                            let progress = localBooks.map { TrackerBookProgress(book: $0) }
                            let unresolved: Int
                            if case .automatic(let overrides) = rule {
                                unresolved = progress.filter {
                                    if case .unrecognized = TrackerAutomaticMapping.resolve($0, overrides: overrides,
                                        chapterTotal: link.mediaChapterCount, volumeTotal: link.mediaVolumeCount) { return true }
                                    return false
                                }.count
                            } else { unresolved = 0 }
                            let evaluation = TrackerProgressCalculator.evaluate(rule: rule, books: progress,
                                trackerChapterTotal: link.mediaChapterCount, trackerVolumeTotal: link.mediaVolumeCount)
                            if unresolved > 0 {
                                tasks.append(mappingTask(link, title: "Resolve \(unresolved) file \(unresolved == 1 ? "exception" : "exceptions")"))
                            } else if evaluation.notice != nil && (!link.resolutionPolicyEnabled || !evaluation.canPublish) {
                                tasks.append(mappingTask(link, title: "Review chapter or volume mapping"))
                            }
                        } else if !link.resolutionPolicyEnabled && link.mappingNotice?.contains("does not match the tracker total") == true {
                            tasks.append(mappingTask(link, title: "Review tracker total difference"))
                        }
                    }
                } else if let match {
                    let title: String
                    let category: TrackerAttentionCategory
                    switch match.outcome {
                    case .linked: return nil
                    case .ambiguous: title = "Choose a matching entry"; category = .needsAttention
                    case .noMatch: title = "Find an entry or leave unlinked"; category = .needsAttention
                    case .temporarilyFailed:
                        title = match.nextRetryAt == nil ? "Retry interrupted matching" : "Matching will retry"
                        category = match.nextRetryAt == nil ? .needsAttention : .waiting
                    case .matchFoundNeedsProgressReview: title = "Review saved match"; category = .needsAttention
                    case .matchFoundNeedsRuleReview: title = "Choose chapter or volume mapping"; category = .needsAttention
                    case .ignored: title = "Reconsider skipped series"; category = .ignored
                    }
                    tasks.append(.init(id: "match:\(match.id)", title: title, detail: match.lastError,
                                       category: category, action: .match(match.id)))
                }
                for update in pending where link?.progressSyncPaused != true {
                    tasks.append(.init(id: "update:\(update.id)",
                        title: update.needsReconnect ? "Reconnect to send update"
                            : update.canRetry ? "Update waiting to sync" : "Review failed update",
                        detail: update.detail,
                        category: link?.resolutionNeedsMetadataRefresh == true && !update.needsReconnect
                            ? .waiting : update.needsReconnect || !update.canRetry ? .needsAttention : .waiting,
                        action: .update(update)))
                }
                return .init(service: service, status: link?.mediaTitle ?? "Not linked", tasks: tasks)
            }
            // Include the other tracker's context, but only its selected
            // service decides eligibility when entering from an account card.
            let visibleTasks = serviceRows.filter { serviceFilter == nil || $0.service == serviceFilter }.flatMap(\.tasks)
            guard !visibleTasks.isEmpty else { return nil }
            return TrackerAttentionSeries(id: "\(serverID):\(seriesID)", serverID: serverID, seriesID: seriesID,
                title: local?.title ?? matches.first { $0.seriesID == seriesID }?.seriesTitle
                    ?? links.first { $0.seriesID == seriesID }?.mediaTitle ?? "Series unavailable",
                series: local, services: serviceRows)
        }.sorted {
            if $0.category != $1.category { return $0.category.rawValue < $1.category.rawValue }
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }

    private static func mappingTask(_ link: TrackerLinkRecord, title: String) -> TrackerAttentionTask {
        .init(id: "mapping:\(link.id)", title: title, detail: link.mappingNotice,
              category: .needsAttention, action: .mapping(link.id))
    }
}
