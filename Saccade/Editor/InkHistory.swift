import PencilKit

/// PencilKit keeps its own undo steps, but they stop working the moment an app puts ink on the canvas itself, as
/// shapes do. So the canvas hides the undo manager from PencilKit, and every change is recorded here instead.
final class InkCanvas: PKCanvasView {
    override var undoManager: UndoManager? { nil }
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

    init?(from old: [PKStroke], to new: [PKStroke]) {
        let a = old.map(\.signature), b = new.map(\.signature)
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
    /// `steadied` holds what strokes became, by the signature they had when this was recorded.
    func undone(in strokes: [PKStroke], steadied: [Int: PKStroke] = [:]) -> [PKStroke] {
        let gone = Set(new.map(\.signature) + new.compactMap { steadied[$0.signature]?.signature })
        var result = strokes.filter { !gone.contains($0.signature) }
        result.insert(contentsOf: old.map { steadied[$0.signature] ?? $0 }, at: min(start, result.count))
        return result
    }
}
