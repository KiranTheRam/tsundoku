import SwiftData
import SwiftUI

struct DownloadsView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \DownloadRecord.updatedAt, order: .reverse) private var records: [DownloadRecord]
    @State private var errorMessage: String?

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle", description: Text("Download books from a series to read without a connection."))
            } else {
                Section {
                    ForEach(records) { record in
                        DownloadRow(record: record)
                            .contextMenu {
                                if record.state == .paused {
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
                } header: {
                    Text("\(storageText) stored on this device")
                }
            }
        }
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
        .task { appState.downloads.reconnect() }
    }

    private var storageText: String {
        ByteCountFormatter.string(fromByteCount: records.reduce(0) { $0 + $1.sizeBytes }, countStyle: .file)
    }

    private func remove(_ record: DownloadRecord) {
        do { try appState.downloads.remove(record) }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 5) {
                Text(record.seriesTitle).font(.headline)
                Text(record.bookTitle).font(.subheadline).foregroundStyle(.secondary)
                ProgressView(value: Double(record.completedPages), total: Double(max(1, record.pageCount)))
                HStack {
                    Text(record.state.rawValue.capitalized)
                    Spacer()
                    Text("\(record.completedPages)/\(record.pageCount)")
                }.font(.caption).foregroundStyle(.secondary)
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
