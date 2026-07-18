import SwiftUI
import UIKit
import WidgetKit

struct TsundokuWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: TsundokuSystemSnapshot
}

struct TsundokuWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TsundokuWidgetEntry {
        TsundokuWidgetEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (TsundokuWidgetEntry) -> Void) {
        completion(TsundokuWidgetEntry(
            date: .now,
            snapshot: context.isPreview ? .preview : TsundokuSharedStore.loadSnapshot()
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TsundokuWidgetEntry>) -> Void) {
        let entry = TsundokuWidgetEntry(date: .now, snapshot: TsundokuSharedStore.loadSnapshot())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

struct ContinueReadingWidget: Widget {
    let kind = "com.kramji12.KomgaReader.continue-reading"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ContinueReadingWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Continue Reading")
        .description("Resume your most recently read books at the exact saved position.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ContinueReadingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TsundokuWidgetEntry

    var body: some View {
        if let first = entry.snapshot.recentItems.first {
            switch family {
            case .systemSmall:
                SmallResumeView(item: first)
                    .widgetURL(first.resumeURL)
            case .systemLarge:
                ResumeListView(items: Array(entry.snapshot.recentItems.prefix(5)))
            default:
                ResumeListView(items: Array(entry.snapshot.recentItems.prefix(2)))
            }
        } else {
            ContentUnavailableView {
                Label("Nothing to resume", systemImage: "book.closed")
            } description: {
                Text("Start reading in Tsundoku")
            }
        }
    }
}

private struct SmallResumeView: View {
    let item: SystemResumeItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            WidgetCover(item: item)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            LinearGradient(
                colors: [.clear, .black.opacity(0.9)],
                startPoint: .center,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(item.seriesTitle)
                    .font(.headline)
                    .lineLimit(2)
                Text(progressLabel(item))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                ProgressView(value: item.progress)
                    .tint(.white)
            }
            .foregroundStyle(.white)
            .padding(12)
        }
        .clipped()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Resume \(item.seriesTitle), \(progressLabel(item))")
    }
}

private struct ResumeListView: View {
    let items: [SystemResumeItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Continue Reading", systemImage: "book.fill")
                .font(.headline)
            ForEach(items) { item in
                Link(destination: item.resumeURL) {
                    HStack(spacing: 8) {
                        WidgetCover(item: item)
                            .frame(width: 32, height: 48)
                            .clipShape(.rect(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.seriesTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("\(item.bookTitle) · \(progressLabel(item))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            ProgressView(value: item.progress)
                                .tint(.accentColor)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tint)
                            .frame(width: 28, height: 28)
                            .background(.tint.opacity(0.12), in: Circle())
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

private struct WidgetCover: View {
    let item: SystemResumeItem

    var body: some View {
        if let data = try? Data(contentsOf: item.coverURL), let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color.accentColor.opacity(0.16)
                Image(systemName: "book.closed.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
            }
        }
    }
}

struct ReadingStatisticsWidget: Widget {
    let kind = "com.kramji12.KomgaReader.reading-statistics"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TsundokuWidgetProvider()) { entry in
            ReadingStatisticsWidgetView(statistics: entry.snapshot.statistics)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Reading Statistics")
        .description("See pages read today and this week across your devices.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ReadingStatisticsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let statistics: ReadingStatistics

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 10 : 14) {
            Label("Reading", systemImage: "chart.bar.fill")
                .font(.headline)
            if family == .systemSmall {
                StatisticValue(value: statistics.pagesToday, label: "pages today")
                Divider()
                StatisticValue(value: statistics.pagesThisWeek, label: "this week")
            } else {
                HStack(spacing: 24) {
                    StatisticValue(value: statistics.pagesToday, label: "Pages today")
                    Divider()
                    StatisticValue(value: statistics.pagesThisWeek, label: "Pages this week")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}

private struct StatisticValue: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.formatted())
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(.tint)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func progressLabel(_ item: SystemResumeItem) -> String {
    item.pageCount > 0 ? "Page \(item.page) of \(item.pageCount)" : "Page \(item.page)"
}

private extension TsundokuSystemSnapshot {
    static let preview: Self = {
        let item = SystemResumeItem(
            serverID: "preview",
            seriesID: "series",
            bookID: "book",
            seriesTitle: "We Never Learn",
            bookTitle: "Volume 7",
            page: 37,
            pageCount: 192,
            readAt: .now
        )
        return Self(
            series: [SystemSeriesSummary(serverID: "preview", seriesID: "series", title: "We Never Learn")],
            recentItems: [item],
            statistics: ReadingStatistics(pagesToday: 42, pagesThisWeek: 186),
            generatedAt: .now
        )
    }()
}

@main
struct TsundokuWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinueReadingWidget()
        ReadingStatisticsWidget()
    }
}
