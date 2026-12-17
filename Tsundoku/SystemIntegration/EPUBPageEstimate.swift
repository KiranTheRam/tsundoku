import UIKit

/// How many words make one EPUB page on this device. Statistics store the
/// words read in the EPUB reader; each device shows them as pages of its own
/// size: its screen in portrait, one column, laid out with its EPUB reader
/// defaults (font, size, line height, margins, spacing, paragraph style).
/// The same reading therefore shows more pages on a phone with large type
/// than on an iPad with small type, while the words behind them are shared.
struct EPUBPageEstimate: Equatable, Sendable {
    /// Used until the app has measured this device (and by unit tests).
    static let fallbackWordsPerPage: Double = 250
    static let wordsPerPageRange: ClosedRange<Double> = 40...1500

    /// The text area of a page, in points.
    var pageSize: CGSize
    var fontSize: Double
    var lineHeight: Double
    /// The width of an average English word and its following space at
    /// `fontSize`, before letter and word spacing.
    var wordWidth: Double
    var characterSpacing: Double
    var wordSpacing: Double
    var paragraphStyle: EPUBParagraphStyle

    /// Characters in an average word, without the space after it.
    static let charactersPerWord = 4.7

    var wordsPerPage: Double {
        let spacedWordWidth = wordWidth
            + characterSpacing * fontSize * Self.charactersPerWord
            + wordSpacing * fontSize
        guard spacedWordWidth > 0, fontSize > 0, lineHeight > 0 else { return Self.fallbackWordsPerPage }
        // Lines end before the next word fits, so a line holds a little less
        // than its width divided by the word width.
        let wordsPerLine = max(1, Double(pageSize.width) / spacedWordWidth - 0.5)
        let lines = max(1, (Double(pageSize.height) / (fontSize * lineHeight)).rounded(.down))
        // Paragraphs end in part-filled lines; spaced paragraphs also leave
        // a gap between them.
        let fill: Double = switch paragraphStyle {
        case .margin: 0.82
        case .indented, .publisher: 0.9
        }
        let words = wordsPerLine * lines * fill
        return min(Self.wordsPerPageRange.upperBound, max(Self.wordsPerPageRange.lowerBound, words))
    }

    static func pages(words: Int, wordsPerPage: Double) -> Int {
        guard words > 0 else { return 0 }
        return Int((Double(words) / max(1, wordsPerPage)).rounded())
    }

    /// Converts words by hour into pages that add up to the day's pages
    /// (largest remainders), so hourly cells agree with the day's total.
    static func apportion(_ words: [Int], wordsPerPage: Double) -> [Int] {
        let total = pages(words: words.reduce(0, +), wordsPerPage: wordsPerPage)
        let exact = words.map { Double(max(0, $0)) / max(1, wordsPerPage) }
        var result = exact.map { Int($0.rounded(.down)) }
        var remaining = total - result.reduce(0, +)
        for index in exact.indices.sorted(by: { exact[$0] - Double(result[$0]) > exact[$1] - Double(result[$1]) })
        where remaining > 0 && words[index] > 0 {
            result[index] += 1
            remaining -= 1
        }
        return result
    }
}

extension EPUBPageEstimate {
    /// This device's page: the screen in portrait, inside the safe area the
    /// reader pads its text from, less the reader's margins.
    @MainActor
    static func current(preferences: EPUBReaderPreferences) -> EPUBPageEstimate {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screen = scene?.screen.bounds.size ?? CGSize(width: 402, height: 874)
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        let insets = window?.safeAreaInsets ?? .zero
        // Portrait: the long side is the height. In landscape the island's
        // inset sits on a side, so take the larger of top and left.
        let top = max(insets.top, insets.left, 20)
        let bottom = max(insets.bottom, 20)
        let width = min(screen.width, screen.height)
        let height = max(screen.width, screen.height)
        return make(
            preferences: preferences,
            screenSize: CGSize(width: width, height: height),
            topInset: top,
            bottomInset: bottom
        )
    }

    static func make(
        preferences: EPUBReaderPreferences,
        screenSize: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> EPUBPageEstimate {
        let margin = preferences.horizontalMargin
        return EPUBPageEstimate(
            pageSize: CGSize(
                width: max(1, Double(screenSize.width) - margin * 2),
                height: max(1, Double(screenSize.height - topInset - bottomInset) - 16)
            ),
            fontSize: preferences.fontSize,
            lineHeight: preferences.lineHeight,
            wordWidth: wordWidth(for: preferences.fontFamily, size: preferences.fontSize),
            characterSpacing: preferences.characterSpacing,
            wordSpacing: preferences.wordSpacing,
            paragraphStyle: preferences.paragraphStyle
        )
    }

    /// Measures typical English prose in the reader's font. Fonts WebKit
    /// loads itself (Libron) or the book's own font use a similar serif.
    static func wordWidth(for family: EPUBFontFamily, size: Double) -> Double {
        let sample = "The quick brown fox jumps over the lazy dog while she reads another chapter of the story before bed tonight and thinks about what will happen next "
        let words = Double(sample.split(separator: " ").count)
        let font = uiFont(for: family, size: CGFloat(size))
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return Double(width) / words
    }

    private static func uiFont(for family: EPUBFontFamily, size: CGFloat) -> UIFont {
        let named: String? = switch family {
        case .athelas: "Athelas-Regular"
        case .charter, .libron, .publisher: "Charter-Roman"
        case .iowanOldStyle: "IowanOldStyle-Roman"
        case .baskerville: "Baskerville"
        case .system, .serif: nil
        }
        if let named, let font = UIFont(name: named, size: size) { return font }
        let system = UIFont.systemFont(ofSize: size)
        if family == .serif, let descriptor = system.fontDescriptor.withDesign(.serif) {
            return UIFont(descriptor: descriptor, size: size)
        }
        if family == .system { return system }
        return UIFont(name: "Georgia", size: size) ?? system
    }
}
