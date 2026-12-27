import UIKit

/// The lasso's loop while it's drawn, then what it picked up: a dashed box that turns with the ink, and a handle to turn
/// it by. Laid out in unscaled canvas points, like the laser, with lines and the handle kept the same size on screen.
final class LassoView: UIView {
    /// Moves the ink, or turns it from the handle.
    let drag = UIPanGestureRecognizer()
    let tap = UITapGestureRecognizer()
    let handle = TurnHandle()

    var selection: InkSelection? { didSet { place() } }
    private(set) var zoom: CGFloat = 1

    private let loop = CAShapeLayer(), outline = CAShapeLayer()
    /// The ink while it's in hand. The real strokes are off the canvas until it's put down.
    private let lifted = UIImageView()
    private var liftedFrame = CGRect.zero
    private var turn: CGFloat = 0, scale: CGFloat = 1, shift = CGPoint.zero

    init() {
        super.init(frame: .zero)
        layer.anchorPoint = .zero
        layer.zPosition = 35
        for line in [loop, outline] {
            line.fillColor = nil
            line.strokeColor = Theme.uiAccent.cgColor
            line.lineJoin = .round
            line.lineCap = .round
            layer.addSublayer(line)
        }
        loop.fillColor = Theme.uiAccent.withAlphaComponent(0.06).cgColor
        lifted.layer.zPosition = -1
        // It has see-through parts, and the page beneath has to be drawn through them.
        lifted.isOpaque = false
        lifted.backgroundColor = .clear
        addSubview(lifted)
        handle.isHidden = true
        addSubview(handle)
        drag.maximumNumberOfTouches = 1
        addGestureRecognizer(drag)
        addGestureRecognizer(tap)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func follow(zoom: CGFloat) {
        self.zoom = zoom
        transform = CGAffineTransform(scaleX: zoom, y: zoom)
        layer.position = .zero
        place()
    }

    /// The loop being drawn, or nil once it's finished.
    func showLoop(_ points: [CGPoint]?) {
        quietly {
            guard let points, points.count > 1 else { return loop.path = nil }
            let path = CGMutablePath()
            path.addLines(between: points)
            loop.path = path
            loop.lineWidth = 1.5 / zoom
            loop.lineDashPattern = [5 / zoom, 4 / zoom].map { NSNumber(value: Double($0)) }
        }
    }

    // MARK: The selection

    /// How far the box sits outside the ink, and the handle above the box, on screen.
    private static let padding: CGFloat = 8, handleRise: CGFloat = 34

    private var handlePoint: CGPoint {
        guard let selection else { return .zero }
        let top = selection.center + shift + CGPoint(x: 0, y: -(selection.size.height * scale / 2 + (Self.padding + Self.handleRise) / zoom))
        return top.rotated(selection.angle + turn, about: selection.center + shift)
    }

    func place() {
        quietly {
            guard let selection else {
                outline.path = nil
                handle.isHidden = true
                return
            }
            let corners = selection.corners(padding: Self.padding / zoom, turned: turn, scaled: scale, shifted: shift)
            let path = CGMutablePath()
            path.addLines(between: corners)
            path.closeSubpath()
            // A stalk from the middle of the top edge up to the handle.
            path.move(to: corners[0].middle(corners[1]))
            path.addLine(to: handlePoint)
            outline.path = path
            outline.lineWidth = 1.2 / zoom
            outline.lineDashPattern = [6 / zoom, 4 / zoom].map { NSNumber(value: Double($0)) }
            handle.isHidden = false
            handle.transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
            handle.center = handlePoint
        }
    }

    func isOnHandle(_ point: CGPoint) -> Bool { selection != nil && point.distance(to: handlePoint) < 26 / zoom }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let selection else { return false }
        return isOnHandle(point) || selection.contains(point, slack: 10 / zoom)
    }

    // MARK: Ink in hand

    func lift(_ image: UIImage, frame: CGRect) {
        lifted.image = image
        lifted.transform = .identity
        lifted.frame = frame
        liftedFrame = frame
        lifted.isHidden = false
    }

    /// Shows the ink turned, resized and moved, about the middle of the selection.
    func show(turn: CGFloat, scale: CGFloat = 1, shift: CGPoint) {
        guard let selection else { return }
        self.turn = turn
        self.scale = scale
        self.shift = shift
        lifted.transform = CGAffineTransform(rotationAngle: turn).scaledBy(x: scale, y: scale)
        lifted.center = liftedFrame.center.applying(Lasso.transform(turning: turn, scaling: scale, about: selection.center, shift: shift))
        place()
    }

    func drop() {
        lifted.image = nil
        lifted.isHidden = true
        turn = 0
        scale = 1
        shift = .zero
        place()
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// A round handle with a turning arrow, a fixed size on screen.
final class TurnHandle: UIView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        backgroundColor = .white
        layer.cornerRadius = 15
        layer.borderWidth = 1.5
        layer.borderColor = Theme.uiAccent.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        let arrow = UIImageView(image: UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        arrow.tintColor = Theme.uiAccent
        arrow.center = CGPoint(x: 15, y: 15)
        addSubview(arrow)
        isAccessibilityElement = true
        accessibilityLabel = "Turn"
        accessibilityHint = "Drag around the selection to turn it"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}
