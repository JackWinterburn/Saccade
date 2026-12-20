import CoreGraphics

/// Brings shapes together at their anchor points, and keeps joined ones together as they change.
enum ShapeSnap {
    struct Result {
        var geometry: ShapeGeometry
        /// The anchor points now touched, on the shapes that were there before.
        var joints: [CGPoint] = []
    }

    private struct Pair { var own: Int, target: CGPoint, distance: CGFloat }

    /// The closest anchor within reach of each tip, nearest first, with no tip or anchor used twice.
    private static func pairs(_ tips: [CGPoint], _ anchors: [CGPoint], reach: CGFloat) -> [Pair] {
        var found: [Pair] = []
        for (index, tip) in tips.enumerated() {
            for anchor in anchors where tip.distance(to: anchor) <= reach { found.append(Pair(own: index, target: anchor, distance: tip.distance(to: anchor))) }
        }
        var used: [Pair] = []
        for pair in found.sorted(by: { $0.distance < $1.distance })
        where !used.contains(where: { $0.own == pair.own || $0.target.distance(to: pair.target) < 0.01 }) { used.append(pair) }
        return used
    }

    /// Fits a shape onto nearby anchors. One match slides it across. Two turn and stretch it to meet both, so a roof
    /// drawn roughly over a house lands on its corners.
    static func fit(_ shape: ShapeGeometry, to anchors: [CGPoint], reach: CGFloat) -> Result {
        let pairs = pairs(shape.tips, anchors, reach: reach)
        guard let first = pairs.first else { return Result(geometry: shape) }
        if shape.isOpen {
            // Each end goes its own way; what's between follows.
            var result = shape
            for pair in pairs { result = result.movingEnd(pair.own, to: pair.target) }
            return Result(geometry: result, joints: pairs.map(\.target))
        }
        let slid = shape.moved(by: first.target - shape.tips[first.own]), tips = slid.tips, pivot = first.target
        // Once one corner is sure, a second can be caught from farther off, if it takes little turning or stretching.
        var second: (own: Int, target: CGPoint, effort: CGFloat)?
        for (own, tip) in tips.enumerated() where own != first.own {
            for target in anchors where target.distance(to: pivot) > 1 && target.distance(to: tip) < reach * 2.5 {
                let from = tip - pivot, to = target - pivot, stretch = abs(log(to.length / max(from.length, 0.001))), turn = abs(atan2(from.cross(to), from.dot(to)))
                let effort = stretch + turn
                if stretch < 0.3, turn < 0.3, effort < second?.effort ?? .infinity { second = (own, target, effort) }
            }
        }
        guard let second else { return Result(geometry: slid, joints: [pivot]) }
        let from = tips[second.own] - pivot, to = second.target - pivot
        let turn = CGAffineTransform(rotationAngle: to.angle - from.angle).scaledBy(x: to.length / from.length, y: to.length / from.length)
        var result = slid.mapped { pivot + ($0 - pivot).applying(turn) }, joints = [pivot, second.target]
        // Loose corners can each find a home of their own.
        if shape.kind == .polygon {
            for pair in Self.pairs(result.tips, anchors, reach: reach) where pair.own != first.own && pair.own != second.own && !joints.contains(pair.target) {
                result.points[pair.own] = pair.target
                joints.append(pair.target)
            }
        }
        return Result(geometry: result, joints: joints)
    }

    /// Where a set of shapes being moved as one should settle.
    static func shift(for shapes: [ShapeGeometry], to anchors: [CGPoint], reach: CGFloat) -> (shift: CGPoint, joint: CGPoint)? {
        let tips = shapes.flatMap(\.tips)
        return pairs(tips, anchors, reach: reach).first.map { ($0.target - tips[$0.own], $0.target) }
    }

    /// Moves a handle of one shape and brings along whatever is attached to it. A line fixed to the corner of a square
    /// follows the corner, and lines that share an end keep sharing it.
    static func reshape(_ shapes: [ShapeGeometry], shape index: Int, handle: Int, to target: CGPoint, exactly: Bool = false) -> [ShapeGeometry] {
        var result = shapes
        result[index] = shapes[index].moving(handle: handle, to: target, exactly: exactly)
        var settled: Set = [index], queue = [index]
        while !queue.isEmpty {
            let source = queue.removeFirst()
            let old = shapes[source].anchors, new = result[source].anchors
            for other in shapes.indices where !settled.contains(other) {
                var changed = result[other]
                for (place, tip) in shapes[other].tips.enumerated() {
                    guard let anchor = old.firstIndex(where: { $0.distance(to: tip) < 0.5 }), old[anchor].distance(to: new[anchor]) > 0.001 else { continue }
                    changed = changed.isOpen || changed.kind == .polygon ? changed.movingEnd(place, to: new[anchor]) : changed.moved(by: new[anchor] - changed.tips[place])
                }
                guard changed != result[other] else { continue }
                result[other] = changed
                settled.insert(other)
                queue.append(other)
            }
        }
        return result
    }
}

extension ShapeGeometry {
    /// Moves one tip. A curve keeps its bend as its ends move.
    func movingEnd(_ tip: Int, to target: CGPoint) -> ShapeGeometry {
        guard kind == .curve else { return moving(handle: tip, to: target) }
        let a = points[0], b = points[2], still = tip == 0 ? b : a, from = (tip == 0 ? a : b) - still, to = target - still
        guard from.length > 0, to.length > 0 else { return self }
        let turn = CGAffineTransform(rotationAngle: to.angle - from.angle).scaledBy(x: to.length / from.length, y: to.length / from.length)
        return mapped { still + ($0 - still).applying(turn) }
    }
}
