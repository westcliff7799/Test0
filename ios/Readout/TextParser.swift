import Foundation
import NaturalLanguage

/// Splits text into paragraphs, and paragraphs into sentences.
enum TextParser {
    static let maxChunk = 280

    static func paragraphs(from text: String, split: ParagraphSplit) -> [[String]] {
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

        return paras.map(sentences(in:)).filter { !$0.isEmpty }
    }

    static func sentences(in paragraph: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = paragraph
        var result: [String] = []
        tokenizer.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { range, _ in
            let s = paragraph[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result.append(contentsOf: chunk(s)) }
            return true
        }
        if result.isEmpty {
            let s = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result = chunk(s) }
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
