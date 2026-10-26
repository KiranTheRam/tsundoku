import SwiftData
import SwiftUI

struct DownloadsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var records: [DownloadRecord]
    @State private var errorMessage: String?
    @State private var queueExpanded = true
    @State private var expandedSeries: Set<String> = []

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle", description: Text("Download books from a series to read without a connection."))
                    .themedListRow()
            } else {
                Section {
                    DisclosureGroup(isExpanded: $queueExpanded) {
                        if queue.isEmpty {
                            Text("No active downloads").foregroundStyle(.secondary)
                        } else {
                            ForEach(queue) { record in downloadRow(record) }
                        }
                    } label: {
                        Label("Download queue · \(queue.count)", systemImage: "arrow.down.circle")
                            .font(.headline)
                            .accessibilityIdentifier("downloads.queue")
                    }
                } header: {
                    DownloadStorageSummary(storageText: storageText, speeds: appState.downloads.transferSpeeds)
                }
                .themedListRow()

                if !completedSeries.isEmpty {
                    Section("Downloaded") {
                        ForEach(completedSeries) { series in
                            DisclosureGroup(isExpanded: seriesExpansion(series.id)) {
                                ForEach(series.records) { record in downloadRow(record) }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(series.title).font(.headline)
                                    Text("\(series.records.count) \(series.records.count == 1 ? "book" : "books") · \(ByteCountFormatter.string(fromByteCount: series.sizeBytes, countStyle: .file))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("downloads.series.\(series.id)")
                            }
                        }
                    }
                    .themedListRow()
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Downloads")
        .toolbar {
            if !records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Remove completed", systemImage: "trash") {
                            for record in records where record.state == .complete { remove(record) }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .alert("Download error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            appState.downloads.reconnect()
            await appState.downloads.monitorTransferSpeeds()
        }
    }

    private var queue: [DownloadRecord] {
        DownloadQueuePolicy.ordered(records.filter { $0.state != .complete })
    }

    private var completedSeries: [DownloadedSeriesGroup] { DownloadedSeriesGroup.make(records) }

    private func seriesExpansion(_ id: String) -> Binding<Bool> {
        Binding(get: { expandedSeries.contains(id) }, set: { expanded in
            if expanded { expandedSeries.insert(id) } else { expandedSeries.remove(id) }
        })
    }

    private func downloadRow(_ record: DownloadRecord) -> some View {
        Group {
            if record.state == .complete {
                Button { open(record) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.bookTitle).foregroundStyle(.primary)
                            Text(ByteCountFormatter.string(fromByteCount: record.sizeBytes, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("downloads.book.\(record.bookID)")
                .accessibilityHint("Opens the downloaded book")
            } else {
                DownloadRow(record: record, speeds: appState.downloads.transferSpeeds)
            }
        }
        .contextMenu {
            if record.state == .paused || record.state == .failed {
                Button("Resume", systemImage: "play") { appState.downloads.resume(record) }
            } else if record.state == .downloading || record.state == .queued {
                Button("Pause", systemImage: "pause") { appState.downloads.pause(record) }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { remove(record) }
        }
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { remove(record) }
        }
    }

    private var storageText: String {
        ByteCountFormatter.string(fromByteCount: records.reduce(0) { $0 + $1.sizeBytes }, countStyle: .file)
    }

    private func remove(_ record: DownloadRecord) {
        do { try appState.downloads.remove(record) }
        catch { errorMessage = error.localizedDescription }
    }

    private func open(_ record: DownloadRecord) {
        let book: Book?
        if let stored = record.book {
            book = stored
        } else {
            let id = record.id
            let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.id == id })
            book = (try? modelContext.fetch(descriptor).first)
                .flatMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
            if let book {
                record.bookPayload = (try? JSONEncoder().encode(book)) ?? Data()
                try? modelContext.save()
            }
        }
        guard let book else {
            errorMessage = "This older download is missing its book metadata. Remove it and download it again while connected."
            return
        }
        appState.presentReader(
            book: book,
            seriesTitle: record.seriesTitle,
            seriesReadingDirection: record.seriesReadingDirection,
            seriesTags: record.seriesTags,
            opensDownloadedPackage: true
        )
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    let speeds: DownloadTransferSpeeds

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 5) {
                Text(record.seriesTitle).font(.headline)
                Text(record.bookTitle).font(.subheadline).foregroundStyle(.secondary)
                ThemedLinearProgress(value: Double(record.completedPages) / Double(max(1, record.pageCount)))
                HStack {
                    Text(record.state.rawValue.capitalized)
                    Spacer()
                    Text("\(record.completedPages)/\(record.pageCount)")
                }.font(.caption).foregroundStyle(.secondary)
                if record.state == .downloading {
                    Text(DownloadSpeedSnapshot.formatted(speeds.snapshot.megabitsPerSecond(for: record.id)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("downloads.speed.\(record.bookID)")
                }
                if let error = record.lastError { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
            }
        }
        .padding(.vertical, 3)
    }

    private var symbol: String {
        switch record.state {
        case .complete: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        case .queued: "clock.fill"
        case .downloading: "arrow.down.circle.fill"
        }
    }
    private var color: Color { record.state == .failed ? .red : record.state == .complete ? .green : .blue }
}

private struct DownloadStorageSummary: View {
    let storageText: String
    let speeds: DownloadTransferSpeeds

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(storageText) stored on this device")
            Text("Total speed · \(DownloadSpeedSnapshot.formatted(speeds.snapshot.totalMegabitsPerSecond))")
                .monospacedDigit()
                .accessibilityIdentifier("downloads.totalSpeed")
        }
        .textCase(nil)
    }
}

/// Server and provider series identities keep equally named series separate.
/// Decode owned metadata once per projection rather than in sort comparisons.
struct DownloadedSeriesGroup: Identifiable {
    let id: String
    let title: String
    let records: [DownloadRecord]
    var sizeBytes: Int64 { records.reduce(0) { $0 + $1.sizeBytes } }

    static func make(_ records: [DownloadRecord]) -> [Self] {
        let entries = records.filter { $0.state == .complete }.map { record in
            (record: record, book: record.book)
        }
        let grouped = Dictionary(grouping: entries) { entry in
            let identity = entry.book.map { "series:" + $0.seriesKey.remoteID }
                ?? "legacy-title:" + entry.record.seriesTitle
            return entry.record.serverID + "|" + identity
        }
        return grouped.map { id, entries in
            let sorted = entries.sorted { left, right in
                if let a = left.book?.numberSort, let b = right.book?.numberSort, a != b { return a < b }
                let order = left.record.bookTitle.localizedStandardCompare(right.record.bookTitle)
                return order == .orderedSame ? left.record.id < right.record.id : order == .orderedAscending
            }
            return Self(id: id, title: sorted[0].record.seriesTitle, records: sorted.map(\.record))
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
