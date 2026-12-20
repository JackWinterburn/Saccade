import CoreGraphics

/// Arranges a sentence around a word that stays where it is.
///
/// Ordinary wrapping would put the current word wherever it fell in the paragraph, and the eye would have to go and
/// find it. Here the word keeps its place on screen and the rest of the sentence fills in around it.
enum SentenceLayout {
    struct Spot: Hashable {
        var word: Int
        /// The word's left edge, measured from the focus letter.
        var x: CGFloat
        /// Lines down from the current word's line; negative is above.
        var line: Int
    }

    /// - Parameters:
    ///   - widths: every word's width.
    ///   - current: the word that stays put. `reach` is how far it extends either side of the focus letter's centre.
    ///   - width: the widest a line can be, centred on the focus letter.
    static func arrange(widths: [CGFloat], current: Int, reach: (left: CGFloat, right: CGFloat), space: CGFloat, width: CGFloat) -> [Spot] {
        guard widths.indices.contains(current) else { return [] }
        var spots = [Spot(word: current, x: -reach.left, line: 0)]

        var before = current - 1, left = -reach.left
        while before >= 0, left - space - widths[before] >= -width / 2 {
            left -= space + widths[before]
            spots.append(Spot(word: before, x: left, line: 0))
            before -= 1
        }
        var after = current + 1, right = reach.right
        while after < widths.count, right + space + widths[after] <= width / 2 {
            spots.append(Spot(word: after, x: right + space, line: 0))
            right += space + widths[after]
            after += 1
        }

        /// Takes words outward from the current line, one full line at a time, and centres each.
        func fill(from start: Int, step: Int) {
            var word = start, line = step
            while widths.indices.contains(word) {
                var taken = [word], total = widths[word]
                word += step
                while widths.indices.contains(word), total + space + widths[word] <= width {
                    total += space + widths[word]
                    taken.append(word)
                    word += step
                }
                var x = -total / 2
                for index in taken.sorted() {
                    spots.append(Spot(word: index, x: x, line: line))
                    x += widths[index] + space
                }
                line += step
            }
        }
        fill(from: before, step: -1)
        fill(from: after, step: 1)
        return spots.sorted { $0.word < $1.word }
    }
}
