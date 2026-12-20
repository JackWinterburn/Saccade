import CoreGraphics

/// Works out which shape a rough stroke was meant to be.
///
/// It would rather find nothing than find the wrong thing: handwriting often pauses with the pen down, and a word that
/// turns into a hexagon is worse than a shape that has to be drawn again.
enum ShapeRecognizer {
    /// - Parameter stroke: points along the stroke, in order.
    static func recognize(_ stroke: [CGPoint]) -> ShapeGeometry? {
        let points = resampled(steadied(stroke), count: 128)
        guard points.count == 128 else { return nil }
        if let arrow = arrow(points) { return arrow }
        if let star = starInOneLine(points) { return star }
        if let loop = closed(points) { return loopShape(loop) }
        return openShape(points)
    }

    /// The two barbs of an arrowhead drawn on their own, like a V. Returns the point of it.
    static func arrowhead(_ stroke: [CGPoint]) -> CGPoint? {
        let points = resampled(steadied(stroke), count: 64)
        guard points.count == 64, let first = points.first, let last = points.last else { return nil }
        let corners = simplified(points, tolerance: first.distance(to: last) * 0.14)
        guard corners.count == 3 else { return nil }
        let a = corners[0] - corners[1], b = corners[2] - corners[1]
        return (0.35...2.3).contains(angle(a, b)) && (0.45...2.2).contains(a.length / b.length) ? corners[1] : nil
    }

    // MARK: Open shapes

    private static func openShape(_ points: [CGPoint]) -> ShapeGeometry? {
        let a = points[0], b = points[points.count - 1], chord = a.distance(to: b), length = length(points)
        guard chord > length * 0.5 else { return nil }
        let side = (b - a).unit
        let offsets = points.map { ($0 - a).cross(side) }
        if offsets.map(abs).max()! < chord * 0.075, length < chord * 1.12 { return levelled(ShapeGeometry(kind: .line, points: [a, b])) }

        // The bend of the parabola through both ends that passes closest to the stroke.
        var top = CGPoint.zero, bottom: CGFloat = 0
        for (index, point) in points.enumerated() {
            let t = CGFloat(index) / CGFloat(points.count - 1), weight = 2 * t * (1 - t)
            top = top + (point - a * ((1 - t) * (1 - t)) - b * (t * t)) * weight
            bottom += weight * weight
        }
        let control = top / bottom, curve = ShapeGeometry(kind: .curve, points: [a, (a + b) / 4 + control / 2, b])
        let error = averageDistance(points, to: curve.outline(lineWidth: 1))
        // The same length as well as the same place, or it doubled back on itself.
        return error < length * 0.022 && length < Self.length(curve.outline(lineWidth: 1)) * 1.08 ? curve : nil
    }

    /// Shaft, then a head that doubles back either side of the tip without lifting.
    private static func arrow(_ points: [CGPoint]) -> ShapeGeometry? {
        let tail = points[0], total = length(points)
        // The pen may come back to the tip between barbs, so take the first time it got there.
        let start = (points[12] - tail).unit, reached = points.map { ($0 - tail).dot(start) }, farthest = reached.max()!
        guard farthest > 0, var tip = reached.firstIndex(where: { $0 > farthest * 0.96 }) else { return nil }
        while tip + 1 < points.count, reached[tip + 1] > reached[tip] { tip += 1 }
        let shaft = points[tip] - tail, along = shaft.unit, rest = points[tip...].map { $0 - points[tip] }
        guard shaft.length > total * 0.4, rest.count > 10, length(Array(points[...tip])) < shaft.length * 1.12,
              points[...tip].allSatisfy({ abs(($0 - tail).cross(along)) < shaft.length * 0.09 }) else { return nil }
        let across = rest.map { $0.cross(along) }, back = rest.map { -$0.dot(along) }
        let left = across.max()!, right = -across.min()!
        // Both barbs, about even, neither longer than the shaft could carry.
        guard left > shaft.length * 0.03, right > shaft.length * 0.03, (0.3...3.3).contains(left / right),
              back.max()! < shaft.length * 0.6, max(left, right) < shaft.length * 0.5, back.max()! > max(left, right) * 0.35 else { return nil }
        return levelled(ShapeGeometry(kind: .arrow, points: [tail, points[tip]]))
    }

    // MARK: Closed shapes

    /// The stroke as a loop, if its ends meet or nearly do. Trims ends that cross or run past each other.
    private static func joined(_ points: [CGPoint]) -> [CGPoint]? {
        let length = length(points), reach = points.count / 6
        var best = (from: 0, to: points.count - 1, cost: CGFloat.infinity)
        for from in 0..<reach {
            for to in (points.count - reach)..<points.count {
                let trimmed = CGFloat(from + points.count - 1 - to) / CGFloat(points.count) * length
                let cost = points[from].distance(to: points[to]) + trimmed * 0.15
                if cost < best.cost { best = (from, to, cost) }
            }
        }
        guard points[best.from].distance(to: points[best.to]) < length * 0.13 else { return nil }
        let loop = resampled(Array(points[best.from...best.to]) + [points[best.from]], count: 129)
        return loop.count == 129 ? Array(loop.dropLast()) : nil
    }

    private static func closed(_ points: [CGPoint]) -> [CGPoint]? {
        // One turn around, not a scribble or a figure of eight.
        guard let loop = joined(points), abs(abs(turns(loop)) - 1) < 0.3 else { return nil }
        let box = bounds(loop)
        return min(box.width, box.height) > max(box.width, box.height) * 0.08 ? loop : nil
    }

    private static func loopShape(_ loop: [CGPoint]) -> ShapeGeometry? {
        let box = bounds(loop), scale = hypot(box.width, box.height)
        let round = ellipse(loop), roundness = averageDistance(loop, to: round.outline(lineWidth: 1)) / scale
        let corners = cornerCandidates(loop, scale: scale)
        var fits: [(corners: [CGPoint], error: CGFloat)] = []
        for count in 3...6 {
            guard let polygon = reduced(corners, to: count).flatMap({ straightened($0, along: loop) }) else { continue }
            fits.append((polygon, averageDistance(loop, to: polygon + [polygon[0]]) / scale))
        }
        if let star = star(corners) { return star }
        let least = fits.map(\.error).min() ?? .infinity
        // The fewest corners that explain the stroke nearly as well as any.
        let polygon = fits.first { $0.error < 0.012 || $0.error < least * 1.35 }
        if let polygon, polygon.error < 0.03, polygon.error < roundness * 0.9,
           polygon.corners.count < 5 || sharpness(polygon.corners, on: loop) > 0.76 { return tidied(polygon.corners) }
        return roundness < 0.032 ? tidied(round) : nil
    }

    /// An ellipse with the same centre, spread and tilt as the loop.
    private static func ellipse(_ loop: [CGPoint]) -> ShapeGeometry {
        // Weigh by area rather than along the line, so an uneven hand doesn't pull the centre.
        var area: CGFloat = 0, center = CGPoint.zero
        for (a, b) in edges(loop) {
            area += a.cross(b) / 2
            center = center + (a + b) * (a.cross(b) / 6)
        }
        center = center / area
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for (p, q) in edges(loop) {
            let a = p - center, b = q - center, w = a.cross(b) / 12
            xx += w * (a.x * a.x + a.x * b.x + b.x * b.x)
            yy += w * (a.y * a.y + a.y * b.y + b.y * b.y)
            xy += w / 2 * (2 * a.x * a.y + a.x * b.y + b.x * a.y + 2 * b.x * b.y)
        }
        (xx, yy, xy) = (xx / area, yy / area, xy / area)
        let tilt = atan2(2 * xy, xx - yy) / 2, middle = (xx + yy) / 2, spread = hypot((xx - yy) / 2, xy)
        let long = 2 * sqrt(max(middle + spread, 0)), short = 2 * sqrt(max(middle - spread, 0))
        let axis = CGPoint(x: cos(tilt), y: sin(tilt))
        return ShapeGeometry(kind: .ellipse, points: [center, center + axis * long, center + CGPoint(x: -axis.y, y: axis.x) * short])
    }

    private static func cornerCandidates(_ loop: [CGPoint], scale: CGFloat) -> [CGPoint] {
        // Start from a point that is sure to be a corner: the farthest from the middle.
        let center = loop.reduce(.zero, +) / CGFloat(loop.count)
        let start = loop.indices.max { loop[$0].distance(to: center) < loop[$1].distance(to: center) }!
        let turned = Array(loop[start...] + loop[..<start])
        return Array(simplified(turned + [turned[0]], tolerance: scale * 0.028).dropLast())
    }

    /// Drops the corners that matter least until `count` are left.
    private static func reduced(_ corners: [CGPoint], to count: Int) -> [CGPoint]? {
        guard corners.count >= count else { return nil }
        var corners = corners
        while corners.count > count {
            let least = corners.indices.min { weight($0, corners) < weight($1, corners) }!
            corners.remove(at: least)
        }
        return corners
    }

    /// How much of the turning happens at the corners. All of it in a hexagon, about half in a circle.
    private static func sharpness(_ corners: [CGPoint], on loop: [CGPoint]) -> CGFloat {
        corners.reduce(0) { total, corner in
            let at = loop.indices.min { loop[$0].distance(to: corner) < loop[$1].distance(to: corner) }!
            func point(_ offset: Int) -> CGPoint { loop[(at + offset + loop.count) % loop.count] }
            return total + angle(point(-3) - point(-8), point(8) - point(3))
        } / (2 * .pi)
    }

    private static func weight(_ index: Int, _ corners: [CGPoint]) -> CGFloat {
        let a = corners[(index + corners.count - 1) % corners.count], b = corners[(index + 1) % corners.count]
        return abs((corners[index] - a).cross(b - a))
    }

    /// Replaces each side with the straight line that best follows the stroke there, and puts the corners where those
    /// lines cross. Hand-drawn corners are rounded; this finds where they were heading.
    private static func straightened(_ corners: [CGPoint], along loop: [CGPoint]) -> [CGPoint]? {
        let places = corners.map { corner in loop.indices.min { loop[$0].distance(to: corner) < loop[$1].distance(to: corner) }! }
        var sides: [(point: CGPoint, direction: CGPoint)] = []
        for index in corners.indices {
            let from = places[index], to = places[(index + 1) % corners.count]
            let count = (to - from + loop.count) % loop.count
            guard count >= 4 else { return nil }
            let margin = count / 6
            let run = (margin...(count - margin)).map { loop[(from + $0) % loop.count] }
            sides.append(line(through: run))
        }
        var result: [CGPoint] = []
        for index in sides.indices {
            let a = sides[(index + sides.count - 1) % sides.count], b = sides[index], bend = a.direction.cross(b.direction)
            guard abs(bend) > 0.15 else { return nil }
            result.append(a.point + a.direction * ((b.point - a.point).cross(b.direction) / bend))
        }
        // Nearly parallel sides can cross far away.
        let box = bounds(loop).insetBy(dx: -bounds(loop).width * 0.2, dy: -bounds(loop).height * 0.2)
        return result.allSatisfy(box.contains) ? result : nil
    }

    private static func line(through points: [CGPoint]) -> (point: CGPoint, direction: CGPoint) {
        let center = points.reduce(.zero, +) / CGFloat(points.count)
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for point in points {
            let d = point - center
            xx += d.x * d.x
            yy += d.y * d.y
            xy += d.x * d.y
        }
        let tilt = atan2(2 * xy, xx - yy) / 2
        return (center, CGPoint(x: cos(tilt), y: sin(tilt)))
    }

    // MARK: Stars

    /// The five-line star people draw without lifting: it goes around twice.
    private static func starInOneLine(_ points: [CGPoint]) -> ShapeGeometry? {
        guard let loop = joined(points) else { return nil }
        var corners = Array(simplified(loop + [loop[0]], tolerance: length(loop) * 0.025).dropLast())
        // The ends rarely meet exactly on a corner.
        if corners.count == 6 { corners = reduced(corners, to: 5)! }
        guard corners.count == 5, abs(abs(turns(corners)) - 2) < 0.1 else { return nil }
        // In the order they sit around the edge, not the order they were drawn.
        corners = [0, 2, 4, 1, 3].map { corners[$0] }
        return starShape(tips: corners, pull: 0.382)
    }

    /// The outline of a star: corners that go out and in by turns.
    private static func star(_ corners: [CGPoint]) -> ShapeGeometry? {
        guard corners.count >= 8, let points = reduced(corners, to: 10) ?? reduced(corners, to: 8) else { return nil }
        let center = points.reduce(.zero, +) / CGFloat(points.count), radii = points.map { $0.distance(to: center) }
        let even = radii.indices.filter { $0.isMultiple(of: 2) }, odd = radii.indices.filter { !$0.isMultiple(of: 2) }
        let outer = even.map { radii[$0] }.reduce(0, +) > odd.map { radii[$0] }.reduce(0, +) ? even : odd, inner = outer == even ? odd : even
        let out = outer.map { radii[$0] }, pulled = inner.map { radii[$0] }
        guard pulled.max()! < out.min()! * 0.82 else { return nil }
        return starShape(tips: outer.map { points[$0] }, pull: pulled.reduce(0, +) / out.reduce(0, +))
    }

    private static func starShape(tips: [CGPoint], pull: CGFloat) -> ShapeGeometry? {
        guard let even = evened(tips, within: 0.3) else { return nil }
        let center = even.reduce(.zero, +) / CGFloat(even.count), step = 2 * .pi / CGFloat(even.count) / 2
        let forward: CGFloat = (even[0] - center).cross(even[1] - center) > 0 ? 1 : -1
        let points = even.flatMap { tip in [tip, center + ((tip - center) * pull).applying(CGAffineTransform(rotationAngle: step * forward))] }
        return ShapeGeometry(kind: .star, points: points)
    }

    // MARK: Tidying

    private static let level = CGFloat.pi / 180 * 9

    /// Lies a line flat or stands it upright if it's nearly so.
    static func levelled(_ shape: ShapeGeometry, within limit: CGFloat = .pi / 180 * 4) -> ShapeGeometry {
        guard shape.kind != .curve, shape.isOpen else { return shape }
        let turn = offLevel((shape.points[1] - shape.points[0]).angle)
        var result = shape
        if abs(turn) < limit { result.points[1] = shape.points[1].rotated(-turn, about: shape.points[0]) }
        return result
    }

    /// How far an angle is from the nearest quarter turn.
    private static func offLevel(_ angle: CGFloat, step: CGFloat = .pi / 2) -> CGFloat { angle - (angle / step).rounded() * step }

    private static func tidied(_ ellipse: ShapeGeometry) -> ShapeGeometry {
        let c = ellipse.points[0], u = ellipse.points[1] - c, v = ellipse.points[2] - c
        if v.length > u.length * 0.84 {
            let radius = (u.length * v.length).squareRoot()
            return ShapeGeometry(kind: .ellipse, points: [c, CGPoint(x: c.x + radius, y: c.y), CGPoint(x: c.x, y: c.y + radius)])
        }
        let turn = offLevel(u.angle)
        return abs(turn) < level * 1.5 ? ellipse.mapped { $0.rotated(-turn, about: c) } : ellipse
    }

    private static func tidied(_ corners: [CGPoint]) -> ShapeGeometry {
        switch corners.count {
        case 3: return triangle(corners)
        case 4: return quadrilateral(corners)
        default:
            guard let even = evened(corners, within: 0.22) else { return ShapeGeometry(kind: .polygon, points: flattened(corners)) }
            return ShapeGeometry(kind: .regular, points: even)
        }
    }

    private static func triangle(_ corners: [CGPoint]) -> ShapeGeometry {
        var p = flattened(corners)
        func isLevel(_ side: CGPoint) -> Bool { abs(offLevel(side.angle)) < 0.001 }
        for index in 0..<3 {
            let corner = p[index], a = p[(index + 1) % 3], b = p[(index + 2) % 3]
            guard abs(angle(a - corner, b - corner) - .pi / 2) < level else { continue }
            // Keep whichever side is level, and square the other to it.
            let keepsA = abs(offLevel((a - corner).angle)) <= abs(offLevel((b - corner).angle))
            let fixed = keepsA ? a : b, loose = keepsA ? b : a, side = (fixed - corner).unit
            // A roof's peak is often close to square by chance, so one side has to be level for it to count.
            guard isLevel(fixed - corner) else { continue }
            let squared = corner + (loose - corner) - side * (loose - corner).dot(side)
            p[(index + (keepsA ? 2 : 1)) % 3] = squared
            return ShapeGeometry(kind: .polygon, points: p)
        }
        // Even up two sides that nearly match by sliding the corner between them.
        // A level side stays level, so it has to be the base.
        let bases = (0..<3).filter { isLevel(p[($0 + 1) % 3] - p[($0 + 2) % 3]) }
        let best = (bases.isEmpty ? Array(0..<3) : bases).min { unevenness($0, p) < unevenness($1, p) }!
        guard unevenness(best, p) < 0.14 else { return ShapeGeometry(kind: .polygon, points: p) }
        let a = p[(best + 1) % 3], b = p[(best + 2) % 3], foot = a.middle(b), base = b - a
        let up = CGPoint(x: -base.unit.y, y: base.unit.x), height = (p[best] - foot).dot(up)
        let equal = base.length * 3.0.squareRoot() / 2
        p[best] = foot + up * (abs(abs(height) / equal - 1) < 0.14 ? (height < 0 ? -equal : equal) : height)
        return ShapeGeometry(kind: .polygon, points: p)
    }

    private static func unevenness(_ index: Int, _ p: [CGPoint]) -> CGFloat {
        let a = p[index].distance(to: p[(index + 1) % 3]), b = p[index].distance(to: p[(index + 2) % 3])
        return abs(a - b) / max(a, b)
    }

    private static func quadrilateral(_ p: [CGPoint]) -> ShapeGeometry {
        let center = p.reduce(.zero, +) / 4, sides = (0..<4).map { p[($0 + 1) % 4] - p[$0] }
        let isSquareCornered = (0..<4).allSatisfy { abs(angle(sides[$0], sides[($0 + 1) % 4]) - .pi / 2) < .pi / 180 * 16 }
        if isSquareCornered {
            // One tilt for all four sides: add them up as if they all pointed the same way.
            let along = sides[0] - sides[2], across = sides[1] - sides[3]
            let forward: CGFloat = along.cross(across) > 0 ? 1 : -1
            var tilt = (along + CGPoint(x: across.y, y: -across.x) * forward).angle
            let off = offLevel(tilt), diagonal = offLevel(tilt, step: .pi / 4)
            if abs(off) < level * 1.2 { tilt -= off } else if abs(diagonal) < level * 0.7 { tilt -= diagonal }
            var width = along.length / 2, height = across.length / 2
            if min(width, height) > max(width, height) * 0.86 { (width, height) = ((width + height) / 2, (width + height) / 2) }
            let u = CGPoint(x: cos(tilt), y: sin(tilt)) * (width / 2), v = CGPoint(x: -sin(tilt), y: cos(tilt)) * (height / 2 * forward)
            return ShapeGeometry(kind: .rectangle, points: [center - u - v, center + u - v, center + u + v, center - u + v])
        }
        // A diamond, as in a flow chart: its diagonals cross at right angles and lie level.
        let a = p[2] - p[0], b = p[3] - p[1]
        if abs(offLevel(a.angle)) < level * 1.3, abs(offLevel(b.angle)) < level * 1.3 {
            let u = a.rotated(-offLevel(a.angle), about: .zero) / 2, v = b.rotated(-offLevel(b.angle), about: .zero) / 2
            return ShapeGeometry(kind: .polygon, points: [center - u, center - v, center + u, center + v])
        }
        let isSlanted = (0..<2).allSatisfy { abs((sides[$0].unit).cross(sides[$0 + 2].unit)) < 0.2 }
        guard isSlanted else { return ShapeGeometry(kind: .polygon, points: flattened(p)) }
        var u = (sides[0] - sides[2]) / 4, v = (sides[1] - sides[3]) / 4
        if abs(offLevel(u.angle)) < level { u = u.rotated(-offLevel(u.angle), about: .zero) } else if abs(offLevel(v.angle)) < level { v = v.rotated(-offLevel(v.angle), about: .zero) }
        return ShapeGeometry(kind: .polygon, points: [center - u - v, center + u - v, center + u + v, center - u + v])
    }

    /// Lies nearly level sides flat by sharing the difference between their ends.
    private static func flattened(_ corners: [CGPoint]) -> [CGPoint] {
        var p = corners
        for index in p.indices {
            let next = (index + 1) % p.count, side = p[next] - p[index]
            guard abs(offLevel(side.angle)) < level else { continue }
            if abs(side.x) > abs(side.y) { p[index].y = p[index].middle(p[next]).y; p[next].y = p[index].y } else { p[index].x = p[index].middle(p[next]).x; p[next].x = p[index].x }
        }
        return p
    }

    /// The same corners spaced evenly around a circle, if they nearly are already.
    private static func evened(_ corners: [CGPoint], within limit: CGFloat) -> [CGPoint]? {
        let center = corners.reduce(.zero, +) / CGFloat(corners.count), count = CGFloat(corners.count)
        let radius = corners.map { $0.distance(to: center) }.reduce(0, +) / count
        let step = 2 * .pi / count * ((corners[0] - center).cross(corners[1] - center) > 0 ? 1 : -1)
        // Turn every corner back to where the first should be, then average.
        let first = corners.enumerated().reduce(CGPoint.zero) { $0 + ($1.element - center).applying(CGAffineTransform(rotationAngle: -step * CGFloat($1.offset))) } / count
        var start = first.angle
        // Stand it on a flat side or straight up on a corner, whichever is close.
        let up = -CGFloat.pi / 2, off = offLevel(start - up, step: abs(step) / 2)
        if abs(off) < level { start -= off }
        let even = corners.indices.map { center + CGPoint(x: cos(start + step * CGFloat($0)), y: sin(start + step * CGFloat($0))) * radius }
        return zip(corners, even).allSatisfy { $0.distance(to: $1) < radius * limit } ? even : nil
    }

    // MARK: Measuring

    static func length(_ points: [CGPoint]) -> CGFloat { zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }

    private static func bounds(_ points: [CGPoint]) -> CGRect { points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }

    private static func edges(_ loop: [CGPoint]) -> Zip2Sequence<[CGPoint], [CGPoint]> { zip(loop, Array(loop.dropFirst()) + [loop[0]]) }

    /// The angle between two directions, from 0 to a half turn.
    private static func angle(_ a: CGPoint, _ b: CGPoint) -> CGFloat { abs(atan2(a.cross(b), a.dot(b))) }

    /// How many times a loop goes around.
    private static func turns(_ loop: [CGPoint]) -> CGFloat {
        let sides = edges(loop).map { $1 - $0 }.filter { $0.length > 0 }
        return zip(sides, Array(sides.dropFirst()) + [sides[0]]).reduce(0) { $0 + atan2($1.0.cross($1.1), $1.0.dot($1.1)) } / (2 * .pi)
    }

    private static func averageDistance(_ points: [CGPoint], to line: [CGPoint]) -> CGFloat {
        let sides = Array(zip(line, line.dropFirst()))
        return points.reduce(0) { total, point in total + (sides.map { point.distance(toSegment: $0, $1) }.min() ?? 0) } / CGFloat(points.count)
    }

    /// Drops points bunched together, where the hand was slow or stopped and only trembled.
    private static func steadied(_ points: [CGPoint]) -> [CGPoint] {
        let box = bounds(points), step = hypot(box.width, box.height) * 0.012
        guard var last = points.first else { return [] }
        return [last] + points.dropFirst().filter { point in
            guard point.distance(to: last) > step else { return false }
            last = point
            return true
        }
    }

    /// The same line as evenly spaced points, so a slow hand counts no more than a quick one.
    static func resampled(_ points: [CGPoint], count: Int) -> [CGPoint] {
        let total = length(points)
        guard total > 0 else { return [] }
        let step = total / CGFloat(count - 1)
        var result = [points[0]], walked: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let side = a.distance(to: b)
            guard side > 0 else { continue }
            while CGFloat(result.count) * step <= walked + side, result.count < count - 1 {
                result.append(a + (b - a) * ((CGFloat(result.count) * step - walked) / side))
            }
            walked += side
        }
        result.append(points[points.count - 1])
        return result
    }

    /// Keeps only the points needed to stay within `tolerance` of the line (Ramer, Douglas and Peucker's method).
    static func simplified(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var far = 0, most: CGFloat = 0
        for index in 1..<(points.count - 1) {
            let distance = points[index].distance(toSegment: first, last)
            if distance > most { (far, most) = (index, distance) }
        }
        guard most > tolerance else { return [first, last] }
        return simplified(Array(points[...far]), tolerance: tolerance).dropLast() + simplified(Array(points[far...]), tolerance: tolerance)
    }
}
