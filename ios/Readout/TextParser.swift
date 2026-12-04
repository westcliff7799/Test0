import Foundation
import NaturalLanguage

/// Splits text into paragraphs, and paragraphs into sentences.
enum TextParser {
    static let maxChunk = 280

    static func paragraphs(from text: String, split: ParagraphSplit, maxChunk: Int = maxChunk) -> [[String]] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var paras: [String] = []
        var current: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !current.isEmpty {
                    paras.append(current.joined(separator: " "))
                    current = []
                }
            } else if split == .everyLine {
                paras.append(trimmed)
            } else {
                current.append(trimmed)
            }
        }
        if !current.isEmpty { paras.append(current.joined(separator: " ")) }

        return paras.map { sentences(in: $0, max: maxChunk) }.filter { !$0.isEmpty }
    }

    static func sentences(in paragraph: String, max: Int = maxChunk) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = paragraph
        var result: [String] = []
        tokenizer.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { range, _ in
            let s = paragraph[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result.append(contentsOf: chunk(s, max: max)) }
            return true
        }
        if result.isEmpty {
            let s = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result = chunk(s, max: max) }
        }
        return result
    }

    /// Breaks very long sentences at a comma/semicolon (or a space) so each spoken
    /// piece stays short enough to rewind through sensibly.
    static func chunk(_ s: String, max: Int = maxChunk) -> [String] {
        guard s.count > max else { return [s] }
        var parts: [String] = []
        var rest = Substring(s)
        while rest.count > max {
            let window = rest.prefix(max)
            let minIndex = window.index(window.startIndex, offsetBy: max * 2 / 5)
            var cut = window.endIndex
            if let r = window.lastIndex(where: { ";:,—–)".contains($0) }), r >= minIndex {
                cut = window.index(after: r)
            } else if let r = window.lastIndex(of: " "), r >= minIndex {
                cut = window.index(after: r)
            }
            let piece = rest[rest.startIndex..<cut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { parts.append(piece) }
            rest = rest[cut...]
        }
        let tail = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }
}

/// Spells out brackets, quotes and dashes so they're read aloud.
enum Punctuation {
    /// Returns the text to speak and, for each UTF-16 unit of it (plus one for the end),
    /// the matching offset in `text`, so spoken positions map back to the original.
    static func spokenForm(_ text: String) -> (text: String, map: [Int]) {
        let src = Array(text.utf16)
        var out: [UInt16] = [], map: [Int] = []
        var inDoubleQuote = false
        func isAlnum(_ i: Int) -> Bool {
            guard src.indices.contains(i), let s = Unicode.Scalar(src[i]) else { return false }
            return CharacterSet.alphanumerics.contains(s)
        }
        for (i, u) in src.enumerated() {
            let word: String?
            switch u {
            case 0x28: word = "open parenthesis"
            case 0x29: word = "close parenthesis"
            case 0x5B: word = "open bracket"
            case 0x5D: word = "close bracket"
            case 0x7B: word = "open brace"
            case 0x7D: word = "close brace"
            case 0x201C: word = "quote"; inDoubleQuote = true
            case 0x201D: word = "end quote"; inDoubleQuote = false
            case 0x22: word = inDoubleQuote ? "end quote" : "quote"; inDoubleQuote.toggle()
            case 0x27, 0x2018, 0x2019:
                // shortcut: a letter on both sides is an apostrophe (don't, it's); "students'" reads as "end quote".
                if isAlnum(i - 1) && isAlnum(i + 1) { word = nil }
                else { word = isAlnum(i - 1) ? "end quote" : "quote" }
            case 0x2013, 0x2014: word = "dash"
            default: word = nil
            }
            if let word {
                let units = Array(" \(word) ".utf16)
                out += units
                map += Array(repeating: i, count: units.count)
            } else {
                out.append(u)
                map.append(i)
            }
        }
        map.append(src.count)
        return (String(decoding: out, as: UTF16.self), map)
    }
}
