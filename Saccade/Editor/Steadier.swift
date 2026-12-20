import PencilKit

/// How much to calm a shaky line.
enum Stabilisation: String, CaseIterable {
    case off, light, medium, strong

    var label: String { rawValue.capitalized }

    /// How far along the line to look either side, and how far ink may be moved, in screen points.
    fileprivate var limits: (reach: CGFloat, shift: CGFloat)? {
        switch self {
        case .off: nil
        case .light: (16, 0.9)
        case .medium: (40, 1.8)
        case .strong: (90, 3.2)
        }
    }
}

/// Steadies a stroke once it's finished.
///
/// Each point moves to where a gentle curve through its neighbours says it should be. How many neighbours is decided
/// point by point: as many as that curve can pass through without straying. Long shaky lines get long, calm curves,
/// while corners and small letters are left nearly alone.
enum Steadier {
    static func steadied(_ stroke: PKStroke, _ level: Stabilisation, zoom: CGFloat) -> PKStroke? {
        guard let limits = level.limits, stroke.mask == nil, stroke.path.count > 3 else { return nil }
        let path = stroke.path
        let rough = path.interpolatedPoints(by: .distance(2 / zoom)).map(\.location)
        let length = zip(rough, rough.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        let step = max(2 / zoom, length / 1500)
        let points = Array(path.interpolatedPoints(by: .distance(step)))
        guard points.count > 6 else { return nil }
        let steadied = steadied(points.map(\.location), step: step, reach: limits.reach / zoom, shift: limits.shift / zoom)
        // Three times over at each end, because a spline stops short of its last point.
        let order = [0, 0] + Array(points.indices) + [points.count - 1, points.count - 1]
        var last = -1.0
        let controls = order.map { index -> PKStrokePoint in
            let point = points[index]
            last = max(point.timeOffset, last + 0.0001)
            return PKStrokePoint(location: steadied[index], timeOffset: last, size: point.size, opacity: point.opacity, force: point.force,
                                 azimuth: point.azimuth, altitude: point.altitude, secondaryScale: point.secondaryScale)
        }
        return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: controls, creationDate: path.creationDate), transform: stroke.transform,
                        mask: nil, randomSeed: stroke.randomSeed)
    }

    /// - Parameters:
    ///   - points: evenly spaced, `step` apart.
    ///   - reach: how far along the line to look either side.
    ///   - shift: about how far a point may be from the curve that replaces it.
    static func steadied(_ points: [CGPoint], step: CGFloat, reach: CGFloat, shift: CGFloat) -> [CGPoint] {
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        // Less for something small, where the same movement would show more.
        let shift = min(shift, hypot(box.width, box.height) * 0.04), longest = max(2, Int(reach / step))
        // As many neighbours each side as fit a curve closely.
        var spans = points.indices.map { index -> Int in
            var span = longest
            while span > 1, strays(points, at: index, span: span, by: shift) { span = span * 4 / 5 }
            return span
        }
        // Neighbouring points must agree, or the line would jump where one looks much farther than the next.
        for index in spans.indices.dropFirst() { spans[index] = min(spans[index], spans[index - 1] + 1) }
        for index in spans.indices.dropLast().reversed() { spans[index] = min(spans[index], spans[index + 1] + 1) }
        return points.indices.map { spans[$0] > 1 ? curve(points, at: $0, span: spans[$0])?.middle ?? points[$0] : points[$0] }
    }

    private struct Curve {
        let middle: CGPoint, slope: CGPoint, bend: CGPoint
        func callAsFunction(_ t: CGFloat) -> CGPoint { middle + slope * t + bend * (t * t) }
    }

    /// The neighbours to look at: fewer on one side near an end of the line.
    private static func window(_ points: [CGPoint], _ index: Int, _ span: Int) -> ClosedRange<Int> {
        max(-span, -index)...min(span, points.count - 1 - index)
    }

    /// The best parabola through the points around one, weighted towards it.
    private static func curve(_ points: [CGPoint], at index: Int, span: Int) -> Curve? {
        var s0: CGFloat = 0, s1: CGFloat = 0, s2: CGFloat = 0, s3: CGFloat = 0, s4: CGFloat = 0
        var a = CGPoint.zero, b = CGPoint.zero, c = CGPoint.zero
        for offset in window(points, index, span) {
            let t = CGFloat(offset) / CGFloat(span + 1), weight = (1 - t * t) * (1 - t * t), point = points[index + offset] - points[index]
            let w1 = weight * t, w2 = w1 * t
            s0 += weight
            s1 += w1
            s2 += w2
            s3 += w2 * t
            s4 += w2 * t * t
            a = a + point * weight
            b = b + point * w1
            c = c + point * w2
        }
        let m0 = s2 * s4 - s3 * s3, m1 = s2 * s3 - s1 * s4, m2 = s1 * s3 - s2 * s2
        let scale = s0 * m0 + s1 * m1 + s2 * m2
        guard scale > 1e-9 else { return nil }
        let unit = CGFloat(span + 1)
        return Curve(middle: points[index] + (a * m0 + b * m1 + c * m2) / scale,
                     slope: (a * m1 + b * (s0 * s4 - s2 * s2) + c * (s1 * s2 - s0 * s3)) / (scale * unit),
                     bend: (a * m2 + b * (s1 * s2 - s0 * s3) + c * (s0 * s2 - s1 * s1)) / (scale * unit * unit))
    }

    private static func strays(_ points: [CGPoint], at index: Int, span: Int, by limit: CGFloat) -> Bool {
        guard let curve = curve(points, at: index, span: span) else { return true }
        let window = window(points, index, span)
        var total: CGFloat = 0, most: CGFloat = 0
        for offset in window {
            let off = points[index + offset].distance(to: curve(CGFloat(offset)))
            total += off * off
            most = max(most, off)
        }
        return most > limit * 2.2 || (total / CGFloat(window.count)).squareRoot() > limit
    }
}
