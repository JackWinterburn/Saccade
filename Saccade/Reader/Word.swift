import CoreGraphics
import Foundation

/// One word as the speed reader shows it, with where it sits on the page.
struct Word: Hashable, Sendable {
    var text: String
    /// Page points, origin top left. Two rectangles when the word was hyphenated across lines.
    var rects: [CGRect]
    var startsSentence = false
    var endsParagraph = false
    /// Running heads, footers and page numbers: selectable on the page, skipped when reading.
    var isFurniture = false

    var rect: CGRect { rects[0] }
}

struct PageText: Sendable {
    var words: [Word] = []
    var isScanned = false

    func sentence(around index: Int) -> ClosedRange<Int>? {
        guard words.indices.contains(index) else { return nil }
        var start = index
        while start > 0, !words[start].startsSentence, !words[start - 1].isFurniture { start -= 1 }
        var end = index
        while end + 1 < words.count, !words[end + 1].startsSentence, !words[end + 1].isFurniture { end += 1 }
        return start...end
    }

    func text(_ range: ClosedRange<Int>) -> String { words[range].map(\.text).joined(separator: " ") }

    /// One rectangle per line for a run of words.
    func lineRects(_ range: ClosedRange<Int>) -> [CGRect] {
        var lines: [CGRect] = []
        for rect in words[range].flatMap(\.rects) {
            if let last = lines.last, abs(last.midY - rect.midY) < min(last.height, rect.height) * 0.6,
               rect.minX >= last.minX, rect.minX - last.maxX < last.height * 3 {
                lines[lines.count - 1] = last.union(rect)
            } else {
                lines.append(rect)
            }
        }
        return lines
    }

    /// The word at a point, or the closest one within `reach`.
    func word(near point: CGPoint, reach: CGFloat) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, word) in words.enumerated() {
            for rect in word.rects {
                let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
                let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
                let distance = hypot(dx, dy * 2) // prefer words on the same line
                if distance <= reach, distance < best?.distance ?? .infinity { best = (index, distance) }
            }
        }
        return best?.index
    }
}

/// How long each word stays up, and which letter the eye should rest on.
enum Pacing {
    static let wpmRange = 100...1000

    /// Relative time a word needs: long words and the ends of clauses, sentences and paragraphs get more.
    static func weight(_ word: Word) -> Double {
        let length = word.text.count
        var weight = 1 + min(0.6, 0.05 * Double(max(0, length - 6)))
        let tail = word.text.reversed().first { !"\"'”’)]»".contains($0) }
        switch tail {
        case ".", "!", "?", "…": weight += 1.1
        case ",", ";", ":", "—", "–": weight += 0.5
        default: break
        }
        if word.endsParagraph { weight += 0.6 }
        if word.text.contains(where: \.isNumber) { weight += 0.3 }
        return weight
    }

    /// Average weight on a page. Dividing by it keeps the real pace at the chosen words per minute.
    static func averageWeight(_ words: [Word]) -> Double {
        let read = words.filter { !$0.isFurniture }
        guard !read.isEmpty else { return 1 }
        return read.reduce(0) { $0 + weight($1) } / Double(read.count)
    }

    static func seconds(_ word: Word, wpm: Int, average: Double) -> Double {
        60 / Double(wpm) * weight(word) / average
    }

    /// Splits a word at its recognition point, a little left of centre, ignoring leading punctuation.
    static func split(_ text: String) -> (before: String, focus: String, after: String) {
        let characters = Array(text)
        guard !characters.isEmpty else { return ("", "", "") }
        let isCore: (Character) -> Bool = { $0.isLetter || $0.isNumber }
        let first = characters.firstIndex(where: isCore) ?? 0
        let last = characters.lastIndex(where: isCore) ?? characters.count - 1
        let offset: Int
        switch last - first + 1 {
        case ...1: offset = 0
        case 2...5: offset = 1
        case 6...9: offset = 2
        case 10...13: offset = 3
        default: offset = 4
        }
        let focus = min(first + offset, characters.count - 1)
        return (String(characters[..<focus]), String(characters[focus]), String(characters[(focus + 1)...]))
    }
}
