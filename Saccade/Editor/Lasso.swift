import PencilKit
import UIKit
import UniformTypeIdentifiers

/// The app's own lasso. PencilKit's can move ink but not turn it, and before iOS 27 it won't say what it has picked up.
enum Lasso {
    /// Strokes with at least half their length inside the loop, by index.
    static func picked(_ strokes: [PKStroke], by loop: [CGPoint]) -> [Int] {
        guard loop.count > 2 else { return [] }
        let path = CGMutablePath()
        path.addLines(between: loop)
        path.closeSubpath()
        let box = path.boundingBox
        return strokes.indices.filter { index in
            let stroke = strokes[index]
            guard stroke.renderBounds.intersects(box) else { return false }
            let points = stroke.path.interpolatedPoints(by: .distance(2)).map { $0.location.applying(stroke.transform) }
            guard !points.isEmpty else { return false }
            return points.count { path.contains($0) } * 2 >= points.count
        }
    }

    /// Turns by `angle` and grows by `scale` about `pivot`, then moves by `shift`.
    static func transform(turning angle: CGFloat, scaling scale: CGFloat = 1, about pivot: CGPoint, shift: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: pivot.x + shift.x, y: pivot.y + shift.y))
    }

    /// PencilKit's own transform, so a part rubbed out stays rubbed out.
    static func moved(_ strokes: [PKStroke], by transform: CGAffineTransform) -> [PKStroke] {
        PKDrawing(strokes: strokes).transformed(using: transform).strokes
    }

    /// Settles on a whole eighth of a turn when it's within a few degrees of one.
    static func snapped(_ angle: CGFloat) -> (angle: CGFloat, isSnapped: Bool) {
        let step = CGFloat.pi / 4, nearest = (angle / step).rounded() * step
        return abs(angle - nearest) < 4 * .pi / 180 ? (nearest, true) : (angle, false)
    }

    /// Settles back on the size it was when it's within a few per cent of it, so turning doesn't also resize by a hair.
    static func snapped(scale: CGFloat) -> CGFloat { abs(scale - 1) < 0.04 ? 1 : scale }

    /// Between -π and π, so a turn past the back doesn't jump.
    static func normalized(_ angle: CGFloat) -> CGFloat { atan2(sin(angle), cos(angle)) }

    // MARK: Copying

    static let pasteboardType = "com.jackwinterburn.saccade.ink"

    /// What goes on the clipboard: the ink, and the records of any shapes in it so they keep their fills and words.
    struct Clip: Codable {
        var drawing: Data
        var shapes: [Shape]
    }

    static func copy(_ strokes: [PKStroke], shapes: [Shape], scale: CGFloat) {
        let drawing = PKDrawing(strokes: strokes), ids = Set(strokes.map(\.shapeID))
        guard let data = try? JSONEncoder().encode(Clip(drawing: drawing.dataRepresentation(), shapes: shapes.filter { ids.contains($0.id) })) else { return }
        var item: [String: Any] = [pasteboardType: data]
        // Other apps get a picture.
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { image = drawing.image(from: drawing.bounds.insetBy(dx: -4, dy: -4), scale: scale) }
        if let png = image?.pngData() { item[UTType.png.identifier] = png }
        UIPasteboard.general.setItems([item])
    }

    static var canPaste: Bool { UIPasteboard.general.contains(pasteboardTypes: [pasteboardType]) }

    static func pasted() -> (strokes: [PKStroke], shapes: [Shape])? {
        guard let data = UIPasteboard.general.data(forPasteboardType: pasteboardType),
              let clip = try? JSONDecoder().decode(Clip.self, from: data),
              let drawing = try? PKDrawing(data: clip.drawing), !drawing.strokes.isEmpty else { return nil }
        return (drawing.strokes, clip.shapes)
    }
}

/// What the lasso has picked up, and how far it has been turned since.
struct InkSelection {
    /// The strokes, by signature, in drawing order.
    var strokes: [Int]
    /// Its size before any turning, in unscaled canvas points.
    var size: CGSize
    var center: CGPoint
    var angle: CGFloat = 0

    init(_ picked: [PKStroke]) {
        strokes = picked.map(\.signature)
        let box = picked.reduce(CGRect.null) { $0.union($1.renderBounds) }
        size = box.size
        center = box.center
    }

    /// The box's corners, clockwise from the top left, as it stands after a further turn, resize and move.
    func corners(padding: CGFloat, turned extra: CGFloat = 0, scaled scale: CGFloat = 1, shifted shift: CGPoint = .zero) -> [CGPoint] {
        let w = size.width * scale / 2 + padding, h = size.height * scale / 2 + padding, middle = center + shift
        return [(-w, -h), (w, -h), (w, h), (-w, h)].map { (middle + CGPoint(x: $0.0, y: $0.1)).rotated(angle + extra, about: middle) }
    }

    func contains(_ point: CGPoint, slack: CGFloat) -> Bool {
        let local = point.rotated(-angle, about: center) - center
        return abs(local.x) <= size.width / 2 + slack && abs(local.y) <= size.height / 2 + slack
    }
}
