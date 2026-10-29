import Foundation
import libxml2

/// Converts provider descriptions at display time, including descriptions already in the cache.
/// libxml's HTML parser tolerates fragments and decodes entities without executing HTML or
/// fetching the resources referenced by links, images, styles, or document declarations.
enum CatalogDescription {
    static func plainText(_ source: String) -> String {
        let hasMarkup = source.range(of: #"<\s*(?:/?[a-zA-Z][a-zA-Z0-9:-]*(?:\s[^<>]*|\s*/?)>|!--)"#,
                                     options: .regularExpression) != nil
        guard hasMarkup || source.contains("&") else {
            return source.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Plain prose can still contain entities. Escape its literal comparisons before
        // parsing so libxml cannot interpret text such as "2 < 3 & 4 > 1" as a tag.
        let html = hasMarkup ? source : source
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let bytes = Array(html.utf8)
        guard bytes.count < Int(Int32.max) else { return source }
        let options = HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue
            | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_NONET.rawValue
        let document = bytes.withUnsafeBytes { buffer in
            htmlReadMemory(buffer.baseAddress?.assumingMemoryBound(to: CChar.self),
                           Int32(buffer.count), nil, "UTF-8", Int32(options))
        }
        guard let document else { return source }
        defer { xmlFreeDoc(document) }

        var output = ""
        var pendingBreaks = 0
        var pendingSpace = false
        let blocks: Set<String> = ["address", "article", "aside", "blockquote", "div", "dl", "dt", "dd",
                                   "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2",
                                   "h3", "h4", "h5", "h6", "header", "hr", "li", "main", "nav",
                                   "ol", "p", "pre", "section", "table", "tr", "ul"]
        let hidden: Set<String> = ["head", "script", "style", "noscript", "template", "iframe", "object"]

        func appendText(_ text: String) {
            guard hasMarkup else { output += text; return }
            for character in text {
                if character.isWhitespace {
                    pendingSpace = true
                } else {
                    if !output.isEmpty {
                        if pendingBreaks > 0 { output += String(repeating: "\n", count: pendingBreaks) }
                        else if pendingSpace { output += " " }
                    }
                    pendingBreaks = 0
                    pendingSpace = false
                    output.append(character)
                }
            }
        }

        func visit(_ first: xmlNodePtr?) {
            var current = first
            while let node = current {
                defer { current = node.pointee.next }
                switch node.pointee.type {
                case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
                    if let content = node.pointee.content { appendText(String(cString: content)) }
                case XML_ELEMENT_NODE:
                    let name = String(cString: node.pointee.name).lowercased()
                    guard !hidden.contains(name) else { continue }
                    if name == "br" { pendingBreaks = min(2, pendingBreaks + 1) }
                    else if blocks.contains(name) { pendingBreaks = 2 }
                    else if name == "td" || name == "th" { pendingSpace = true }
                    visit(node.pointee.children)
                    if blocks.contains(name) { pendingBreaks = 2 }
                default:
                    break
                }
            }
        }
        visit(xmlDocGetRootElement(document))
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
