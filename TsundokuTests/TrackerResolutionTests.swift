import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@MainActor
struct TrackerResolutionTests {
    @Test func choosesFirstPlausibleNonContradictedCandidate() {
        let weak = candidate(1, score: 0.1), wrong = candidate(2, score: 0.9, contradictions: ["Wrong format"])
        let first = candidate(3, score: 0.7), next = candidate(4, score: 0.8)
        #expect(TrackerResolutionPolicy.candidate(in: [weak, wrong, first, next])?.media.id == 3)
        #expect(TrackerResolutionPolicy.candidate(in: [weak, wrong]) == nil)
    }

    @Test func skipsDecimalRangeAndBeyondTotalWithoutChangingManualOverrides() {
        let books = [progress("one", 1), progress("decimal", 1.5), progress("range", 2, name: "c002-003.cbz"), progress("beyond", 4)]
        let original = TrackerProgressRule.automatic(overrides: ["decimal": .init(chapterProgress: 2)])
        let updated = TrackerResolutionPolicy.excludingUnrecognizedFiles(rule: original, books: books, chapterTotal: 3, volumeTotal: nil)
        #expect(updated == .automatic(overrides: ["decimal": .init(chapterProgress: 2), "range": .init(), "beyond": .init()]))
        #expect(TrackerResolutionPolicy.evaluation(rule: updated, books: books, chapterTotal: 3, volumeTotal: nil).desiredState?.chapterProgress == 2)
    }

    @Test func numericFormulaExcludesDecimalWithoutLosingOffsetAndCountFormulaPauses() throws {
        let books = [progress("one", 1), progress("extra", 1.5)]
        let updated = TrackerResolutionPolicy.excludingUnrecognizedFiles(rule: .chaptersFromBookNumber(offset: 2), books: books,
            chapterTotal: 10, volumeTotal: nil)
        #expect(updated == .automatic(overrides: ["one": .init(chapterProgress: 3), "extra": .init()]))
        #expect(TrackerResolutionPolicy.evaluation(rule: .chaptersFromCompletedItemCount(offset: 0), books: books,
            chapterTotal: 10, volumeTotal: nil).canPublish == false)
    }

    @Test func gapsUnknownTotalsAndDuplicatePartsNeverForceCompletion() {
        let rule = TrackerProgressRule.automatic(overrides: [:])
        let gap = TrackerResolutionPolicy.evaluation(rule: rule, books: [progress("one", 1), progress("three", 3)], chapterTotal: 3, volumeTotal: nil)
        #expect(gap.desiredState?.chapterProgress == 3)
        #expect(gap.desiredState?.status == .current)
        #expect(TrackerResolutionPolicy.evaluation(rule: rule, books: [progress("one", 1)], chapterTotal: nil, volumeTotal: nil).desiredState?.status == .current)
        let split = [progress("part1", 1), progress("part2", 1, completed: false)]
        #expect(TrackerResolutionPolicy.evaluation(rule: rule, books: split, chapterTotal: 1, volumeTotal: nil).desiredState?.chapterProgress == 0)
        #expect(TrackerResolutionPolicy.evaluation(rule: rule, books: [progress("one", 1)], chapterTotal: 1, volumeTotal: nil).desiredState?.status == .completed)
    }

    @Test func noPlausibleMatchIsIgnoredWithoutContactingTrackerAndCanBeReconsidered() async throws {
        let fixture = try Fixture()
        let record = fixture.match("missing", candidates: [candidate(42, score: 0.2)])
        await fixture.resolve()
        #expect(record.outcome == .ignored)
        #expect(await fixture.ani.calls.isEmpty)
        #expect(fixture.engine.resolutionReport?.leftUnlinked == 1)
        try fixture.engine.reconsiderMatch(recordID: record.id)
        #expect(record.outcome == .temporarilyFailed)
    }

    @Test func resolvesHighestPlausibleMatchExcludesExtrasAndRemembersFutureFiles() async throws {
        let fixture = try Fixture()
        let record = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 3)
        let books = fixture.books(value, numbers: [1, 2, 2.5])
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: books) }
        await fixture.resolve()
        let link = try #require(fixture.links.first)
        #expect(record.outcome == .linked)
        #expect(link.automaticallyExcludeUnrecognizedFiles)
        #expect(link.resolutionPolicyEnabled)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) == .automatic(overrides: ["b2.5": .init()]))
        #expect(fixture.engine.resolutionReport?.filesUnlinked == 1)
        #expect(await fixture.ani.updates.last?.status == .completed)
        let expanded = fixture.series("match", count: 4)
        await fixture.engine.syncLinkedProgress(for: expanded, liveBooks: fixture.books(expanded, numbers: [1, 2, 2.5, 3.5]))
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) == .automatic(overrides: ["b2.5": .init(), "b3.5": .init()]))
    }

    @Test func fileSummaryCountsEachLocalFileOnceAcrossTrackers() async throws {
        let fixture = try Fixture()
        for service in TrackerService.allCases { _ = fixture.match("match", service: service, candidates: [candidate(42, score: 0.7)]) }
        let value = fixture.series("match", count: 2)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 1.5])) }
        await fixture.resolve()
        #expect(fixture.links.count == 2)
        #expect(fixture.engine.resolutionReport?.filesUnlinked == 1)
    }

    @Test func rememberedChoiceOffLeavesFutureExtrasForReview() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 3)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 2, 2.5])) }
        await fixture.resolve(remember: false)
        let saved = try #require(fixture.links.first)
        let expanded = fixture.series("match", count: 4)
        let books = fixture.books(expanded, numbers: [1, 2, 2.5, 3.5])
        await fixture.engine.syncLinkedProgress(for: expanded, liveBooks: books)
        let groups = TrackerAttentionBuilder.groups(serverID: fixture.server.description, matches: [], links: [saved], updates: [], series: [expanded], books: books)
        #expect(groups.first?.category == .needsAttention)
        #expect(!saved.automaticallyExcludeUnrecognizedFiles)
    }

    @Test func trackerAheadPreservesRemoteAndPausedMappingsSurviveKeychainRestore() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 2)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 2])) }
        await fixture.ani.setEntry(.entry(.init(mediaID: 42, chapterProgress: 9, volumeProgress: nil, status: .current, updatedAt: nil)))
        await fixture.resolve()
        let saved = try #require(fixture.links.first)
        #expect(saved.progressSyncPaused)
        #expect(await fixture.ani.updates.isEmpty)
        let storedRule = saved.encodedRule
        await fixture.engine.reconcileKeychainLinks()
        #expect(fixture.links.count == 1)
        await fixture.engine.syncLinkedProgress(for: value, liveBooks: fixture.books(value, numbers: [1, 2]))
        await fixture.engine.retryPending(userInitiated: true)
        #expect(await fixture.ani.updates.isEmpty)
        let restoredContainer = try AppModelContainer.make(inMemory: true)
        let restored = TrackerSyncEngine(modelContainer: restoredContainer, credentials: fixture.credentials,
            defaults: UserDefaults(suiteName: "ResolutionRestore.\(UUID())")!, performsStartupTasks: false)
        await restored.reconcileKeychainLinks()
        let copy = try #require(try restoredContainer.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).first)
        #expect(copy.progressSyncPaused && copy.resolutionPolicyEnabled && copy.automaticallyExcludeUnrecognizedFiles)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: copy.encodedRule) == JSONDecoder().decode(TrackerProgressRule.self, from: storedRule))
        let groups = TrackerAttentionBuilder.groups(serverID: fixture.server.description, matches: [], links: [copy], updates: [], series: [value], books: [])
        #expect(groups.first?.category == .ignored)
    }

    @Test func noMappableItemsPausesWithoutSendingZero() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 1)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1.5])) }
        await fixture.resolve()
        #expect(fixture.links.first?.progressSyncPaused == true)
        #expect(await fixture.ani.updates.isEmpty)
        #expect(fixture.engine.resolutionReport?.paused == 1)
    }

    @Test func incompleteSnapshotDefersThenUsesSameConservativeDefaultsOnLiveRefresh() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        await fixture.resolve()
        let saved = try #require(fixture.links.first)
        #expect(saved.stateRaw == TrackerLinkState.pendingReconciliation.rawValue)
        #expect(fixture.engine.resolutionReport?.waiting == 1)
        #expect(await fixture.ani.updates.isEmpty)
        let value = fixture.series("match", count: 2)
        await fixture.engine.syncLinkedProgress(for: value, liveBooks: fixture.books(value, numbers: [1, 1.5]))
        #expect(saved.excludesCurrentUnrecognizedFiles == false)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: saved.encodedRule) == .automatic(overrides: ["b1.5": .init()]))
        #expect(await fixture.ani.updates.last?.chapterProgress == 1)
        #expect(await fixture.ani.updates.last?.status == .current)
    }

    @Test func freshTotalsAreUsedBeforeExcludingFiles() async throws {
        let fixture = try Fixture()
        let value = fixture.series("match", count: 2)
        let link = TrackerLinkRecord(serverID: fixture.server, seriesID: "match", service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Fixture", mediaChapterCount: 1, rule: .automatic(overrides: [:]), state: .needsRuleReview)
        fixture.container.mainContext.insert(link)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: value))
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 2])) }
        await fixture.resolve()
        #expect(link.mediaChapterCount == 2)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) == .automatic(overrides: [:]))
        #expect(await fixture.ani.updates.last?.chapterProgress == 2)
    }

    @Test func rateLimitStopsFurtherServiceRequestsAndRepeatedResolveDoesNotBypassIt() async throws {
        let fixture = try Fixture()
        _ = fixture.match("a", candidates: [candidate(42, score: 0.7)])
        _ = fixture.match("b", candidates: [candidate(42, score: 0.7)])
        let a = fixture.series("a", count: 1), b = fixture.series("b", count: 1)
        fixture.engine.setSnapshotLoader { _, id in
            let series = id == "a" ? a : b
            return TrackerSeriesSnapshot.live(series: series, books: fixture.books(series, numbers: [1]))
        }
        await fixture.ani.setError(.rateLimited(Date.now.addingTimeInterval(600)))
        await fixture.resolve()
        #expect(await fixture.ani.calls.filter { $0 == "media" }.count == 1)
        #expect(await fixture.ani.updates.isEmpty)
        #expect(fixture.engine.resolutionReport?.waiting == 2)
        let calls = await fixture.ani.calls
        await fixture.resolve()
        #expect(await fixture.ani.calls == calls)
        #expect(fixture.matches.allSatisfy { $0.outcome != .ignored })
        #expect(fixture.links.count == 2)
        let groups = TrackerAttentionBuilder.groups(serverID: fixture.server.description, matches: fixture.matches,
            links: fixture.links, updates: [], series: [a, b], books: [])
        #expect(groups.allSatisfy { $0.category == .waiting })
        #expect(fixture.links.allSatisfy { $0.resolutionNeedsMetadataRefresh && $0.resolutionRetryAt != nil })
        await fixture.ani.setError(nil)
        fixture.clock.advance(1_200)
        await fixture.engine.verifyHealthOnForeground()
        #expect(fixture.links.allSatisfy { !$0.resolutionNeedsMetadataRefresh && $0.stateRaw == TrackerLinkState.active.rawValue })
        #expect(await fixture.ani.updates.count == 2)
    }

    @Test func persistedCooldownStopsNewBatchAfterRestartEvenWithHealthyIdentity() async throws {
        let fixture = try Fixture()
        _ = fixture.match("a", candidates: [candidate(42, score: 0.7)])
        await fixture.ani.setError(.rateLimited(Date.now.addingTimeInterval(600)))
        await fixture.resolve()
        _ = fixture.match("b", candidates: [candidate(42, score: 0.7)])
        await fixture.ani.setError(nil)
        let client = fixture.ani, clock = fixture.clock
        let restored = TrackerSyncEngine(modelContainer: fixture.container, credentials: fixture.credentials,
            defaults: UserDefaults(suiteName: "ResolutionRestart.\(UUID())")!, now: { clock.value },
            clientFactory: { _, _, _ in client }, resolutionPause: {}, performsStartupTasks: false)
        await restored.refreshConnection(.aniList)
        #expect(restored.connectionState(for: .aniList).isConnected)
        let count = await client.calls.filter { $0 == "media" }.count
        await restored.resolveAttention(scope: .init(serverID: fixture.server.description, seriesID: "b"), rememberExclusions: true)
        #expect(await client.calls.filter { $0 == "media" }.count == count)
        #expect(restored.resolutionReport?.waiting == 1)
    }

    @Test func aLiveSnapshotForAnotherSeriesCannotPublish() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let other = fixture.series("other", count: 1)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: other, books: fixture.books(other, numbers: [1])) }
        await fixture.resolve()
        #expect(fixture.engine.resolutionReport?.waiting == 1)
        #expect(await fixture.ani.updates.isEmpty)
    }

    @Test func reconnectIsReportedOnceAndServiceScopePreservesOtherTracker() async throws {
        let fixture = try Fixture(token: false)
        let ani = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let mal = fixture.match("match", service: .myAnimeList, candidates: [candidate(42, score: 0.7)])
        await fixture.resolve(service: .aniList)
        #expect(fixture.engine.resolutionReport?.reconnect == [.aniList])
        #expect(ani.outcome == .ambiguous && mal.outcome == .ambiguous)
        #expect(await fixture.mal.calls.isEmpty)
    }

    @Test func permanentUpdateFailurePausesInsteadOfRepeatingAndClearsObsoleteQueue() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 1)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1])) }
        await fixture.ani.setUpdateError(.validation("Wrong mapping"))
        await fixture.resolve()
        #expect(fixture.links.first?.progressSyncPaused == true)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerMutationRecord>()) == 0)
        #expect(fixture.engine.resolutionReport?.paused == 1)
        await fixture.engine.retryPending(userInitiated: true)
        #expect(await fixture.ani.calls.filter { $0 == "update" }.count == 1)
    }

    @Test func laterRemoteAdvanceAlsoPausesRatherThanRegressingProgress() async throws {
        let fixture = try Fixture()
        _ = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 1)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1])) }
        await fixture.resolve()
        let count = await fixture.ani.updates.count
        await fixture.ani.setEntry(.entry(.init(mediaID: 42, chapterProgress: 9, volumeProgress: nil, status: .completed, updatedAt: nil)))
        let expanded = fixture.series("match", count: 2)
        await fixture.engine.syncLinkedProgress(for: expanded, liveBooks: fixture.books(expanded, numbers: [1, 2]))
        #expect(fixture.links.first?.progressSyncPaused == true)
        #expect(await fixture.ani.updates.count == count)
    }

    @Test func repeatedTapsAreSingleFlightAndServerChangeStopsRemainingBatch() async throws {
        let fixture = try Fixture()
        _ = fixture.match("a", candidates: [candidate(42, score: 0.7)])
        _ = fixture.match("b", candidates: [candidate(42, score: 0.7)])
        let gate = ResolutionGate()
        await fixture.ani.setGate(gate)
        let task = Task { await fixture.resolve() }
        await gate.waitUntilStarted()
        #expect(fixture.engine.resolutionActivity != nil)
        await fixture.resolve()
        #expect(await fixture.ani.calls.filter { $0 == "media" }.count == 1)
        await fixture.engine.activeServerDidChange(to: nil)
        await gate.open()
        await task.value
        #expect(fixture.links.isEmpty)
        #expect(fixture.engine.resolutionActivity == nil && fixture.engine.resolutionReport == nil)
        #expect(await fixture.ani.updates.isEmpty)
    }

    @Test func resolutionResponsivenessBenchmark() async throws {
        let fixture = try Fixture()
        for index in 0..<1500 {
            let series = fixture.series("unrelated-\(index)", count: 8)
            fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
            for number in 1...8 {
                let book = Book(key: .init(serverID: fixture.server, remoteID: "catalog-\(index)-\(number)"), seriesKey: series.key,
                    title: "Chapter \(number)", number: String(number), numberSort: Double(number), sizeBytes: 1,
                    fileHash: "fixture", mediaType: "application/zip", pageCount: 10, readPage: nil, completed: false,
                    readProgressModifiedAt: nil, lastModified: nil, trackerProgressUnit: .chapter)
                fixture.container.mainContext.insert(CachedBookRecord(book: book))
            }
        }
        try fixture.container.mainContext.save()
        let record = fixture.match("only-actionable", candidates: [])
        var times: [Double] = []
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                times.append(Date.timeIntervalSinceReferenceDate)
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        let start = Date.timeIntervalSinceReferenceDate
        await fixture.resolve()
        let elapsed = Date.timeIntervalSinceReferenceDate - start
        try await Task.sleep(for: .milliseconds(50))
        heartbeat.cancel()
        await heartbeat.value
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        let result: [String: Double] = ["elapsedSeconds": elapsed, "maxMainActorGapSeconds": gaps.max() ?? 0]
        print("RESOLUTION_BENCHMARK", result)
        #expect(record.outcome == .ignored)
    }

    @Test func expirationCheckpointsBatchAndRestoredRunExcludesNewAndCompletedTargets() async throws {
        let background = ResolutionBackgroundProbe()
        background.expireAtProcessed = 1
        let fixture = try Fixture(background: background)
        let a = fixture.match("a", candidates: [])
        let b = fixture.match("b", candidates: [])
        await fixture.resolve()
        let saved = try #require(TrackerResolutionJob.load(from: fixture.defaults))
        #expect(saved.processed == 1 && saved.total == 2)
        #expect(saved.targets?.map(\.seriesID) == ["b"])
        #expect(a.outcome == .ignored && b.outcome == .ambiguous)
        #expect(fixture.engine.pendingResolutionScope == saved.scope)
        #expect(!fixture.engine.isResolvingAttention && fixture.engine.resolutionActivity == nil)
        #expect(background.finishes == [false])
        // A reconsidered completed target and a newly arriving task are outside
        // the captured remainder, even though they now need attention again.
        try fixture.engine.reconsiderMatch(recordID: a.id)
        let c = fixture.match("c", candidates: [])
        let restored = TrackerSyncEngine(modelContainer: fixture.container, credentials: fixture.credentials,
            defaults: fixture.defaults, resolutionPause: {}, performsStartupTasks: false)
        #expect(restored.pendingResolutionScope == saved.scope)
        await restored.resolveAttention(scope: saved.scope, rememberExclusions: true)
        #expect(a.outcome == .temporarilyFailed && b.outcome == .ignored && c.outcome == .ambiguous)
        #expect(restored.resolutionReport?.handled == 2)
        #expect(TrackerResolutionJob.load(from: fixture.defaults) == nil)
        #expect(restored.pendingResolutionScope == nil)
    }

    @Test func partialSeriesResumesOnlyRemainingServiceWithOriginalExclusionChoice() async throws {
        let background = ResolutionBackgroundProbe()
        let fixture = try Fixture(background: background, pause: {
            await background.expire()
            try Task.checkCancellation()
        })
        for service in TrackerService.allCases { fixture.match("match", service: service, candidates: [candidate(42, score: 0.7)]) }
        let value = fixture.series("match", count: 2)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 1.5])) }
        await fixture.resolve(remember: false)
        let saved = try #require(TrackerResolutionJob.load(from: fixture.defaults))
        #expect(saved.processed == 0 && saved.total == 1 && !saved.rememberExclusions)
        #expect(saved.targets?.first?.services == [.myAnimeList])
        #expect(await fixture.ani.updates.count == 1)
        #expect(await fixture.mal.updates.isEmpty)
        let ani = fixture.ani, mal = fixture.mal
        let restored = TrackerSyncEngine(modelContainer: fixture.container, credentials: fixture.credentials,
            defaults: fixture.defaults, clientFactory: { service, _, _ in service == .aniList ? ani : mal },
            resolutionPause: {}, performsStartupTasks: false)
        restored.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1, 1.5])) }
        await restored.resolveAttention(scope: saved.scope, rememberExclusions: true)
        #expect(await ani.updates.count == 1)
        #expect(await mal.updates.count == 1)
        #expect(fixture.links.count == 2 && fixture.links.allSatisfy { !$0.automaticallyExcludeUnrecognizedFiles })
        #expect(TrackerResolutionJob.load(from: fixture.defaults) == nil)
    }

    @Test func cancellingNavigationCallerDoesNotCancelEngineOwnedBatch() async throws {
        let fixture = try Fixture()
        let record = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        let value = fixture.series("match", count: 1)
        fixture.engine.setSnapshotLoader { _, _ in TrackerSeriesSnapshot.live(series: value, books: fixture.books(value, numbers: [1])) }
        let gate = ResolutionGate()
        await fixture.ani.setGate(gate)
        let caller = Task { await fixture.resolve() }
        await gate.waitUntilStarted()
        caller.cancel()
        await gate.open()
        await caller.value
        #expect(record.outcome == .linked)
        #expect(await fixture.ani.updates.count == 1)
        #expect(TrackerResolutionJob.load(from: fixture.defaults) == nil)
    }

    @Test func checkpointExistsBeforeBackgroundAdmissionAndEarlyExpirationSendsNothing() async throws {
        let background = ResolutionBackgroundProbe()
        background.expireOnBegin = true
        let fixture = try Fixture(background: background)
        let record = fixture.match("match", candidates: [candidate(42, score: 0.7)])
        background.onBegin = { #expect(TrackerResolutionJob.load(from: fixture.defaults)?.targets == nil) }
        await fixture.resolve()
        #expect(record.outcome == .ambiguous)
        #expect(await fixture.ani.calls.isEmpty)
        #expect(TrackerResolutionJob.load(from: fixture.defaults) != nil)
        #expect(fixture.engine.pendingResolutionScope != nil)
    }

    @Test func expirationAfterFinalCheckpointDoesNotLeaveAnEmptyResumeAction() async throws {
        let background = ResolutionBackgroundProbe()
        background.expireAtProcessed = 1
        let fixture = try Fixture(background: background)
        fixture.match("only", candidates: [])
        await fixture.resolve()
        #expect(TrackerResolutionJob.load(from: fixture.defaults) == nil)
        #expect(fixture.engine.pendingResolutionScope == nil)
        #expect(background.finishes == [true])
    }

    @Test func corruptJournalDoesNotCreateBackgroundWork() throws {
        let defaults = UserDefaults(suiteName: "ResolutionCorrupt.\(UUID())")!
        defaults.set(Data("broken".utf8), forKey: TrackerResolutionJob.storageKey)
        #expect(TrackerResolutionJob.load(from: defaults) == nil)
    }

    @Test func interruptedMatchingSearchesThenClearsTheActualAttentionQueue() async throws {
        let fixture = try Fixture()
        let record = fixture.match("interrupted", candidates: [])
        record.outcome = .temporarilyFailed
        await fixture.ani.setSearchResults([.init(id: 42, title: "Fixture", alternateTitle: nil, total: 2)])
        let series = fixture.series("interrupted")
        fixture.engine.setSnapshotLoader { _, _ in .live(series: series, books: fixture.books(series, numbers: [1, 2])) }
        await fixture.resolve()
        #expect(await fixture.ani.calls.filter { $0 == "search" }.count == 1)
        #expect(record.outcome == .linked)
        #expect(fixture.engine.attention.snapshot.groups.isEmpty)
        #expect(TrackerAttentionCounts(groups: fixture.engine.attention.snapshot.groups).total == 0)
        #expect(fixture.engine.resolutionReport?.remainingAttention == 0)
        #expect(fixture.engine.resolutionReport?.summary.contains("series checked") == true)
    }

    @Test func completedEmptySearchSkipsButFailedSearchNeverBecomesNoMatch() async throws {
        let empty = try Fixture()
        let skipped = empty.match("empty", candidates: [])
        skipped.outcome = .temporarilyFailed
        await empty.resolve()
        #expect(skipped.outcome == .ignored)
        #expect(empty.engine.attention.snapshot.groups.first?.category == .ignored)
        #expect(empty.engine.resolutionReport?.leftUnlinked == 1)

        let failed = try Fixture()
        let interrupted = failed.match("failure", candidates: [])
        interrupted.outcome = .temporarilyFailed
        await failed.ani.setSearchError(.transient("Offline"))
        await failed.resolve(remember: false)
        #expect(interrupted.outcome == .temporarilyFailed)
        #expect(interrupted.nextRetryAt != nil && interrupted.lastError != nil)
        #expect(failed.engine.attention.snapshot.groups.first?.category == .waiting)
        #expect(failed.engine.resolutionReport?.waiting == 1)
        #expect(failed.links.isEmpty)
        let count = await failed.ani.calls.count
        await failed.resolve()
        #expect(await failed.ani.calls.count == count)
        await failed.ani.setSearchError(nil)
        await failed.ani.setSearchResults([.init(id: 42, title: "Fixture", alternateTitle: nil, total: 2)])
        let series = failed.series("failure")
        let client = failed.ani, clock = failed.clock
        let restored = TrackerSyncEngine(modelContainer: failed.container, credentials: failed.credentials,
            defaults: failed.defaults, now: { clock.value }, clientFactory: { _, _, _ in client },
            resolutionPause: {}, performsStartupTasks: false)
        restored.setSnapshotLoader { _, _ in .live(series: series, books: failed.books(series, numbers: [1, 1.5])) }
        failed.clock.advance(600)
        await restored.verifyHealthOnForeground()
        #expect(failed.links.count == 1)
        #expect(failed.links.first?.automaticallyExcludeUnrecognizedFiles == false)
        #expect(restored.attention.snapshot.groups.isEmpty)
    }

    @Test func searchRateLimitPersistsWithoutLinkAndStopsTheNextSeriesAndRestart() async throws {
        let fixture = try Fixture()
        for id in ["a", "b"] { fixture.match(id, candidates: []).outcome = .temporarilyFailed }
        await fixture.ani.setSearchError(.rateLimited(fixture.clock.value.addingTimeInterval(600)))
        await fixture.resolve()
        #expect(await fixture.ani.calls.filter { $0 == "search" }.count == 1)
        #expect(fixture.engine.resolutionReport?.waiting == 2)
        #expect(fixture.engine.attention.snapshot.groups.allSatisfy { $0.category == .waiting })
        #expect(fixture.links.isEmpty)
        // A healthy identity after relaunch must not bypass the persisted 429.
        fixture.match("new", candidates: []).outcome = .temporarilyFailed
        await fixture.ani.setSearchError(nil)
        let client = fixture.ani, clock = fixture.clock
        let restored = TrackerSyncEngine(modelContainer: fixture.container, credentials: fixture.credentials,
            defaults: fixture.defaults, now: { clock.value }, clientFactory: { _, _, _ in client },
            resolutionPause: {}, performsStartupTasks: false)
        await restored.refreshConnection(.aniList)
        await restored.resolveAttention(scope: .init(serverID: fixture.server.description, seriesID: "new"), rememberExclusions: true)
        #expect(await client.calls.filter { $0 == "search" }.count == 1)
        #expect(restored.resolutionReport?.waiting == 1)
    }

    @Test func searchAuthenticationAndPermanentErrorsShowRequiredAction() async throws {
        for error in [TrackerClientError.authentication("Expired"), .validation("Invalid query")] {
            let fixture = try Fixture()
            fixture.match("failed", candidates: []).outcome = .temporarilyFailed
            await fixture.ani.setSearchError(error)
            await fixture.resolve()
            let record = try #require(fixture.matches.first)
            #expect(record.outcome == .temporarilyFailed && record.nextRetryAt == nil)
            #expect(record.lastError != nil)
            #expect(fixture.engine.attention.snapshot.groups.first?.category == .needsAttention)
            #expect(fixture.engine.resolutionReport?.remainingAttention == 1)
            #expect(fixture.engine.resolutionReport?.summary.contains("still need attention") == true)
            #expect(fixture.links.isEmpty)
            #expect(await fixture.ani.updates.isEmpty)
        }
    }

    @Test func newestDuplicateLinkResolvesExceptionsAndKeepsManualOverridesAndOtherTracker() async throws {
        let fixture = try Fixture()
        let series = fixture.series("duplicate", count: 3)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        let older = TrackerLinkRecord(serverID: fixture.server, seriesID: "duplicate", service: TrackerService.aniList.rawValue,
            mediaID: 99, mediaTitle: "Obsolete", rule: .automatic(overrides: [:]), state: .active)
        older.progressSyncPaused = true
        older.updatedAt = .distantPast
        let newest = TrackerLinkRecord(serverID: fixture.server, seriesID: "duplicate", service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Fixture", mediaChapterCount: 2,
            rule: .automatic(overrides: ["b1.5": .init(chapterProgress: 1)]), state: .active)
        let other = TrackerLinkRecord(serverID: fixture.server, seriesID: "duplicate", service: TrackerService.myAnimeList.rawValue,
            mediaID: 7, mediaTitle: "Other tracker", rule: .disabled, state: .active)
        for link in [older, newest, other] { fixture.container.mainContext.insert(link) }
        let books = fixture.books(series, numbers: [1, 1.5, 2.5])
        for book in books { fixture.container.mainContext.insert(CachedBookRecord(book: book)) }
        fixture.engine.setSnapshotLoader { _, _ in .live(series: series, books: books) }
        try fixture.container.mainContext.save()
        let before = try await TrackerAttentionLoader.load(container: fixture.container, serverID: fixture.server.description, updates: [])
        #expect(TrackerAttentionCounts(groups: before.groups).total == 1)
        await fixture.resolve(service: .aniList)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: newest.encodedRule)
            == .automatic(overrides: ["b1.5": .init(chapterProgress: 1), "b2.5": .init()]))
        #expect(older.progressSyncPaused && older.mediaID == 99)
        #expect(other.mediaID == 7 && other.resolutionPolicyEnabled == false)
        #expect(fixture.engine.counts(for: .aniList).linked == 1)
        #expect(fixture.engine.linkDetails(for: series).count == 2)
        #expect(fixture.engine.attention.snapshot.groups.isEmpty)
        #expect(fixture.engine.resolutionReport?.remainingAttention == 0)
    }

    @Test func newestManualPauseWinsOverOlderAutomaticDuplicate() async throws {
        let fixture = try Fixture()
        let series = fixture.series("paused", count: 1)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        let old = TrackerLinkRecord(serverID: fixture.server, seriesID: "paused", service: TrackerService.aniList.rawValue,
            mediaID: 99, mediaTitle: "Old", rule: .automatic(overrides: [:]), state: .needsRuleReview)
        old.updatedAt = .distantPast
        let manual = TrackerLinkRecord(serverID: fixture.server, seriesID: "paused", service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Manual", rule: .manualPerItem(["b1.0": .init(volumeProgress: 3)]), state: .active)
        manual.progressSyncPaused = true
        fixture.container.mainContext.insert(old); fixture.container.mainContext.insert(manual)
        let rule = manual.encodedRule
        await fixture.resolve()
        #expect(manual.encodedRule == rule && manual.progressSyncPaused)
        #expect(await fixture.ani.calls.isEmpty)
        #expect(fixture.engine.attention.snapshot.groups.first?.category == .ignored)
        #expect(TrackerAttentionCounts(groups: fixture.engine.attention.snapshot.groups).total == 0)
    }

    @Test(arguments: [[1.0, 1.5], [1.0, 2.0]])
    func completeLiveCatalogRemovesStaleCachedExtraButExcludesRealLiveExtra(numbers: [Double]) async throws {
        let fixture = try Fixture()
        let series = fixture.series("stale", count: 2)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        let link = TrackerLinkRecord(serverID: fixture.server, seriesID: "stale", service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Fixture", mediaChapterCount: 2, rule: .automatic(overrides: [:]), state: .active)
        fixture.container.mainContext.insert(link)
        let live = fixture.books(series, numbers: numbers)
        for book in fixture.books(series, numbers: numbers + [2.5]) { fixture.container.mainContext.insert(CachedBookRecord(book: book)) }
        fixture.engine.setSnapshotLoader { _, _ in .live(series: series, books: live) }
        await fixture.resolve()
        let rule = try JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule)
        let hasLiveExtra = numbers.contains(1.5)
        #expect(rule == .automatic(overrides: hasLiveExtra ? ["b1.5": .init()] : [:]))
        #expect(fixture.engine.resolutionReport?.filesUnlinked == (hasLiveExtra ? 1 : 0))
        #expect(fixture.engine.attention.snapshot.groups.isEmpty)
        let context = ModelContext(fixture.container)
        #expect(Set(try context.fetch(FetchDescriptor<CachedBookRecord>()).map(\.remoteID)) == Set(live.map { $0.key.remoteID }))
    }

    @Test func incompleteLiveCatalogCannotPruneCachedExceptionsOrPublish() async throws {
        let fixture = try Fixture()
        let series = fixture.series("partial", count: 3)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        let link = TrackerLinkRecord(serverID: fixture.server, seriesID: "partial", service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Fixture", mediaChapterCount: 2, rule: .automatic(overrides: [:]), state: .active)
        fixture.container.mainContext.insert(link)
        for book in fixture.books(series, numbers: [1, 2.5]) { fixture.container.mainContext.insert(CachedBookRecord(book: book)) }
        fixture.engine.setSnapshotLoader { _, _ in .live(series: series, books: fixture.books(series, numbers: [1])) }
        await fixture.resolve()
        let context = ModelContext(fixture.container)
        #expect(try context.fetchCount(FetchDescriptor<CachedBookRecord>()) == 2)
        #expect(fixture.engine.resolutionReport?.waiting == 1)
        #expect(fixture.engine.attention.snapshot.groups.first?.category == .waiting)
        #expect(await fixture.ani.updates.isEmpty)
        #expect(try JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) == .automatic(overrides: [:]))
    }

    @Test func manualDuplicateCreatedDuringFailedMetadataRequestIsNeverOverwritten() async throws {
        let fixture = try Fixture()
        let series = fixture.series("manual-race")
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        let old = TrackerLinkRecord(serverID: fixture.server, seriesID: series.key.remoteID, service: TrackerService.aniList.rawValue,
            mediaID: 42, mediaTitle: "Old", rule: .automatic(overrides: [:]), state: .needsRuleReview)
        old.updatedAt = .distantPast
        fixture.container.mainContext.insert(old)
        let gate = ResolutionGate()
        await fixture.ani.setGate(gate)
        await fixture.ani.setError(.transient("Offline"))
        let task = Task { await fixture.resolve() }
        await gate.waitUntilStarted()
        let manual = TrackerLinkRecord(serverID: fixture.server, seriesID: series.key.remoteID, service: TrackerService.aniList.rawValue,
            mediaID: 99, mediaTitle: "New manual choice", rule: .manualPerItem(["b1.0": .init(chapterProgress: 8)]), state: .needsRuleReview)
        fixture.container.mainContext.insert(manual)
        try fixture.container.mainContext.save()
        let rule = manual.encodedRule, stamp = manual.updatedAt
        await gate.open()
        await task.value
        #expect(manual.encodedRule == rule && manual.updatedAt == stamp && !manual.resolutionPolicyEnabled)
        #expect(old.updatedAt == .distantPast)
        #expect(TrackerLinkRecord.authoritative(fixture.links).first === manual)
        #expect(fixture.engine.resolutionReport?.remainingAttention == 1)
        #expect(await fixture.ani.updates.isEmpty)
    }

    @Test func resumedDeferredSearchProcessesWaitingTargetWithOriginalChoice() async throws {
        let fixture = try Fixture()
        let record = fixture.match("resumed-search", candidates: [])
        record.outcome = .temporarilyFailed
        record.userDecisionRaw = TrackerMatchUserDecision.resolveCurrentExclusions.rawValue
        record.nextRetryAt = .distantPast
        var job = TrackerResolutionJob(scope: .init(serverID: fixture.server.description), rememberExclusions: false)
        job.targets = [.init(seriesID: record.seriesID, services: [.aniList])]
        job.total = 1
        try job.save(to: fixture.defaults)
        await fixture.ani.setSearchResults([.init(id: 42, title: "Fixture", alternateTitle: nil, total: 2)])
        let series = fixture.series(record.seriesID)
        fixture.engine.setSnapshotLoader { _, _ in .live(series: series, books: fixture.books(series, numbers: [1, 1.5])) }
        await fixture.resolve(remember: true)
        #expect(record.outcome == .linked)
        #expect(fixture.links.first?.automaticallyExcludeUnrecognizedFiles == false)
        #expect(fixture.engine.attention.snapshot.groups.isEmpty)
        #expect(TrackerResolutionJob.load(from: fixture.defaults) == nil)
    }

    @Test func legacyCheckpointWithoutFinalAttentionCountStillDecodes() throws {
        let fixture = try Fixture()
        let job = TrackerResolutionJob(scope: .init(serverID: fixture.server.description), rememberExclusions: false)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        var report = try #require(object["report"] as? [String: Any])
        report.removeValue(forKey: "remainingAttention")
        object["report"] = report
        let decoded = try JSONDecoder().decode(TrackerResolutionJob.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!decoded.rememberExclusions && decoded.report.remainingAttention == nil)
    }

    private func candidate(_ id: Int, score: Double, contradictions: [String] = []) -> TrackerMatchCandidate {
        .init(media: .init(id: id, title: "Fixture", alternateTitle: nil, total: 2), score: score,
              matchedLocalTitle: "Fixture", matchedRemoteTitle: "Fixture", signals: [], contradictions: contradictions)
    }
    private func progress(_ id: String, _ number: Double, name: String? = nil, completed: Bool = true) -> TrackerBookProgress {
        .init(bookID: id, numberSort: number, completed: completed, trackerProgressUnit: .chapter,
              title: name ?? "Chapter \(number)", number: String(number))
    }

    @MainActor private final class Fixture {
        let server = ServerID()
        let clock = ResolutionClock()
        let container: ModelContainer
        let engine: TrackerSyncEngine
        let credentials: InMemoryTrackerCredentialStore
        let ani = ResolutionClient(service: .aniList)
        let mal = ResolutionClient(service: .myAnimeList)
        let defaults = UserDefaults(suiteName: "Resolution.\(UUID())")!
        init(token: Bool = true, background: (any TrackerResolutionBackgroundExecuting)? = nil,
             pause: @escaping @Sendable () async throws -> Void = {}) throws {
            container = try AppModelContainer.make(inMemory: true)
            credentials = InMemoryTrackerCredentialStore(values: token ? [.aniListToken: "fixture", .myAnimeListToken: "fixture"] : [:])
            let ani = ani, mal = mal, clock = clock
            engine = TrackerSyncEngine(modelContainer: container, credentials: credentials,
                defaults: defaults,
                clientIDConfiguration: .init(aniList: "fixture", myAnimeList: "fixture"),
                now: { clock.value },
                clientFactory: { service, _, _ in service == .aniList ? ani : mal },
                resolutionPause: pause, performsStartupTasks: false, resolutionBackground: background)
        }
        var links: [TrackerLinkRecord] { (try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [] }
        var matches: [TrackerMatchRecord] { (try? container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())) ?? [] }
        func series(_ id: String, count: Int = 2) -> Series {
            .init(key: .init(serverID: server, remoteID: id), libraryID: "library", title: "Fixture", summary: "", status: "ongoing",
                readingDirection: "LEFT_TO_RIGHT", genres: [], tags: [], booksCount: count, booksReadCount: count,
                booksInProgressCount: 0, lastModified: nil, libraryContentType: .manga)
        }
        func books(_ series: Series, numbers: [Double]) -> [Book] {
            numbers.map { number in
                .init(key: .init(serverID: server, remoteID: "b\(number)"), seriesKey: series.key, title: "Chapter \(number)",
                    number: String(number), numberSort: number, sizeBytes: 1, fileHash: "fixture", mediaType: "application/zip",
                    pageCount: 10, readPage: 10, completed: true, readProgressModifiedAt: nil, lastModified: nil, trackerProgressUnit: .chapter)
            }
        }
        @discardableResult func match(_ id: String, service: TrackerService = .aniList, candidates: [TrackerMatchCandidate]) -> TrackerMatchRecord {
            let value = series(id)
            container.mainContext.insert(CachedSeriesRecord(series: value))
            let record = TrackerMatchRecord(series: value, service: service, identity: .init(series: value), outcome: .ambiguous, candidates: candidates)
            container.mainContext.insert(record)
            try! container.mainContext.save()
            return record
        }
        func resolve(service: TrackerService? = nil, remember: Bool = true) async {
            await engine.resolveAttention(scope: .init(serverID: server.description, service: service), rememberExclusions: remember)
        }
    }
}

private actor ResolutionClient: TrackerClient {
    let service: TrackerService
    var calls: [String] = []
    var updates: [TrackerDesiredState] = []
    var remote: TrackerRemoteEntryResult = .missing
    var error: TrackerClientError?
    var updateError: TrackerClientError?
    var searchResults: [TrackerMedia] = []
    var searchError: TrackerClientError?
    var gate: ResolutionGate?
    func setGate(_ gate: ResolutionGate) { self.gate = gate }
    init(service: TrackerService) { self.service = service }
    func setEntry(_ value: TrackerRemoteEntryResult) { remote = value }
    func setError(_ value: TrackerClientError?) { error = value }
    func setUpdateError(_ value: TrackerClientError) { updateError = value }
    func identity() async throws -> TrackerIdentity { calls.append("identity"); return .init(id: 1, name: "Fixture") }
    func setSearchResults(_ value: [TrackerMedia]) { searchResults = value }
    func setSearchError(_ value: TrackerClientError?) { searchError = value }
    func search(title: String) async throws -> [TrackerMedia] {
        calls.append("search")
        if let searchError { throw searchError }
        return searchResults
    }
    func media(mediaID: Int) async throws -> TrackerMedia? {
        calls.append("media")
        if let gate { await gate.enter() }
        if let error { throw error }
        return .init(id: mediaID, title: "Fixture", alternateTitle: nil, total: 2)
    }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult { calls.append("entry"); return remote }
    func update(mediaID: Int, desiredState: TrackerDesiredState) async throws -> TrackerUpdateAcknowledgement {
        calls.append("update")
        if let updateError { throw updateError }
        updates.append(desiredState)
        return .init(service: service, mediaID: mediaID, chapterProgress: desiredState.chapterProgress,
            volumeProgress: desiredState.volumeProgress, status: desiredState.status, acknowledgedAt: .now)
    }
}

private actor ResolutionGate {
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var continuation: CheckedContinuation<Void, Never>?
    func enter() async {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func open() { continuation?.resume(); continuation = nil }
}

private final class ResolutionClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date.now
    var value: Date { lock.lock(); defer { lock.unlock() }; return date }
    func advance(_ interval: TimeInterval) { lock.lock(); defer { lock.unlock() }; date = date.addingTimeInterval(interval) }
}

@MainActor
private final class ResolutionBackgroundProbe: TrackerResolutionBackgroundExecuting {
    var expireAtProcessed: Int?
    var expireOnBegin = false
    var onBegin: (() -> Void)?
    var expiration: (() -> Void)?
    var finishes: [Bool] = []
    func begin(id: UUID, expiration: @escaping @MainActor () -> Void) async {
        self.expiration = expiration
        onBegin?()
        if expireOnBegin { expiration() }
    }
    func update(id: UUID, activity: TrackerResolutionActivity) {
        if activity.processed == expireAtProcessed { expiration?() }
    }
    func finish(id: UUID, success: Bool) { finishes.append(success) }
    func expire() { expiration?() }
}
