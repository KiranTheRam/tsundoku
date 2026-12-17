import Foundation

/// Counts the words of a prepared EPUB section for reading statistics. Text
/// inside tags, `<head>`, `<style>` and `<script>` is skipped. Each CJK
/// character counts as a word, since those scripts do not separate words.
enum EPUBWordCount {
    static func count(html: String) -> Int {
        var words = 0
        var inWord = false
        var inTag = false
        var tagName = ""
        var readingTagName = false
        var skipping: String? // The element whose content is skipped.
        var bodyStarted = !html.contains("<body")
        var entity: String? // Inside an entity such as `&mdash;`.
        for scalar in html.unicodeScalars {
            if let name = entity {
                if scalar == ";" || scalar.properties.isWhitespace || name.count > 10 {
                    entity = nil
                    // Spaces and dashes separate words; `&rsquo;` in
                    // "don&rsquo;t" does not.
                    if scalar != ";" || separatingEntities.contains(name.lowercased()) { inWord = false }
                } else {
                    entity = name + String(scalar)
                }
                continue
            }
            if inTag {
                if scalar == ">" {
                    inTag = false
                    let name = tagName.lowercased()
                    if name == "body" { bodyStarted = true }
                    if let skip = skipping {
                        if name == "/" + skip { skipping = nil }
                    } else if name == "style" || name == "script" || name == "head" {
                        skipping = name
                    }
                } else if readingTagName {
                    if scalar.properties.isWhitespace || scalar == "/" && !tagName.isEmpty {
                        readingTagName = false
                    } else {
                        tagName.unicodeScalars.append(scalar)
                    }
                }
                continue
            }
            if scalar == "<" {
                inTag = true
                tagName = ""
                readingTagName = true
                inWord = false
                continue
            }
            guard bodyStarted, skipping == nil else { continue }
            if scalar == "&" {
                entity = ""
                continue
            }
            if isCJK(scalar) {
                words += 1
                inWord = false
            } else if scalar.properties.isWhitespace {
                inWord = false
            } else if !inWord {
                if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    words += 1
                    inWord = true
                }
            }
        }
        return words
    }

    private static let separatingEntities: Set<String> = [
        "nbsp", "ensp", "emsp", "thinsp", "mdash", "ndash", "#160", "#8211", "#8212", "#x2014", "#x2013", "#xa0",
    ]

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xAC00...0xD7AF: true
        default: false
        }
    }
}

/// A settled reading position for statistics: the section and how far
/// through it (`nil` until the restored position is known).
struct EPUBReadingPoint: Equatable, Sendable {
    var spine: Int
    var percentage: Double?
}

enum EPUBWordProgress {
    /// Words read moving from one settled position to the next: forward
    /// within a section, or on into the next section. Moving backward and
    /// jumping further (contents, scrubbing) read nothing.
    static func wordsRead(from start: EPUBReadingPoint, to end: EPUBReadingPoint, sectionWords: [Int: Int]) -> Int {
        let endFraction = min(1, max(0, end.percentage ?? 0))
        let words: Double
        if end.spine == start.spine {
            let startFraction = min(1, max(0, start.percentage ?? endFraction))
            words = max(0, endFraction - startFraction) * Double(sectionWords[start.spine] ?? 0)
        } else if end.spine == start.spine + 1 {
            let startFraction = min(1, max(0, start.percentage ?? 1))
            words = (1 - startFraction) * Double(sectionWords[start.spine] ?? 0)
                + endFraction * Double(sectionWords[end.spine] ?? 0)
        } else {
            words = 0
        }
        return Int(words.rounded())
    }
}
