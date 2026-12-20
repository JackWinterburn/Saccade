import UIKit

/// The laser pointer: glowing lines that stay while you point and fade soon after. They are never part of the note, so
/// they can't be saved, undone or exported. Drawn in unscaled canvas points, so they stay put on a page that scrolls.
final class LaserView: UIView {
    private struct Trail { let glow = CAShapeLayer(), core = CAShapeLayer(), path = CGMutablePath(); var last = CGPoint.zero }

    private var trails: [Trail] = []
    private var current: Trail?
    /// Holds every line, so they fade as one picture rather than glow and core each on their own.
    private let lines = CALayer()
    private let dot = CALayer()
    private var fadeTask: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.anchorPoint = .zero
        layer.zPosition = 40
        layer.addSublayer(lines)
        dot.isHidden = true
        dot.zPosition = 1
        dot.borderColor = UIColor.white.cgColor
        layer.addSublayer(dot)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// How wide the light is on screen.
    private static let width: CGFloat = 4

    /// Adds to the line being drawn, starting one if need be.
    func draw(through points: [CGPoint], color: UIColor, zoom: CGFloat) {
        guard let last = points.last else { return }
        fadeTask?.cancel()
        quietly {
            // Anything not yet gone comes back, so a circle and the arrow to it are seen together.
            lines.removeAnimation(forKey: "fade")
            lines.opacity = 1
            var trail = current ?? begin(at: points[0], color: color, zoom: zoom)
            for point in points {
                // Through the middle of each step, with the point itself as the bend, which rounds off the joins.
                trail.path.addQuadCurve(to: trail.last.middle(point), control: trail.last)
                trail.last = point
            }
            let shown = trail.path.mutableCopy()!
            shown.addLine(to: last)
            trail.glow.path = shown
            trail.core.path = shown
            current = trail
        }
        point(at: last, color: color, zoom: zoom)
    }

    private func begin(at point: CGPoint, color: UIColor, zoom: CGFloat) -> Trail {
        var trail = Trail()
        trail.path.move(to: point)
        trail.last = point
        for (line, width, color) in [(trail.glow, Self.width * 2.6, color.withAlphaComponent(0.35)), (trail.core, Self.width, color)] {
            line.fillColor = nil
            line.lineCap = .round
            line.lineJoin = .round
            line.strokeColor = color.cgColor
            line.lineWidth = width / zoom
            lines.addSublayer(line)
        }
        trail.glow.shadowColor = color.cgColor
        trail.glow.shadowOpacity = 0.9
        trail.glow.shadowRadius = 5 / zoom
        trail.glow.shadowOffset = .zero
        trails.append(trail)
        return trail
    }

    /// The pointer itself, with nothing drawn: a Pencil held above the screen, or a mouse.
    func point(at point: CGPoint?, color: UIColor, zoom: CGFloat) {
        quietly {
            dot.isHidden = point == nil
            guard let point else { return }
            let size = Self.width * 3 / zoom
            dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            dot.position = point
            dot.cornerRadius = size / 2
            dot.borderWidth = 1.5 / zoom
            dot.backgroundColor = color.cgColor
            dot.shadowColor = color.cgColor
            dot.shadowOpacity = 1
            dot.shadowRadius = 5 / zoom
            dot.shadowOffset = .zero
        }
    }

    /// Everything drawn fades together, `delay` after the last line was finished.
    func lift(fadingAfter delay: Double) {
        guard current != nil else { return }
        current = nil
        dot.isHidden = true
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.fade()
            try? await Task.sleep(for: .seconds(Self.fading))
            if !Task.isCancelled { self.clear() }
        }
    }

    func clear() {
        fadeTask?.cancel()
        current = nil
        quietly {
            dot.isHidden = true
            for trail in trails { [trail.glow, trail.core].forEach { $0.removeFromSuperlayer() } }
            lines.removeAnimation(forKey: "fade")
            lines.opacity = 1
        }
        trails = []
    }

    private static let fading = 0.5

    /// One smooth fade. Setting the opacity quietly matters: otherwise Core Animation adds its own quicker fade, which
    /// ends first and lets this one show through again at nearly full strength.
    private func fade() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = lines.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = Self.fading
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        quietly {
            lines.opacity = 0
            lines.add(fade, forKey: "fade")
        }
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
