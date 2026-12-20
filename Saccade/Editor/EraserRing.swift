import UIKit

/// Outlines exactly what the eraser covers. PencilKit draws nothing of its own for an eraser.
final class EraserRing: UIView {
    /// How far around the tip PencilKit looks for a stroke to remove whole, in screen points.
    static let wholeStrokeWidth: CGFloat = 10

    private let ring = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
        // Dark inside light, so it shows on white paper, black ink and photos alike.
        layer.borderColor = UIColor.white.cgColor
        layer.borderWidth = 1
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
        ring.fillColor = nil
        ring.strokeColor = UIColor(white: 0.2, alpha: 0.9).cgColor
        ring.lineWidth = 1
        layer.addSublayer(ring)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(at point: CGPoint, width: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isHidden = false
        // The dark line's outer edge is the edge of what's erased; the light one sits just outside it.
        let outer = width + 2
        bounds = CGRect(x: 0, y: 0, width: outer, height: outer)
        center = point
        layer.cornerRadius = outer / 2
        layer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        CATransaction.commit()
    }
}

/// Follows touches without ever claiming one.
final class TouchWatcher: UIGestureRecognizer {
    var onPencil: () -> Void = {}
    var onPencilLifted: () -> Void = {}
    /// The one touch on the canvas, or nil when it lifts or a second joins it. With it, everywhere it has been since
    /// the last time: a Pencil reports more often than the screen is drawn.
    var onMove: (UITouch?, [UITouch]) -> Void = { _, _ in }
    /// Two or more fingers tapped together.
    var onFingerTap: (Int) -> Void = { _ in }
    private var active: Set<UITouch> = []
    private var taps = FingerTaps()

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        active.formUnion(touches)
        for touch in touches {
            if touch.type == .pencil { taps.pencilLanded() }
            if touch.type == .direct { taps.landed(ObjectIdentifier(touch), at: touch.location(in: nil), radius: touch.majorRadius, time: touch.timestamp) }
        }
        report(touches, event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where touch.type == .direct {
            taps.moved(ObjectIdentifier(touch), to: touch.location(in: nil), radius: touch.majorRadius, time: touch.timestamp)
        }
        report(touches, event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let hadPencil = touches.contains { $0.type == .pencil }
        lift(touches, event)
        for touch in touches where touch.type == .direct { tapped(taps.lifted(ObjectIdentifier(touch), time: touch.timestamp)) }
        // After the stroke, so changing the drawing policy can't cut it short.
        if hadPencil { DispatchQueue.main.async(execute: onPencilLifted) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, event)
        for touch in touches where touch.type == .direct { tapped(taps.cancelled(ObjectIdentifier(touch), time: touch.timestamp)) }
    }

    private func tapped(_ count: Int?) {
        if let count { return count > 1 ? onFingerTap(count) : () }
        // Something else is still down. If it stays, it was a resting hand and the tap stands.
        guard taps.isUndecided else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + FingerTaps.longest) { [weak self] in
            if let self, taps.isUndecided { tapped(taps.result(time: ProcessInfo.processInfo.systemUptime)) }
        }
    }

    override func reset() {
        active = []
        onMove(nil, [])
    }

    private func lift(_ touches: Set<UITouch>, _ event: UIEvent) {
        active.subtract(touches)
        if !active.contains(where: { $0.type == .pencil }) { taps.pencilLifted() }
        report(touches, event)
        if active.isEmpty { state = .failed }
    }

    private func report(_ touches: Set<UITouch>, _ event: UIEvent) {
        if touches.contains(where: { $0.type == .pencil }) { onPencil() }
        // A palm resting beside the Pencil doesn't count.
        let pencil = active.first { $0.type == .pencil }
        guard let touch = pencil ?? (active.count == 1 ? active.first : nil) else { return onMove(nil, []) }
        onMove(touch, touches.contains(touch) ? event.coalescedTouches(for: touch) ?? [touch] : [touch])
    }
}
