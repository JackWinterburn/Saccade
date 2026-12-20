import UIKit

/// The colour inside a shape.
struct ShapeFill: Codable, Hashable, Sendable {
    var hex: String
    /// From barely there to solid.
    var strength = 0.4

    var color: UIColor { UIColor(hex: hex).withAlphaComponent(strength) }

    /// Black or white, whichever can be read on this colour over this paper.
    static func textColor(on fill: ShapeFill?, isDark: Bool) -> UIColor {
        guard let fill else { return UIColor(hex: isDark ? InkColor.white : InkColor.black) }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(hex: fill.hex).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let light = zip([red, green, blue], [0.2126, 0.7152, 0.0722]).map { pow($0 * fill.strength + (isDark ? 0 : 1 - fill.strength), 2.2) * $1 }.reduce(0, +)
        return UIColor(hex: light > 0.22 ? InkColor.black : InkColor.white)
    }
}

/// Words inside a shape: centred, upright, and made smaller if they wouldn't fit.
enum ShapeText {
    static func attributes(_ size: CGFloat, color: UIColor) -> [NSAttributedString.Key: Any] {
        var result = TextStyle.attributes(size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.1
        paragraph.alignment = .center
        result[.paragraphStyle] = paragraph
        result[.foregroundColor] = color
        return result
    }

    static func fitted(_ text: String, size: CGFloat, in area: CGRect) -> (size: CGFloat, frame: CGRect) {
        let longest = text.components(separatedBy: .whitespacesAndNewlines).max { $0.count < $1.count } ?? ""
        var size = size
        func height() -> CGFloat { TextStyle.height(text, width: area.width, size: size) }
        func width() -> CGFloat { (longest as NSString).size(withAttributes: TextStyle.attributes(size)).width }
        while size > 4, height() > area.height + size * 0.3 || width() > area.width { size *= 0.94 }
        let tall = height()
        return (size, CGRect(x: area.minX, y: area.midY - tall / 2, width: area.width, height: tall))
    }
}

extension ShapeGeometry {
    /// The largest upright box around the middle that stays inside the line, in proportion to the shape.
    func textArea(lineWidth: CGFloat) -> CGRect {
        let path = CGMutablePath(), box = bounds, middle = center
        path.addLines(between: outline(lineWidth: 1))
        path.closeSubpath()
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<10 {
            let scale = (low + high) / 2, w = box.width * scale / 2, h = box.height * scale / 2
            let edge = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)] as [(CGFloat, CGFloat)]
            if edge.allSatisfy({ path.contains(CGPoint(x: middle.x + $0.0 * w, y: middle.y + $0.1 * h)) }) { low = scale } else { high = scale }
        }
        let area = CGRect(x: middle.x - box.width * low / 2, y: middle.y - box.height * low / 2, width: box.width * low, height: box.height * low)
        return area.insetBy(dx: min(5 + lineWidth / 2, area.width * 0.3), dy: min(3 + lineWidth / 2, area.height * 0.3))
    }
}

extension PlacedShape {
    static let textSize: CGFloat = 14

    var hasText: Bool { record.text?.isEmpty == false }
    var isDecorated: Bool { !geometry.isOpen && (record.fill != nil || hasText) }

    var textArea: CGRect { geometry.textArea(lineWidth: style.drawnWidth) }

    var fillPath: CGPath {
        let path = CGMutablePath()
        path.addLines(between: geometry.outline(lineWidth: style.width))
        path.closeSubpath()
        return path
    }

    /// For thumbnails and export.
    func drawDecor(isDark: Bool, in context: CGContext) {
        if let fill = record.fill {
            context.addPath(fillPath)
            context.setFillColor(fill.color.cgColor)
            context.fillPath()
        }
        if hasText, let text = record.text {
            let (size, frame) = ShapeText.fitted(text, size: record.textSize ?? Self.textSize, in: textArea)
            (text as NSString).draw(with: frame, options: .usesLineFragmentOrigin,
                                    attributes: ShapeText.attributes(size, color: ShapeFill.textColor(on: record.fill, isDark: isDark)), context: nil)
        }
    }
}

/// The colour and words of one shape on the page. In page points, like everything else on a `PageView`.
final class ShapeDecorView: UIView {
    private let fill = CAShapeLayer()
    private let label = UILabel()
    private var zoom: CGFloat = 1
    private var frameInPage = CGRect.zero
    private var text: (String, CGFloat, UIColor)?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.anchorPoint = .zero
        layer.addSublayer(fill)
        label.numberOfLines = 0
        label.layer.anchorPoint = .zero
        addSubview(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// `shift` takes the shape from canvas points to page points. `isTyping` leaves out the words, which are in a text
    /// field on top while they change.
    func show(_ shape: PlacedShape, shift: CGPoint, zoom: CGFloat, scale: CGFloat, isDark: Bool, isTyping: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.setAffineTransform(CGAffineTransform(translationX: shift.x, y: shift.y))
        fill.path = shape.record.fill == nil ? nil : shape.fillPath
        fill.fillColor = shape.record.fill?.color.cgColor
        fill.contentsScale = scale
        CATransaction.commit()
        if shape.hasText, !isTyping, let words = shape.record.text {
            let (size, frame) = ShapeText.fitted(words, size: shape.record.textSize ?? PlacedShape.textSize, in: shape.textArea)
            frameInPage = frame.offsetBy(dx: shift.x, dy: shift.y)
            text = (words, size, ShapeFill.textColor(on: shape.record.fill, isDark: isDark))
        } else {
            text = nil
        }
        rescale(zoom)
    }

    /// Set at its size on screen and scaled back, so it stays sharp.
    func rescale(_ zoom: CGFloat) {
        self.zoom = zoom
        label.isHidden = text == nil
        guard let (words, size, color) = text else { return }
        label.transform = .identity
        label.attributedText = NSAttributedString(string: words, attributes: ShapeText.attributes(size * zoom, color: color))
        label.bounds = CGRect(origin: .zero, size: frameInPage.size * zoom)
        label.layer.position = frameInPage.origin
        label.transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
    }
}
