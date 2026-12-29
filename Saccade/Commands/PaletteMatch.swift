import Foundation

/// How well something fits what's been typed in the command palette.
enum PaletteMatch {
    /// Higher is better, and nil means it doesn't fit. Every word typed has to be found somewhere, in any order.
    static func score(_ query: String, title: String, words: String = "") -> Int? {
        let query = fold(query), title = fold(title)
        let typed = query.split(separator: " ")
        guard !typed.isEmpty else { return 0 }
        if title == query { return 1000 }
        // Shorter names first among equals, as more of them has been typed.
        let brevity = max(0, 40 - title.count)
        if title.hasPrefix(query) { return 800 + brevity }
        let parts = split(title), others = split(fold(words))
        var total = 0
        for word in typed {
            if parts.contains(where: { $0.hasPrefix(word) }) { total += 600 }
            else if title.contains(word) { total += 400 }
            else if others.contains(where: { $0.hasPrefix(word) }) { total += 300 }
            else if typed.count == 1, word.count > 1, initials(word, of: parts) { total += 350 }
            else { return nil }
        }
        return total / typed.count + brevity
    }

    /// The words around a match, to show why a document was found.
    static func snippet(_ query: String, in text: String) -> String? {
        guard let found = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let start = text.index(found.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(found.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
        let words = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start > text.startIndex ? "…" : "") + words + (end < text.endIndex ? "…" : "")
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func split(_ text: String) -> [Substring] { text.split { !$0.isLetter && !$0.isNumber } }

    /// “nd” for “New document”.
    private static func initials(_ word: Substring, of parts: [Substring]) -> Bool { String(parts.compactMap(\.first)).hasPrefix(word) }
}
