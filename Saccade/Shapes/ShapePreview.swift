import UIKit

/// Shapes while they are being made or changed, with the points they can join. Drawn in unscaled canvas points.
final class ShapePreview: UIView {
    /// How PencilKit shows the ink around it. In a document that goes by the system's appearance.
    var style = UIUserInterfaceStyle.light
    private var shapes: [CAShapeLayer] = []
    private let dots = CAShapeLayer()
    private let joints = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.anchorPoint = .zero
        layer.zPosition = 20
        dots.fillColor = UIColor.white.cgColor
        dots.strokeColor = Theme.uiAccent.cgColor
        joints.fillColor = Theme.uiAccent.cgColor
        joints.strokeColor = UIColor.white.cgColor
        for mark in [dots, joints] {
            mark.zPosition = 1
            layer.addSublayer(mark)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ placed: [PlacedShape]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while shapes.count < placed.count {
            let shape = CAShapeLayer()
            shape.fillColor = nil
            shape.lineJoin = .round
            shape.lineCap = .round
            layer.addSublayer(shape)
            shapes.append(shape)
        }
        for (index, layer) in shapes.enumerated() {
            guard placed.indices.contains(index) else { layer.path = nil; continue }
            let shape = placed[index], path = CGMutablePath()
            path.addLines(between: shape.geometry.outline(lineWidth: shape.style.width))
            if !shape.geometry.isOpen { path.closeSubpath() }
            layer.path = path
            let color = shape.style.ink.color
            layer.strokeColor = UIColor(hex: InkColor.converted(color.hex, from: .light, to: style)).withAlphaComponent(color.cgColor.alpha).cgColor
            layer.lineWidth = shape.style.drawnWidth
        }
        CATransaction.commit()
    }

    /// Open dots where something could join, filled ones where it has.
    func show(anchors: [CGPoint], joined: [CGPoint], zoom: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dots.path = circles(anchors, radius: 3.5 / zoom)
        dots.lineWidth = 1.5 / zoom
        joints.path = circles(joined, radius: 6 / zoom)
        joints.lineWidth = 1.5 / zoom
        CATransaction.commit()
    }

    func clear() {
        show([])
        show(anchors: [], joined: [], zoom: 1)
    }

    private func circles(_ centers: [CGPoint], radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for center in centers { path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) }
        return path
    }
}
