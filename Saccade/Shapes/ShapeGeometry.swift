import CoreGraphics
import Foundation

/// A neat shape, as the few points that define it.
struct ShapeGeometry: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Two ends. An arrow's head is at the second.
        case line, arrow, doubleArrow
        /// Two ends with a point halfway along between them.
        case curve
        /// The centre, then the ends of both radii.
        case ellipse
        /// Four corners that stay square to each other.
        case rectangle
        /// Any corners, each free to move.
        case polygon
        /// Corners evenly spaced around a centre, as in a hexagon.
        case regular
        /// The same, with every other corner pulled in.
        case star
    }

    var kind: Kind
    var points: [CGPoint]

    var isOpen: Bool { [.line, .arrow, .doubleArrow, .curve].contains(kind) }

    var name: String {
        switch kind {
        case .line: return "Line"
        case .arrow, .doubleArrow: return "Arrow"
        case .curve: return "Curve"
        case .ellipse: return abs(points[0].distance(to: points[1]) - points[0].distance(to: points[2])) < 0.5 ? "Circle" : "Oval"
        case .rectangle: return abs(points[0].distance(to: points[1]) - points[1].distance(to: points[2])) < 0.5 ? "Square" : "Rectangle"
        case .star: return "Star"
        case .polygon, .regular:
            return [3: "Triangle", 4: "Quadrilateral", 5: "Pentagon", 6: "Hexagon"][points.count] ?? "Polygon"
        }
    }

    // MARK: Points that matter

    var center: CGPoint { kind == .ellipse ? points[0] : points.reduce(.zero, +) / CGFloat(points.count) }

    /// Where the shape can be taken hold of to change it.
    var handles: [CGPoint] {
        if kind == .star { return stride(from: 0, to: points.count, by: 2).map { points[$0] } }
        guard kind == .ellipse else { return points }
        let (c, u, v) = (points[0], points[1] - points[0], points[2] - points[0])
        return [c + u, c + v, c - u, c - v]
    }

    /// The corners and ends, which meet other shapes first.
    var tips: [CGPoint] { kind == .curve ? [points[0], points[2]] : handles }

    /// Where other shapes can be attached: corners and ends, then the middles of sides, then the centre.
    var anchors: [CGPoint] {
        switch kind {
        case .line, .arrow, .doubleArrow: points + [points[0].middle(points[1])]
        case .curve: [points[0], points[2], points[1]]
        case .ellipse: handles + [center]
        case .star: tips + [center]
        case .polygon: points + sideMiddles
        case .rectangle, .regular: points + sideMiddles + [center]
        }
    }

    private var sideMiddles: [CGPoint] { points.indices.map { points[$0].middle(points[($0 + 1) % points.count]) } }

    // MARK: Changing it

    func mapped(_ change: (CGPoint) -> CGPoint) -> ShapeGeometry { ShapeGeometry(kind: kind, points: points.map(change)) }
    func moved(by shift: CGPoint) -> ShapeGeometry { mapped { $0 + shift } }
    func applying(_ transform: CGAffineTransform) -> ShapeGeometry { mapped { $0.applying(transform) } }

    func scaled(_ factor: CGFloat, about pivot: CGPoint) -> ShapeGeometry { mapped { pivot + ($0 - pivot) * factor } }

    /// Moves one handle, changing the rest only as much as it takes to stay the same kind of shape. What's opposite
    /// stays put. A handle that has to meet another shape goes there exactly, even if that leaves a square not quite
    /// square or tilts an oval a little.
    func moving(handle index: Int, to target: CGPoint, exactly: Bool = false) -> ShapeGeometry {
        var result = self
        switch kind {
        case .line, .arrow, .doubleArrow, .polygon, .curve:
            result.points[index] = target
        case .ellipse:
            let pinned = handles[(index + 2) % 4], across = points[2 - index % 2] - points[0], axis = handles[index] - pinned, pull = target - pinned
            var length = max(pull.dot(axis.unit), Self.smallest), turn: CGFloat = 0
            let angle = atan2(axis.cross(pull), axis.dot(pull))
            if exactly, abs(angle) < .pi / 6 {
                (length, turn) = (pull.length, angle)
            } else if abs(length / 2 / max(across.length, 1) - 1) < 0.06 {
                length = across.length * 2
            }
            let half = axis.unit.applying(CGAffineTransform(rotationAngle: turn)) * (length / 2)
            result.points[0] = pinned + half
            result.points[1 + index % 2] = pinned + half + half * (index < 2 ? 1 : -1)
            result.points[2 - index % 2] = pinned + half + across.applying(CGAffineTransform(rotationAngle: turn))
        case .rectangle:
            let pinned = points[(index + 2) % 4]
            let a = (points[(index + 1) % 4] - pinned).unit, b = (points[(index + 3) % 4] - pinned).unit
            var across = max((target - pinned).dot(a), Self.smallest), down = max((target - pinned).dot(b), Self.smallest)
            if !exactly, abs(across / down - 1) < 0.06 { (across, down) = ((across + down) / 2, (across + down) / 2) }
            result.points[(index + 1) % 4] = pinned + a * across
            result.points[(index + 3) % 4] = pinned + b * down
            result.points[index] = pinned + a * across + b * down
        case .regular, .star:
            let c = center, from = handles[index] - c
            var to = target - c
            if to.length < Self.smallest { to = from.unit * Self.smallest }
            let turn = CGAffineTransform(rotationAngle: to.angle - from.angle).scaledBy(x: to.length / from.length, y: to.length / from.length)
            result = mapped { c + ($0 - c).applying(turn) }
        }
        return result
    }

    private static let smallest: CGFloat = 4

    // MARK: Drawing it

    /// The outline as one continuous line. Arrowheads are drawn by going back over the tip.
    func outline(lineWidth: CGFloat) -> [CGPoint] {
        func barbs(_ tip: CGPoint, from tail: CGPoint) -> (CGPoint, CGPoint) {
            let length = tip.distance(to: tail), head = min(max(lineWidth * 4, 12), length * 0.4)
            let back = (tail - tip).unit * head
            return (tip + back.applying(.init(rotationAngle: 0.5)), tip + back.applying(.init(rotationAngle: -0.5)))
        }
        switch kind {
        case .line: return points
        case .arrow:
            let (a, b) = barbs(points[1], from: points[0])
            return [points[0], points[1], a, points[1], b]
        case .doubleArrow:
            let (a, b) = barbs(points[1], from: points[0]), (c, d) = barbs(points[0], from: points[1])
            return [c, points[0], d, points[0], points[1], a, points[1], b]
        case .curve:
            return (0...32).map { curvePoint(CGFloat($0) / 32) }
        case .ellipse:
            let (c, u, v) = (points[0], points[1] - points[0], points[2] - points[0])
            return (0...72).map { let t = CGFloat($0) / 72 * 2 * .pi; return c + u * cos(t) + v * sin(t) }
        case .rectangle, .polygon, .regular, .star:
            return points + [points[0]]
        }
    }

    /// A parabola through both ends and the middle point.
    private func curvePoint(_ t: CGFloat) -> CGPoint {
        let control = points[1] * 2 - (points[0] + points[2]) / 2
        return points[0] * ((1 - t) * (1 - t)) + control * (2 * t * (1 - t)) + points[2] * (t * t)
    }

    /// Control points for a uniform cubic B-spline, which is what a PencilKit path is. Such a curve cuts corners
    /// unless the corner is given three times over.
    func spline(lineWidth: CGFloat) -> [CGPoint] {
        let line = outline(lineWidth: lineWidth)
        if kind == .ellipse || kind == .curve {
            // A spline passes just inside a ring of points; push them out by as much as it falls short.
            let bent = line.indices.map { index -> CGPoint in
                let isEnd = index == 0 || index == line.count - 1
                if isEnd, kind == .curve { return line[index] }
                let before = index == 0 ? line[line.count - 2] : line[index - 1], after = index == line.count - 1 ? line[1] : line[index + 1]
                return line[index] - (before + after - line[index] * 2) / 6
            }
            guard kind == .ellipse else { return Array(repeating: bent[0], count: 2) + bent + Array(repeating: bent[bent.count - 1], count: 2) }
            return [bent[bent.count - 2]] + bent + [bent[1]]
        }
        var result: [CGPoint] = []
        for (index, corner) in line.enumerated() {
            result += Array(repeating: corner, count: 3)
            guard index + 1 < line.count else { break }
            // Enough in between for the eraser to take out part of a side.
            let next = line[index + 1], steps = Int(corner.distance(to: next) / 12)
            if steps > 1 { result += (1..<steps).map { corner + (next - corner) * (CGFloat($0) / CGFloat(steps)) } }
        }
        return result
    }

    func distance(to point: CGPoint) -> CGFloat {
        let line = outline(lineWidth: 1)
        return zip(line, line.dropFirst()).map { point.distance(toSegment: $0, $1) }.min() ?? .infinity
    }

    var bounds: CGRect { outline(lineWidth: 1).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }
}

// MARK: - Points

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: a.x * s, y: a.y * s) }
    static func / (a: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: a.x / s, y: a.y / s) }

    var length: CGFloat { hypot(x, y) }
    var angle: CGFloat { atan2(y, x) }
    var unit: CGPoint { length > 0 ? self / length : CGPoint(x: 1, y: 0) }
    func dot(_ b: CGPoint) -> CGFloat { x * b.x + y * b.y }
    func cross(_ b: CGPoint) -> CGFloat { x * b.y - y * b.x }
    func distance(to b: CGPoint) -> CGFloat { hypot(x - b.x, y - b.y) }
    func middle(_ b: CGPoint) -> CGPoint { CGPoint(x: (x + b.x) / 2, y: (y + b.y) / 2) }
    func rotated(_ angle: CGFloat, about pivot: CGPoint) -> CGPoint { pivot + (self - pivot).applying(CGAffineTransform(rotationAngle: angle)) }

    func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let side = b - a, squared = side.dot(side)
        guard squared > 0 else { return distance(to: a) }
        return distance(to: a + side * min(max((self - a).dot(side) / squared, 0), 1))
    }
}
