import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \HistoryRecord.readAt, order: .reverse) private var history: [HistoryRecord]
    @State private var recentlyUpdated: [Series] = []
    @State private var continueReading: [Series] = []
    @State private var isLoadingUpdates = false
    @State private var updateError: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if !continueReading.isEmpty {
                    sectionHeader("Continue Reading", symbol: "play.circle.fill")
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 14) {
                            ForEach(continueReading) { item in
                                NavigationLink(value: item) {
                                    ContinueReadingCard(series: item)
                                }
                                .buttonStyle(PressableCardButtonStyle())
                            }
                        }.padding(.horizontal)
                    }.scrollIndicators(.hidden)
                }

                if !recentlyUpdated.isEmpty {
                    sectionHeader("Recently Updated", symbol: "sparkles")
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(recentlyUpdated) { item in
                                NavigationLink(value: item) {
                                    SeriesCard(series: item).frame(width: 142)
                                }
                                .buttonStyle(PressableCardButtonStyle())
                            }
                        }.padding(.horizontal)
                    }.scrollIndicators(.hidden)
                } else if isLoadingUpdates {
                    sectionHeader("Recently Updated", symbol: "sparkles")
                    SeriesRailSkeleton()
                } else if let updateError {
                    LoadFailureView(title: "Recent updates unavailable", message: updateError) {
                        Task { await loadRecentlyUpdated() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                }

                if !history.isEmpty {
                    sectionHeader("Recent History", symbol: "clock.arrow.circlepath")
                    VStack(spacing: 10) {
                        ForEach(history.prefix(8)) { entry in
                            HStack {
                                Image(systemName: "book.pages").frame(width: 36).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.seriesTitle).font(.headline).lineLimit(1)
                                    Text("\(entry.bookTitle) · Page \(entry.page)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(entry.readAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .cardSurface()
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal)
                }

                if recentlyUpdated.isEmpty && history.isEmpty && !isLoadingUpdates && updateError == nil {
                    ContentUnavailableView("Your reading home", systemImage: "books.vertical", description: Text("Connect a content server and start reading to fill this page."))
                        .frame(maxWidth: .infinity, minHeight: 400)
                }
            }.padding(.vertical)
        }
        .navigationTitle("Home")
        .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
        .refreshable { await refreshFromServer() }
        .task(id: homeLoadTaskID) { await loadRecentlyUpdated() }
        .task(id: continueReadingTaskID) { await loadContinueReading() }
    }

    private func sectionHeader(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).displayHeader().padding(.horizontal)
    }

    private var continueReadingTaskID: String {
        let profile = appState.activeProfile?.id.description ?? "none"
        let connection = appState.activeClient == nil ? "pending" : "ready"
        let seriesIDs = history.prefix(30).map(\.seriesID).joined(separator: ",")
        return "\(profile):\(connection):\(seriesIDs)"
    }

    private var homeLoadTaskID: String {
        let profile = appState.activeProfile
        let defaultLibrary = profile.flatMap { appState.defaultLibraryID(for: $0.id) } ?? "all"
        return "\(profile?.id.description ?? "none"):\(appState.activeClient == nil ? "pending" : "ready"):\(defaultLibrary)"
    }

    private func loadRecentlyUpdated() async {
        let libraryID = appState.activeProfile.flatMap { appState.defaultLibraryID(for: $0.id) }
        let cached = cachedSeries(libraryID: libraryID).sorted {
            ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast)
        }.prefix(24).map { $0 }
        recentlyUpdated = cached
        isLoadingUpdates = cached.isEmpty
        updateError = nil
        guard let client = appState.activeClient else { return }
        do {
            let values = try await client.updatedSeries(pageSize: 24, libraryID: libraryID).content
            recentlyUpdated = values
            cache(values)
        } catch is CancellationError {
            return
        } catch {
            if recentlyUpdated.isEmpty { updateError = error.localizedDescription }
        }
        isLoadingUpdates = false
    }

    private func refreshFromServer() async {
        await appState.refreshPosterArtwork()
        await loadRecentlyUpdated()
        await loadContinueReading()
    }

    private func loadContinueReading() async {
        guard let activeServer = appState.activeProfile?.id.description else {
            continueReading = []
            return
        }
        var seen = Set<String>()
        let ids = history
            .filter { $0.serverID == activeServer && seen.insert($0.seriesID).inserted }
            .prefix(12)
            .map(\.seriesID)

        let cachedByRemoteID = Dictionary(
            cachedSeries(libraryID: nil).map { ($0.key.remoteID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        continueReading = ids
            .compactMap { cachedByRemoteID[$0] }
            .filter { $0.booksReadCount < $0.booksCount }

        guard let client = appState.activeClient else { return }
        let fetched = await withTaskGroup(of: (Int, Series?).self, returning: [Series].self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask {
                    guard !Task.isCancelled else { return (index, nil) }
                    return (index, try? await client.series(id: id))
                }
            }
            var values: [(Int, Series)] = []
            for await (index, series) in group {
                if let series { values.append((index, series)) }
            }
            return values.sorted { $0.0 < $1.0 }.map(\.1)
        }
        guard !Task.isCancelled else { return }
        let inProgress = fetched.filter { $0.booksReadCount < $0.booksCount }
        if !inProgress.isEmpty || continueReading.isEmpty { continueReading = inProgress }
        cache(fetched)
    }

    private func cache(_ seriesValues: [Series]) {
        let context = appState.modelContainer.mainContext
        for series in seriesValues {
            let id = series.id
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { $0.id == id })
            if let record = try? context.fetch(descriptor).first {
                record.payload = (try? JSONEncoder().encode(series)) ?? record.payload
                record.libraryID = series.libraryID
                record.title = series.title
                record.cachedAt = .now
            } else {
                context.insert(CachedSeriesRecord(series: series))
            }
        }
        try? context.save()
    }

    private func cachedSeries(libraryID: String?) -> [Series] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { $0.serverID == serverID })
        return ((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? [])
            .filter { libraryID == nil || $0.libraryID == libraryID }
            .compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
    }
}

private struct ContinueReadingCard: View {
    let series: Series

    var body: some View {
        HStack(spacing: 12) {
            RemotePosterView(series: series)
                .frame(width: 72, height: 108)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 8) {
                Text(series.title)
                    .font(.headline)
                    .lineLimit(3)
                Text(continueReadingDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ProgressView(value: series.progress)
                        .tint(.accentColor)
                    Text(series.progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Label("Open series", systemImage: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: 260, alignment: .leading)
        .cardSurface()
        .contentShape(.rect(cornerRadius: DesignTokens.panelCornerRadius))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Continue reading \(series.title)")
    }

    private var continueReadingDetail: String {
        if series.booksInProgressCount > 0 {
            return "\(series.booksInProgressCount) \(series.booksInProgressCount == 1 ? "book" : "books") in progress"
        }
        return "\(series.booksReadCount) of \(series.booksCount) books read"
    }
}
