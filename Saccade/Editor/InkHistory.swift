import PencilKit

/// PencilKit keeps its own undo steps, but they stop working the moment an app puts ink on the canvas itself, as
/// shapes do. So the canvas hides the undo manager from PencilKit, and every change is recorded here instead.
final class InkCanvas: PKCanvasView {
    override var undoManager: UndoManager? { nil }

    /// Only the part that shows. In a document the canvas goes on below its box, where VoiceOver would find it over the words.
    override var accessibilityFrame: CGRect {
        get {
            guard let superview else { return super.accessibilityFrame }
            return UIAccessibility.convertToScreenCoordinates(bounds.intersection(convert(superview.bounds, from: superview)), in: self)
        }
        set { super.accessibilityFrame = newValue }
    }

    /// Returns whether it did something. Otherwise VoiceOver sends a tap, which the pen takes for a dot.
    var onActivate: (() -> Bool)?
    override func accessibilityActivate() -> Bool { onActivate?() ?? super.accessibilityActivate() }
}

extension PKStroke {
    /// Changes whenever the stroke does: erased in part, moved or recoloured.
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(path.creationDate)
        hasher.combine(path.count)
        let box = renderBounds
        [box.minX, box.minY, box.width, box.height].forEach { hasher.combine(($0 * 10).rounded()) }
        hasher.combine(ink.color.hex)
        for range in maskedPathRanges {
            hasher.combine(range.lowerBound)
            hasher.combine(range.upperBound)
        }
        return hasher.finalize()
    }
}

/// One change to the ink: the run of strokes that differs, before and after.
struct InkChange {
    let start: Int
    let old: [PKStroke]
    let new: [PKStroke]

    /// Strokes with their signatures, which take time to work out, so they're kept from one change to the next.
    struct Strokes {
        let strokes: [PKStroke], signatures: [Int]
        init(_ strokes: [PKStroke]) { (self.strokes, signatures) = (strokes, strokes.map(\.signature)) }
    }

    init(start: Int, old: [PKStroke], new: [PKStroke]) { (self.start, self.old, self.new) = (start, old, new) }

    init?(from old: [PKStroke], to new: [PKStroke]) { self.init(from: Strokes(old), to: Strokes(new)) }

    init?(from before: Strokes, to after: Strokes) {
        let (old, a) = (before.strokes, before.signatures), (new, b) = (after.strokes, after.signatures)
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var end = 0
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        self.start = start
        self.old = Array(old[start..<(old.count - end)])
        self.new = Array(new[start..<(new.count - end)])
        if self.old.isEmpty, self.new.isEmpty { return nil }
    }

    /// Goes by which strokes they are and not by position alone, as ink from another device may have arrived since.
    func undone(in strokes: [PKStroke]) -> [PKStroke] {
        let gone = Set(new.map(\.signature))
        var result = strokes.filter { !gone.contains($0.signature) }
        result.insert(contentsOf: old, at: min(start, result.count))
        return result
    }
}
