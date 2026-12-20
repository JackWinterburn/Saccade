import PencilKit

/// Cuts pieces out of neat strokes.
///
/// PencilKit erases by masking, and its masks go wrong on perfectly straight lines: one side of a half-erased square
/// fades away along its length. So neat strokes are cut here instead, into shorter strokes with clean ends.
enum NeatCut {
    /// One touch of the eraser, in unscaled canvas points.
    struct Pass {
        var points: [CGPoint] = []
        var radius: CGFloat
    }

    /// The ink as it should be after the eraser has passed, given what PencilKit made of it.
    static func repaired(_ after: [PKStroke], before: [PKStroke], eraser: [Pass], newID: () -> Int64) -> [PKStroke] {
        guard !eraser.isEmpty else { return after }
        let masked = Set(after.filter { $0.mask != nil }.map(\.shapeID))
        guard !masked.isEmpty else { return after }
        var result = after
        for stroke in before where stroke.mask == nil && masked.contains(stroke.shapeID) && stroke.isNeat {
            guard let place = result.firstIndex(where: { $0.shapeID == stroke.shapeID }) else { continue }
            result.removeAll { $0.shapeID == stroke.shapeID }
            result.insert(contentsOf: pieces(of: stroke, eraser: eraser, newID: newID), at: min(place, result.count))
        }
        return result
    }

    static func pieces(of stroke: PKStroke, eraser: [Pass], newID: () -> Int64) -> [PKStroke] {
        let path = stroke.path
        // A dab without movement is a line of no length.
        let sides = eraser.flatMap { pass in zip(pass.points, pass.points.dropFirst() + pass.points.suffix(1)).map { (from: $0, to: $1, radius: pass.radius) } }
        func isKept(_ position: CGFloat) -> Bool {
            let point = path.interpolatedPoint(at: position).location.applying(stroke.transform)
            return !sides.contains { point.distance(toSegment: $0.from, $0.to) < $0.radius }
        }
        var ranges: [ClosedRange<CGFloat>] = [], start: CGFloat?
        let last = CGFloat(path.count - 1), steps = (path.count - 1) * 24
        for step in 0...steps {
            let position = last * CGFloat(step) / CGFloat(steps), kept = isKept(position)
            if kept, start == nil { start = position }
            if let from = start, !kept || step == steps {
                if position - from > 0.1 { ranges.append(from...position) }
                start = nil
            }
        }
        return ranges.map { range in
            // Three times over, so the spline reaches all the way to the cut.
            let first = path.interpolatedPoint(at: range.lowerBound), final = path.interpolatedPoint(at: range.upperBound)
            let between = path.enumerated().filter { CGFloat($0.offset) > range.lowerBound && CGFloat($0.offset) < range.upperBound }.map(\.element)
            let points = [first, first, first] + between + [final, final, final]
            let timed = points.enumerated().map { $1.neat(at: $0) }
            return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: timed, creationDate: Shape.date(newID())), transform: stroke.transform)
        }
    }
}

extension PKStroke {
    /// Made by the app and not by hand: a hand never keeps to the beat.
    var isNeat: Bool {
        path.count > 3 && path.enumerated().allSatisfy { abs($1.timeOffset - Double($0) * PKStrokePoint.neatStep) < 0.0005 }
    }
}

extension PKStrokePoint {
    static let neatStep = 0.008

    func neat(at index: Int, location: CGPoint? = nil) -> PKStrokePoint {
        PKStrokePoint(location: location ?? self.location, timeOffset: Double(index) * Self.neatStep, size: size, opacity: opacity, force: force,
                      azimuth: azimuth, altitude: altitude, secondaryScale: secondaryScale)
    }
}
