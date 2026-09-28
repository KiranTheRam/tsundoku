import SwiftUI
import UIKit

enum ReaderPageThumbnailMetrics {
    /// Every grid cell uses one manga-page shape so rows stay aligned; wide
    /// spreads are letterboxed inside it rather than stretching a row.
    static let cellAspectRatio: CGFloat = 0.7

    static func minimumCellWidth(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 132 : 96
    }

    static func clampedPage(_ page: Int, pageCount: Int) -> Int? {
        guard pageCount > 0 else { return nil }
        return min(max(0, page), pageCount - 1)
    }
}

/// Full-screen page overview for image books. Page artwork stays neutral and
/// the surrounding chrome stays opaque near-black, like the rest of the reader.
struct ReaderPageGridView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let book: Book
    let pageCount: Int
    let currentPage: Int
    let bookmarkedPages: Set<Int>
    let client: ServerClient?
    let loader: PageLoader
    let onSelect: (Int) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            Button { onSelect(index) } label: {
                                ReaderPageGridCell(
                                    book: book,
                                    pageIndex: index,
                                    isCurrent: index == currentPage,
                                    isBookmarked: bookmarkedPages.contains(index),
                                    client: client,
                                    loader: loader
                                )
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityIdentifier("reader.pageGrid.page.\(index + 1)")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .scrollIndicators(.visible)
                .onAppear { proxy.scrollTo(currentPage, anchor: .center) }
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.97).ignoresSafeArea())
        .accessibilityIdentifier("reader.pageGrid")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pages").font(.headline)
                Text("\(book.displayTitle) · Page \(currentPage + 1) of \(pageCount)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .padding(.leading, 8)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close pages")
            .accessibilityIdentifier("reader.pageGrid.close")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .readerChromePanel()
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var columns: [GridItem] {
        [GridItem(
            .adaptive(minimum: ReaderPageThumbnailMetrics.minimumCellWidth(
                isRegularWidth: horizontalSizeClass == .regular
            )),
            spacing: 12
        )]
    }
}

private struct ReaderPageGridCell: View {
    let book: Book
    let pageIndex: Int
    let isCurrent: Bool
    let isBookmarked: Bool
    let client: ServerClient?
    let loader: PageLoader
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        VStack(spacing: 6) {
            ReaderPageThumbnailImage(image: image, didFail: didFail)
                .aspectRatio(ReaderPageThumbnailMetrics.cellAspectRatio, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            isCurrent ? Color.accentColor : .white.opacity(0.14),
                            lineWidth: isCurrent ? 3 : 1
                        )
                }
                .overlay(alignment: .topTrailing) {
                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .padding(5)
                            .background(.black.opacity(0.7), in: .rect(cornerRadius: 4))
                            .padding(4)
                    }
                }
            Text("\(pageIndex + 1)")
                .font(.caption.weight(isCurrent ? .bold : .regular).monospacedDigit())
                .foregroundStyle(isCurrent ? .white : .white.opacity(0.7))
        }
        .contentShape(.rect)
        .task(id: pageIndex) {
            let loaded = await loader.thumbnail(for: book, zeroBasedPage: pageIndex, client: client)
            guard !Task.isCancelled else { return }
            image = loaded
            didFail = loaded == nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(pageIndex + 1)")
        .accessibilityValue([
            isCurrent ? "Current page" : nil,
            isBookmarked ? "Bookmarked" : nil
        ].compactMap(\.self).joined(separator: ", "))
    }
}

/// Floating preview of the slider's target page while scrubbing.
struct ReaderScrubPreview: View {
    let book: Book
    let page: Int
    let client: ServerClient?
    let loader: PageLoader
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        VStack(spacing: 6) {
            ReaderPageThumbnailImage(image: image, didFail: didFail)
                .frame(width: 96, height: 96 / ReaderPageThumbnailMetrics.cellAspectRatio)
                .clipShape(.rect(cornerRadius: 6))
            Text("Page \(page + 1)")
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(.white)
        .padding(10)
        .readerChromePanel()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: page) {
            // Keep the previous preview visible and skip pages crossed only
            // momentarily during a fast drag.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let loaded = await loader.thumbnail(for: book, zeroBasedPage: page, client: client)
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded }
            didFail = loaded == nil
        }
    }
}

private struct ReaderPageThumbnailImage: View {
    let image: UIImage?
    let didFail: Bool

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if didFail {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.4))
            } else {
                ProgressView().tint(.white)
            }
        }
    }
}
