import CryptoKit
import Foundation
import UniformTypeIdentifiers

struct EPUBPreparedDocument: Sendable {
    let fragment: String
    let html: String
    let resources: [String: String]
}

enum EPUBBundledFont {
    private static let faces: [(name: String, weight: Int, style: String)] = [
        ("Libron-Regular", 400, "normal"),
        ("Libron-Italic", 400, "italic"),
        ("Libron-Bold", 700, "normal"),
        ("Libron-BoldItalic", 700, "italic")
    ]

    static var cssRules: String {
        faces.map { face in
            "@font-face{font-family:\"Tsundoku Libron\";src:url(\"tsundoku-font://bundle/\(face.name).woff2\") format(\"woff2\");font-weight:\(face.weight);font-style:\(face.style)}"
        }.joined()
    }

    static func fileURL(for resourceURL: URL, bundle: Bundle = .main) -> URL? {
        guard resourceURL.scheme == "tsundoku-font",
              resourceURL.host == "bundle",
              resourceURL.query == nil,
              resourceURL.fragment == nil,
              let face = faces.first(where: { resourceURL.path == "/\($0.name).woff2" }) else {
            return nil
        }
        return bundle.url(forResource: face.name, withExtension: "woff2")
    }
}

enum EPUBDocumentBuilder {
    static func prepare(
        fragment: String,
        preferences: EPUBReaderPreferences,
        baseURL: URL,
        isTablet: Bool = false
    ) -> EPUBPreparedDocument {
        let sanitized = removeUntrustedMarkup(from: fragment)
        let pairs = resourcePairs(in: sanitized, baseURL: baseURL)
        let mappings = Dictionary(
            pairs.map { pair in
                (pair.sanitized.absoluteString, customResourceURL(for: pair.sanitized).absoluteString)
            },
            uniquingKeysWith: { first, _ in first }
        )
        var rewritten = sanitized
        for pair in pairs.sorted(by: { $0.original.count > $1.original.count }) {
            let local = mappings[pair.sanitized.absoluteString]!
            rewritten = rewritten.replacingOccurrences(of: pair.original, with: local)
        }
        rewritten = removeCredentialQueries(from: rewritten)
        return EPUBPreparedDocument(
            fragment: rewritten,
            html: wrap(EPUBTypographyNormalizer.normalize(rewritten), preferences: preferences, isTablet: isTablet),
            resources: Dictionary(uniqueKeysWithValues: mappings.map { ($0.value, $0.key) })
        )
    }

    static func resourceReferences(in html: String, baseURL: URL) -> [URL] {
        var seen = Set<String>()
        return resourcePairs(in: html, baseURL: baseURL)
            .map(\.sanitized)
            .filter { seen.insert($0.absoluteString).inserted }
    }

    private static func resourcePairs(in html: String, baseURL: URL) -> [(original: String, sanitized: URL)] {
        let patterns = [
            #"(?i)(?:src|href)\s*=\s*["']([^"']*?/book-resources\?[^"']+)["']"#,
            #"(?i)url\(\s*["']?([^"')]*?/book-resources\?[^"')]+)["']?\s*\)"#
        ]
        var seen = Set<String>()
        var result: [(String, URL)] = []
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in expression.matches(in: html, range: range) {
                guard match.numberOfRanges > 1,
                      let valueRange = Range(match.range(at: 1), in: html) else { continue }
                let value = String(html[valueRange]).replacingOccurrences(of: "&amp;", with: "&")
                guard let url = EPUBResourceReference.sanitized(value, relativeTo: baseURL),
                      seen.insert(value).inserted else { continue }
                result.append((value, url))
            }
        }
        return result
    }

    static func customResourceURL(for remoteURL: URL) -> URL {
        let token = Data(remoteURL.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return URL(string: "tsundoku-resource://remote/\(token)")!
    }

    static func remoteURL(from customURL: URL) -> URL? {
        guard customURL.scheme == "tsundoku-resource", customURL.host == "remote" else { return nil }
        var token = customURL.lastPathComponent
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while token.count % 4 != 0 { token.append("=") }
        guard let data = Data(base64Encoded: token),
              let value = String(data: data, encoding: .utf8) else { return nil }
        return URL(string: value)
    }

    static func resourceFileName(for remoteURL: URL) -> String {
        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        let pathExtension = remoteURL.pathExtension.nilIfEmpty ?? "resource"
        return "\(hash).\(pathExtension)"
    }

    static func resourceMIMEType(for remoteURL: URL) -> String {
        let resourcePath = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name.caseInsensitiveCompare("file") == .orderedSame })?
            .value
        let pathExtension = resourcePath
            .flatMap { URL(fileURLWithPath: $0).pathExtension.nilIfEmpty }
            ?? remoteURL.pathExtension.nilIfEmpty
        guard let pathExtension = pathExtension?.lowercased() else {
            return "application/octet-stream"
        }
        let knownFontType: String? = switch pathExtension {
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        default: nil
        }
        return knownFontType
            ?? UTType(filenameExtension: pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
    }

    static func unwrapServerPage(_ data: Data) throws -> String {
        if let decoded = try? JSONDecoder().decode(String.self, from: data) { return decoded }
        guard let raw = String(data: data, encoding: .utf8) else { throw KavitaClientError.invalidResponse }
        return raw
    }

    private static func removeUntrustedMarkup(from html: String) -> String {
        var value = replacing(
            pattern: #"(?is)<script\b[^>]*>.*?</script\s*>"#,
            in: html,
            with: ""
        )
        value = replacing(
            pattern: #"(?i)\s+on[a-z]+\s*=\s*(["']).*?\1"#,
            in: value,
            with: ""
        )
        value = replacing(
            pattern: #"(?i)(href|src)\s*=\s*(["'])\s*javascript:[^"']*\2"#,
            in: value,
            with: "$1=\"#\""
        )
        return value
    }

    private static func removeCredentialQueries(from html: String) -> String {
        replacing(
            pattern: #"(?i)([?&](?:apiKey|api_key|token|auth)=)[^&"'\s)>]*"#,
            in: html,
            with: ""
        )
    }

    private static func replacing(pattern: String, in value: String, with replacement: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return expression.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
    }

    private static func wrap(
        _ normalized: EPUBTypographyNormalizer.Result,
        preferences: EPUBReaderPreferences,
        isTablet: Bool
    ) -> String {
        let fragment = normalized.fragment
        // Body text a publisher styles with classes (often divs) follows the
        // reader's typography exactly like paragraphs do.
        let textSelectors = (["html body .book-content p", "html body .book-content li", "html body .book-content blockquote"]
            + normalized.paragraphClasses.map { "html body .book-content .\($0)" })
            .joined(separator: ",")
        let colors: (
            background: String,
            foreground: String,
            link: String,
            overrides: String,
            pageCue: String,
            pageEdge: String
        ) = switch preferences.theme {
        case .dark: ("#111111", "#f0f0f0", "#8ab4f8", "", "rgba(255,255,255,.13)", "rgba(255,255,255,.26)")
        case .black:
            (
                "#000000",
                "#ffffff",
                "#ffffff",
                "html body .book-content,html body .book-content *:not(img):not(svg):not(video){background-color:transparent!important;color:#ffffff!important}html body .book-content a{text-decoration:underline!important}",
                "rgba(255,255,255,.15)",
                "rgba(255,255,255,.30)"
            )
        case .light: ("#ffffff", "#171717", "#2459a8", "", "rgba(0,0,0,.28)", "rgba(255,255,255,.45)")
        case .sepia: ("#f4ecd8", "#3d3427", "#735c2e", "", "rgba(0,0,0,.24)", "rgba(255,255,255,.35)")
        }
        let alignmentRule: String = switch preferences.textAlignment {
        case .publisher: ""
        case .left: "\(textSelectors){text-align:left!important}"
        case .justified: "\(textSelectors){text-align:justify!important;text-justify:inter-word}"
        }
        let paragraphSelectors = (["html body .book-content p"]
            + normalized.paragraphClasses.map { "html body .book-content .\($0)" })
            .joined(separator: ",")
        let paragraphRule: String = switch preferences.paragraphStyle {
        case .publisher: ""
        case .margin: "\(paragraphSelectors){text-indent:0!important}"
        case .indented: "\(paragraphSelectors){text-indent:1.5em!important}"
        }
        let fontRule = preferences.fontFamily == .publisher ? "" :
            "html body .book-content,html body .book-content *{font-family:\(preferences.fontFamily.cssFamily)!important}"
        let bundledFontRules = preferences.fontFamily == .libron ? EPUBBundledFont.cssRules : ""
        // Publisher font sizes that were fixed are rewritten in rem, so the
        // root size makes headings and notes scale with the reader's choice.
        let typographyRule = "html{font-size:\(preferences.fontSize)px!important}html body .book-content{font-size:\(preferences.fontSize)px!important}\(textSelectors){font-size:\(preferences.fontSize)px!important;line-height:\(preferences.lineHeight)!important}html body .book-content,html body .book-content *{letter-spacing:\(preferences.characterSpacing)em!important;word-spacing:\(preferences.wordSpacing)em!important}"
        let pagination = preferences.mode == .paged
            ? "html{height:100%!important;width:100%!important;overflow-x:auto!important;overflow-y:hidden!important}body{height:100%!important;width:100vw!important;margin:0!important;padding:0!important;overflow:visible!important}.book-content{height:100vh!important;width:100vw!important;margin:0!important;padding:0 \(preferences.horizontalMargin)px!important;column-width:calc(100vw - \(preferences.horizontalMargin * 2)px)!important;column-gap:\(preferences.horizontalMargin * 2)px!important;column-fill:auto!important;overflow:visible!important}html::-webkit-scrollbar{display:none}"
            : "html,body{min-height:100%;overflow-x:hidden}.book-content{max-width:760px;margin:0 auto}"
        // Each column has its own left/right margin. Two column strides equal
        // one viewport, so a turn always advances the complete spread.
        let spreads = preferences.mode == .paged && preferences.twoPageLandscape && isTablet
            ? "@media(min-width:700px) and (orientation:landscape){.book-content{column-width:calc(50vw - \(preferences.horizontalMargin * 2)px)!important;column-count:2!important;--tsundoku-columns:2}}"
            : ""
        return """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: blob: tsundoku-resource:; font-src data: tsundoku-resource: tsundoku-font:; style-src 'unsafe-inline' tsundoku-resource:; media-src tsundoku-resource:; connect-src 'none'; frame-src 'none'">
        <style>
        \(bundledFontRules)
        *{box-sizing:border-box} html,body{margin:0;padding:0;background:\(colors.background)!important;color:\(colors.foreground)!important}
        body{font-family:\(preferences.fontFamily.cssFamily);font-size:\(preferences.fontSize)px;line-height:\(preferences.lineHeight);padding:0 \(preferences.horizontalMargin)px;letter-spacing:\(preferences.characterSpacing)em;word-spacing:\(preferences.wordSpacing)em;-webkit-text-size-adjust:none}
        a{color:\(colors.link)} img,svg,video{max-width:100%;height:auto} table{max-width:100%}
        \(fontRule)
        \(typographyRule)
        html body .book-content,html body .book-content *{-webkit-user-select:text!important;user-select:text!important;-webkit-touch-callout:default!important}
        \(alignmentRule)
        \(paragraphRule)
        #tsundoku-page-cue{position:fixed;inset:0;z-index:2147483647;pointer-events:none;opacity:0;box-shadow:inset 0 0 18px rgba(0,0,0,.12)}
        #tsundoku-page-cue.next{background:linear-gradient(to left,\(colors.pageEdge),transparent 2%),linear-gradient(to left,\(colors.pageCue),transparent 24%);animation:tsundoku-page-cue .34s ease-out}
        #tsundoku-page-cue.previous{background:linear-gradient(to right,\(colors.pageEdge),transparent 2%),linear-gradient(to right,\(colors.pageCue),transparent 24%);animation:tsundoku-page-cue .34s ease-out}
        @keyframes tsundoku-page-cue{0%{opacity:0}28%{opacity:.82}100%{opacity:0}}
        @media(prefers-reduced-motion:reduce){#tsundoku-page-cue.next,#tsundoku-page-cue.previous{animation-duration:.12s}}
        \(colors.overrides)
        \(pagination)
        \(spreads)
        .book-content{padding-top:var(--tsundoku-safe-top,0px)!important;padding-bottom:var(--tsundoku-safe-bottom,0px)!important}
        </style></head><body><main class="book-content">\(fragment)</main><div id="tsundoku-page-cue" aria-hidden="true"></div></body></html>
        """
    }
}

/// Many converted books style body text with classes (`<div class="tx">`)
/// and fixed sizes such as `font-size:small`, which the reader's text-size,
/// alignment and indent rules for paragraphs never reach. This finds the
/// class that carries most of the text, treats it and its same-size variants
/// as paragraphs, and rewrites other fixed sizes relative to that body size,
/// so headings keep their proportions as the reader changes text size.
enum EPUBTypographyNormalizer {
    struct Result: Equatable {
        let fragment: String
        let paragraphClasses: [String]
    }

    /// CSS absolute-size keywords, in CSS pixels.
    private static let keywordPixels: [String: Double] = [
        "xx-small": 9, "x-small": 10, "small": 13, "medium": 16,
        "large": 18, "x-large": 24, "xx-large": 32, "xxx-large": 48
    ]

    static func normalize(_ fragment: String) -> Result {
        let styleRanges = ranges(of: #"(?is)<style\b[^>]*>(.*?)</style\s*>"#, group: 1, in: fragment)
        guard !styleRanges.isEmpty else { return Result(fragment: fragment, paragraphClasses: []) }
        let css = styleRanges.map { String(fragment[$0]) }.joined(separator: "\n")
        let classSizes = fontSizes(byClassIn: css)
        let usage = classUsage(in: fragment)
        guard let body = usage.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              body.value >= 3,
              classSizes.keys.contains(body.key) || css.contains(".\(body.key)") else {
            return Result(fragment: fragment, paragraphClasses: [])
        }
        let bodySize = classSizes[body.key]
        let paragraphClasses = usage.keys
            .filter { $0 == body.key || (bodySize != nil && classSizes[$0] == bodySize) }
            .filter { $0.range(of: #"^[A-Za-z_-][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil }
            .sorted()
        let bodyPixels = bodySize.flatMap(pixels(for:)) ?? 16
        var rewritten = fragment
        for range in styleRanges.reversed() {
            let block = String(fragment[range])
            rewritten.replaceSubrange(range, with: rescaleFixedSizes(in: block, bodyPixels: bodyPixels))
        }
        return Result(fragment: rewritten, paragraphClasses: paragraphClasses)
    }

    /// Converts a fixed CSS size to pixels; relative units return nil.
    static func pixels(for value: String) -> Double? {
        let value = value.trimmingCharacters(in: .whitespaces).lowercased()
        if let keyword = keywordPixels[value] { return keyword }
        if value.hasSuffix("px"), let number = Double(value.dropLast(2)) { return number }
        if value.hasSuffix("pt"), let number = Double(value.dropLast(2)) { return number * 4 / 3 }
        return nil
    }

    private static func rescaleFixedSizes(in css: String, bodyPixels: Double) -> String {
        guard let expression = try? NSRegularExpression(
            pattern: #"(?i)font-size\s*:\s*([a-z-]+|[0-9.]+(?:px|pt))(\s*!important)?"#
        ) else { return css }
        var result = css
        let matches = expression.matches(in: css, range: NSRange(css.startIndex..<css.endIndex, in: css))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: css),
                  let valueRange = Range(match.range(at: 1), in: css),
                  let pixels = pixels(for: String(css[valueRange])) else { continue }
            let important = Range(match.range(at: 2), in: css).map { String(css[$0]) } ?? ""
            let rem = (pixels / bodyPixels * 10_000).rounded() / 10_000
            result.replaceSubrange(whole, with: "font-size:\(rem)rem\(important)")
        }
        return result
    }

    /// The declared font size of each single-class selector, such as
    /// `.book-content .tx` or `.book-content div.tx`. Later rules win.
    private static func fontSizes(byClassIn css: String) -> [String: String] {
        guard let rule = try? NSRegularExpression(pattern: #"([^{}]+)\{([^{}]*)\}"#),
              let selectorPattern = try? NSRegularExpression(
                  pattern: #"^\s*(?:\.book-content\s+)?(?:[a-z][a-z0-9]*)?\.([A-Za-z0-9_-]+)\s*$"#
              ),
              let sizePattern = try? NSRegularExpression(pattern: #"(?i)font-size\s*:\s*([^;!}]+)"#) else { return [:] }
        var sizes: [String: String] = [:]
        for match in rule.matches(in: css, range: NSRange(css.startIndex..<css.endIndex, in: css)) {
            guard let selectorRange = Range(match.range(at: 1), in: css),
                  let declarationRange = Range(match.range(at: 2), in: css) else { continue }
            let declarations = String(css[declarationRange])
            guard let size = sizePattern.firstMatch(
                in: declarations, range: NSRange(declarations.startIndex..<declarations.endIndex, in: declarations)
            ), let sizeRange = Range(size.range(at: 1), in: declarations) else { continue }
            let value = declarations[sizeRange].trimmingCharacters(in: .whitespaces).lowercased()
            for selector in css[selectorRange].split(separator: ",") {
                let selector = String(selector)
                guard let name = selectorPattern.firstMatch(
                    in: selector, range: NSRange(selector.startIndex..<selector.endIndex, in: selector)
                ), let nameRange = Range(name.range(at: 1), in: selector) else { continue }
                sizes[String(selector[nameRange])] = value
            }
        }
        return sizes
    }

    /// How many block text elements use each class.
    private static func classUsage(in html: String) -> [String: Int] {
        var usage: [String: Int] = [:]
        for range in ranges(of: #"(?i)<(?:div|p)\b[^>]*\bclass\s*=\s*["']([^"']*)["']"#, group: 1, in: html) {
            for name in html[range].split(whereSeparator: \.isWhitespace) {
                usage[String(name), default: 0] += 1
            }
        }
        return usage
    }

    private static func ranges(of pattern: String, group: Int, in text: String) -> [Range<String.Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
            .compactMap { Range($0.range(at: group), in: text) }
    }
}

struct EPUBPackageManifest: Codable, Hashable, Sendable {
    let bookID: String
    let contentRevision: String
    let spineCount: Int
    var tableOfContents: [EPUBTableOfContentsItem]
    var resourceFiles: [String: String]
    var completedSpineIndexes: Set<Int>
    var completedResourceURLs: Set<String>

    var isComplete: Bool {
        completedSpineIndexes.count == spineCount
            && Set(resourceFiles.keys).isSubset(of: completedResourceURLs)
    }
}

enum EPUBOfflinePackage {
    static func manifestURL(for book: BookKey) -> URL {
        DownloadPaths.book(book).appending(path: "epub-manifest.json")
    }

    static func spineURL(for book: BookKey, index: Int) -> URL {
        let directory = DownloadPaths.book(book).appending(path: "spine", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "\(index).html")
    }

    static func resourceURL(for book: BookKey, remoteURL: URL) -> URL {
        let directory = DownloadPaths.book(book).appending(path: "resources", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: EPUBDocumentBuilder.resourceFileName(for: remoteURL))
    }

    static func loadManifest(for book: BookKey) -> EPUBPackageManifest? {
        guard let data = try? Data(contentsOf: manifestURL(for: book)) else { return nil }
        return try? JSONDecoder().decode(EPUBPackageManifest.self, from: data)
    }

    static func saveManifest(_ manifest: EPUBPackageManifest, for book: BookKey) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(
            to: manifestURL(for: book),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
