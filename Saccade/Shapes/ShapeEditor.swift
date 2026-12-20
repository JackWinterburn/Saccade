import UIKit

/// Selected shapes, with a handle on every corner. Works in zoomed canvas points, so handles keep their size.
final class ShapeEditor: UIView, UIGestureRecognizerDelegate {
    enum Drag { case move, handle(shape: Int, handle: Int) }

    private(set) var shapes: [PlacedShape]
    var zoom: CGFloat
    /// The finger's total movement, in unscaled canvas points.
    var onDrag: ((Drag, CGPoint, UIGestureRecognizer.State) -> Void)?
    let pan = UIPanGestureRecognizer()

    private struct Handle { let shape: Int, handle: Int, view: HandleDot }
    private var handles: [Handle] = []
    private let glow = CAShapeLayer()
    private var drag: Drag = .move
    /// Where the finger landed. The pan only starts once it has moved, by when it may have left the handle.
    private var landed = CGPoint.zero

    static let reach: CGFloat = 22

    init(shapes: [PlacedShape], zoom: CGFloat) {
        self.shapes = shapes
        self.zoom = zoom
        super.init(frame: .zero)
        layer.zPosition = 30
        glow.fillColor = nil
        glow.strokeColor = Theme.uiAccent.withAlphaComponent(0.35).cgColor
        glow.lineJoin = .round
        glow.lineCap = .round
        layer.addSublayer(glow)
        // Corners that meet share one handle.
        var taken: [CGPoint] = []
        for (index, shape) in shapes.enumerated() {
            for (number, point) in shape.geometry.handles.enumerated() where !taken.contains(where: { $0.distance(to: point) < 0.75 }) {
                taken.append(point)
                let dot = HandleDot()
                dot.accessibilityLabel = "Handle \(taken.count)"
                addSubview(dot)
                handles.append(Handle(shape: index, handle: number, view: dot))
            }
        }
        pan.maximumNumberOfTouches = 1
        pan.addTarget(self, action: #selector(panned))
        pan.delegate = self
        addGestureRecognizer(pan)
        place()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ geometries: [ShapeGeometry]) {
        for (index, geometry) in geometries.enumerated() { shapes[index].geometry = geometry }
        place()
    }

    func place() {
        let box = shapes.reduce(CGRect.null) { $0.union($1.geometry.bounds) }.scaled(zoom).insetBy(dx: -Self.reach * 1.5, dy: -Self.reach * 1.5)
        frame = box
        func local(_ point: CGPoint) -> CGPoint { point * zoom - box.origin }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        for shape in shapes {
            path.addLines(between: shape.geometry.outline(lineWidth: shape.style.width).map(local))
            if !shape.geometry.isOpen { path.closeSubpath() }
        }
        glow.path = path
        glow.lineWidth = (shapes.map(\.style.width).max() ?? 1) * zoom + 5
        CATransaction.commit()
        for handle in handles { handle.view.center = local(shapes[handle.shape].geometry.handles[handle.handle]) }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        handle(near: point) != nil || isOnShape(point)
    }

    private func handle(near point: CGPoint) -> Handle? {
        let near = handles.min { $0.view.center.distance(to: point) < $1.view.center.distance(to: point) }
        guard let near, near.view.center.distance(to: point) < Self.reach else { return nil }
        return near
    }

    private func isOnShape(_ point: CGPoint) -> Bool {
        let spot = (point + frame.origin) / zoom
        return shapes.contains { $0.geometry.isHit(at: spot, reach: Self.reach / zoom, inside: true) }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        landed = touch.location(in: superview)
        drag = handle(near: touch.location(in: self)).map { .handle(shape: $0.shape, handle: $0.handle) } ?? .move
        return true
    }

    @objc private func panned() { onDrag?(drag, (pan.location(in: superview) - landed) / zoom, pan.state) }
}

extension ShapeGeometry {
    func isHit(at point: CGPoint, reach: CGFloat, inside: Bool) -> Bool {
        if distance(to: point) < reach { return true }
        guard inside, !isOpen else { return false }
        let path = CGMutablePath()
        path.addLines(between: outline(lineWidth: 1))
        return path.contains(point)
    }
}

private final class HandleDot: UIView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 14, height: 14))
        backgroundColor = .white
        layer.cornerRadius = 7
        layer.borderWidth = 2
        layer.borderColor = Theme.uiAccent.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        isAccessibilityElement = true
        accessibilityHint = "Double tap and hold, then drag to change the shape"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(bounds.insetBy(dx: -15, dy: -15), in: self) }
        set {}
    }
}
