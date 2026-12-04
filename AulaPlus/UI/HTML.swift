import SwiftUI
import UIKit

enum HTML {
    private static let named: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "aelig": "æ", "oslash": "ø", "aring": "å", "AElig": "Æ", "Oslash": "Ø", "Aring": "Å",
        "ndash": "–", "mdash": "—", "hellip": "…", "laquo": "«", "raquo": "»", "bull": "•",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "euro": "€", "eacute": "é",
        "uuml": "ü", "ouml": "ö", "auml": "ä",
    ]
    private static let entity = try! NSRegularExpression(pattern: "&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});")

    /// Decodes named and numeric entities in one pass (so "&amp;lt;" stays "&lt;").
    static func decodeEntities(_ s: String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in entity.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let e = ns.substring(with: m.range(at: 1))
            var rep: String?
            if e.hasPrefix("#x") || e.hasPrefix("#X") {
                rep = UInt32(e.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else if e.hasPrefix("#") {
                rep = UInt32(e.dropFirst()).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else {
                rep = named[e]
            }
            out += rep ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// Fast tag strip for list previews.
    static func plainText(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"<(br|/p|/div|/li)[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\n\s*\n+"#, with: "\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor private static var cache: [String: AttributedString] = [:]

    /// Full HTML → AttributedString keeping bold, italic and links. Aula's colours
    /// and fonts are dropped so text follows Dynamic Type and dark mode.
    @MainActor
    static func attributed(_ html: String) -> AttributedString {
        if let hit = cache[html] { return hit }
        let wrapped = "<html><head><meta charset=\"utf-8\"></head><body>\(html)</body></html>"
        guard let data = wrapped.data(using: .utf8),
              let ns = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil)
        else { return AttributedString(plainText(html)) }

        let string = ns.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let offset = (ns.string as NSString).range(of: string).location
        var out = AttributedString(string)
        let full = NSRange(location: 0, length: ns.length)
        ns.enumerateAttributes(in: full) { attrs, nsRange, _ in
            let shifted = NSRange(location: nsRange.location - (offset == NSNotFound ? 0 : offset), length: nsRange.length)
            guard shifted.location >= 0,
                  shifted.location + shifted.length <= (string as NSString).length,
                  let range = Range(shifted, in: out) else { return }
            if let font = attrs[.font] as? UIFont {
                let t = font.fontDescriptor.symbolicTraits
                var intent: InlinePresentationIntent = []
                if t.contains(.traitBold) { intent.insert(.stronglyEmphasized) }
                if t.contains(.traitItalic) { intent.insert(.emphasized) }
                if !intent.isEmpty { out[range].inlinePresentationIntent = intent }
            }
            if let link = attrs[.link] as? URL { out[range].link = link }
            else if let link = attrs[.link] as? String, let url = URL(string: link) { out[range].link = url }
        }
        cache[html] = out
        return out
    }
}

/// Renders Aula HTML as native, selectable text with working links.
struct HTMLText: View {
    let html: String
    @State private var text: AttributedString?
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Group {
            if let text { Text(text) } else { Text(HTML.plainText(html)) }
        }
        // Danish text stays left-aligned in the Persian (right-to-left) app, and the other way round.
        .multilineTextAlignment((direction == .rightToLeft) == HTML.isRTL(html) ? .leading : .trailing)
        .textSelection(.enabled)
        .tint(Color.brand)
        .task(id: html) { text = HTML.attributed(html) }
    }
}

extension HTML {
    /// True when the first letter is from a right-to-left script (Persian, Arabic, Hebrew).
    static func isRTL(_ text: String) -> Bool {
        for u in text.unicodeScalars where u.properties.isAlphabetic {
            switch u.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
        return false
    }
}
