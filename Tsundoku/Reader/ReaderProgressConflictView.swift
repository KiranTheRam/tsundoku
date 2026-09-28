import SwiftUI
import UIKit

struct ReaderProgressConflictView: View {
    let conflict: ReaderProgressConflict
    let book: Book
    let pages: [BookPage]
    let client: ServerClient?
    let loader: PageLoader
    let preferences: ReaderPreferences
    let onChoose: (ReaderProgressChoice) -> Void
    let onClose: () -> Void

    @State private var previewChoice: ReaderProgressChoice?

    var body: some View {
        Group {
            if let previewChoice {
                ReaderProgressFullPreview(
                    choice: previewChoice,
                    book: book,
                    pages: pages,
                    client: client,
                    loader: loader,
                    preferences: preferences,
                    onBack: { self.previewChoice = nil }
                )
            } else {
                chooser
            }
        }
    }

    private var chooser: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close progress comparison")
                .accessibilityIdentifier("progressConflict.close")
                Spacer()
            }
            .padding(.horizontal, 8)

            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text("Choose Reading Progress")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        Text("These saved pages do not match. Preview either position, then choose the one Tsundoku should keep.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 560)

                    HStack(alignment: .top, spacing: 12) {
                        ForEach(conflict.choices) { choice in
                            choiceCard(choice)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: 760)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }

    private func choiceCard(_ choice: ReaderProgressChoice) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(choice.label)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("Page \(choice.oneBasedPage) of \(conflict.pageCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                previewChoice = choice
            } label: {
                ZStack(alignment: .bottom) {
                    ReaderProgressPagePreview(
                        book: book,
                        zeroBasedPage: choice.zeroBasedPage,
                        client: client,
                        loader: loader
                    )
                    HStack(spacing: 5) {
                        Image(systemName: "eye.fill")
                        Text("Preview")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.78), in: .capsule)
                    .padding(8)
                }
                .aspectRatio(0.68, contentMode: .fit)
                .background(.black)
                .clipShape(.rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(.primary.opacity(0.12), lineWidth: 1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(choice.label), page \(choice.oneBasedPage)")
            .accessibilityIdentifier("progressConflict.\(choice.id).preview")

            Button("Use Page \(choice.oneBasedPage)") {
                onChoose(choice)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Use \(choice.label) progress at page \(choice.oneBasedPage)")
            .accessibilityIdentifier("progressConflict.\(choice.id).choose")
        }
        .padding(10)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }
}

private struct ReaderProgressPagePreview: View {
    let book: Book
    let zeroBasedPage: Int
    let client: ServerClient?
    let loader: PageLoader

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("Preview unavailable")
                        .font(.caption)
                }
                .foregroundStyle(.white.opacity(0.8))
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: zeroBasedPage) {
            image = nil
            failed = false
            do {
                image = try await loader.image(
                    for: book,
                    segment: PageSegment(
                        pageIndex: zeroBasedPage,
                        normalizedCrop: CGRect(x: 0, y: 0, width: 1, height: 1)
                    ),
                    cropPolicy: .none,
                    client: client
                )
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
        }
    }
}

private struct ReaderProgressFullPreview: View {
    let choice: ReaderProgressChoice
    let book: Book
    let pages: [BookPage]
    let client: ServerClient?
    let loader: PageLoader
    let preferences: ReaderPreferences
    let onBack: () -> Void

    @State private var currentPage: Int
    @State private var showsChrome = true

    init(
        choice: ReaderProgressChoice,
        book: Book,
        pages: [BookPage],
        client: ServerClient?,
        loader: PageLoader,
        preferences: ReaderPreferences,
        onBack: @escaping () -> Void
    ) {
        self.choice = choice
        self.book = book
        self.pages = pages
        self.client = client
        self.loader = loader
        self.preferences = preferences
        self.onBack = onBack
        _currentPage = State(initialValue: choice.zeroBasedPage)
    }

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            let units = ReaderPagePlanner.units(
                pages: pages,
                preferences: preferences,
                landscape: landscape
            )

            ZStack {
                Color.black.ignoresSafeArea()
                ReaderHost(
                    units: units,
                    pages: pages,
                    book: book,
                    client: client,
                    loader: loader,
                    preferences: preferences,
                    initialPage: choice.zeroBasedPage,
                    navigationRequestID: 0,
                    centersVerticalNavigation: false,
                    onPageChanged: { currentPage = $0 },
                    onPageSettled: { currentPage = $0 },
                    onBoundaryReached: { _ in false },
                    onToggleChrome: { withAnimation(.snappy) { showsChrome.toggle() } }
                )
                .id("preview-\(choice.id)-\(preferences.mode.rawValue)-\(landscape)")
                .ignoresSafeArea()

                Color.black.opacity(max(0, 1 - preferences.brightness) * 0.8)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()

                if showsChrome {
                    VStack {
                        HStack {
                            Button(action: onBack) {
                                Label("Back", systemImage: "chevron.backward")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityIdentifier("progressConflict.preview.back")
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(choice.label)
                                    .font(.headline)
                                Text("Preview only")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.72))
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .readerChromePanel()
                        .padding(.horizontal)
                        .padding(.top, 8)

                        Spacer()

                        Text("Page \(currentPage + 1) of \(pages.count) · Browsing here will not change saved progress")
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .readerChromePanel()
                            .padding(.horizontal)
                            .padding(.bottom, 8)
                    }
                    .foregroundStyle(.white)
                    .transition(.opacity)
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(showsChrome ? .automatic : .hidden)
    }
}
