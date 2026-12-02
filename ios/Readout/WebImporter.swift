import Foundation

/// Downloads a web page and pulls out the readable article text.
enum WebImporter {
    struct Page {
        let title: String
        let text: String
        let url: URL
    }

    enum ImportError: LocalizedError {
        case badURL, noText, http(Int)
        var errorDescription: String? {
            switch self {
            case .badURL: return "That doesn't look like a web address."
            case .noText: return "Couldn't find any article text on that page."
            case .http(let code): return "The site answered with error \(code)."
            }
        }
    }

    static func looksLikeURL(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), !t.contains("\n"), t.contains(".") else { return false }
        return t.lowercased().hasPrefix("http") || t.lowercased().hasPrefix("www.")
    }

    static func fetch(_ input: String) async throws -> Page {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil else { throw ImportError.badURL }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw ImportError.http(http.statusCode)
        }
        let body = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let finalURL = response.url ?? url

        if let mime = response.mimeType, mime.hasPrefix("text/plain") {
            return Page(title: ReadoutDocument.makeTitle(from: body), text: body, url: finalURL)
        }
        let (title, text) = try extract(html: body)
        return Page(title: title ?? finalURL.host ?? "Web page", text: text, url: finalURL)
    }

    /// Simple "reader mode": prefer <article>/<main>, keep paragraphs, headings and
    /// longer list items, and drop scripts, menus, headers and footers.
    static func extract(html: String) throws -> (title: String?, text: String) {
        let title = firstMatch(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#, in: html)
            ?? firstMatch(#"<title[^>]*>(.*?)</title>"#, in: html)

        var doc = html
        doc = replace(#"<!--.*?-->"#, in: doc, with: " ")
        doc = replace(#"<(script|style|noscript|svg|nav|header|footer|aside|form|figure|button|iframe)\b[^>]*>.*?</\1>"#, in: doc, with: " ")

        let scope = largestMatch(#"<article\b[^>]*>(.*?)</article>"#, in: doc)
            ?? largestMatch(#"<main\b[^>]*>(.*?)</main>"#, in: doc)
            ?? firstMatch(#"<body\b[^>]*>(.*)</body>"#, in: doc)
            ?? doc

        var blocks: [String] = []
        let blockRegex = regex(#"<(p|h1|h2|h3|h4|li|blockquote|pre)\b[^>]*>(.*?)</\1>"#)
        let ns = scope as NSString
        for m in blockRegex.matches(in: scope, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range(at: 1)).lowercased()
            let text = clean(ns.substring(with: m.range(at: 2)))
            if text.isEmpty { continue }
            if tag == "li" && text.count < 40 { continue }   // skip menu-like list items
            blocks.append(text)
        }

        var text = blocks.joined(separator: "\n\n")
        if text.count < 200 {
            // No clear paragraphs: fall back to all visible text, broken at block tags.
            let withBreaks = replace(#"<(br|/p|/div|/h\d|/li|/tr)\b[^>]*>"#, in: scope, with: "\n\n")
            text = clean(withBreaks, keepNewlines: true)
        }
        guard text.count > 20 else { throw ImportError.noText }
        return (title.map { clean($0) }, text)
    }

    // MARK: Helpers

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are fixed strings in this file, so this can't fail at runtime.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    private static func replace(_ pattern: String, in s: String, with template: String) -> String {
        regex(pattern).stringByReplacingMatches(
            in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        let ns = s as NSString
        guard let m = regex(pattern).firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func largestMatch(_ pattern: String, in s: String) -> String? {
        let ns = s as NSString
        let best = regex(pattern)
            .matches(in: s, range: NSRange(location: 0, length: ns.length))
            .max { $0.range(at: 1).length < $1.range(at: 1).length }
        guard let m = best, m.range(at: 1).length > 500 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Strips tags, decodes entities and tidies whitespace.
    static func clean(_ html: String, keepNewlines: Bool = false) -> String {
        var s = replace(#"<[^>]+>"#, in: html, with: " ")
        s = decodeEntities(s)
        if keepNewlines {
            let paras = s.components(separatedBy: "\n\n")
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .filter { !$0.isEmpty }
            return paras.joined(separator: "\n\n")
        }
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "copy": "©", "reg": "®",
        "trade": "™", "deg": "°", "middot": "·", "bull": "•", "times": "×", "eacute": "é",
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let re = regex(#"&(#x[0-9a-f]+|#[0-9]+|[a-z]+);"#)
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let code = ns.substring(with: m.range(at: 1))
            var replacement: String?
            if code.hasPrefix("#x") || code.hasPrefix("#X") {
                if let v = UInt32(code.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(u) }
            } else if code.hasPrefix("#") {
                if let v = UInt32(code.dropFirst()), let u = Unicode.Scalar(v) { replacement = String(u) }
            } else {
                replacement = namedEntities[code.lowercased()]
            }
            out += replacement ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
