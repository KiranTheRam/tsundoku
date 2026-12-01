import Foundation

/// The two lines of a reader's title. A line that repeats the one above it
/// is dropped, so a book named like its series is shown once.
struct ReaderTitleLines: Equatable {
    let primary: String
    let secondary: String?

    /// An empty primary line is replaced by the secondary one.
    init(primary: String, secondary: String?) {
        let primary = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = secondary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secondary = trimmedSecondary.isEmpty ? nil : trimmedSecondary
        guard !primary.isEmpty else {
            self.primary = secondary ?? ""
            self.secondary = nil
            return
        }
        self.primary = primary
        self.secondary = secondary.flatMap { Self.matches($0, primary) ? nil : $0 }
    }

    /// EPUB: the current section's contents entry, with the book below. Before
    /// the first entry (or without a contents list) the book, with the series
    /// below.
    static func epub(sectionTitle: String?, bookTitle: String, seriesTitle: String) -> ReaderTitleLines {
        if let sectionTitle, !sectionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ReaderTitleLines(primary: sectionTitle, secondary: bookTitle)
        }
        return ReaderTitleLines(primary: bookTitle, secondary: seriesTitle)
    }

    /// Image reader: the series, with the chapter or volume below.
    static func image(seriesTitle: String, bookTitle: String) -> ReaderTitleLines {
        ReaderTitleLines(primary: seriesTitle, secondary: bookTitle)
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
