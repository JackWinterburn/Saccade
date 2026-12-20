import UIKit

/// Selected shapes, with a handle on every corner. Works in zoomed canvas points, so handles keep their size.
final class ShapeEditor: UIView, UIGestureRecognizerDelegate, UITextViewDelegate {
    enum Drag { case move, handle(shape: Int, handle: Int) }

    /// The first is the one that was tapped, which colours and words go to.
    private(set) var shapes: [PlacedShape]
    var zoom: CGFloat
    /// The finger's total movement, in unscaled canvas points.
    var onDrag: ((Drag, CGPoint, UIGestureRecognizer.State) -> Void)?
    /// A tap on one of the shapes.
    var onTap: ((Int) -> Void)?
    let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    private struct Handle { let shape: Int, handle: Int, view: HandleDot }
    private var handles: [Handle] = []
    private let glow = CAShapeLayer(), others = CAShapeLayer()
    private var drag: Drag = .move
    /// Where the finger landed. The pan only starts once it has moved, by when it may have left the handle.
    private var landed = CGPoint.zero

    static let reach: CGFloat = 22

    init(shapes: [PlacedShape], zoom: CGFloat) {
        self.shapes = shapes
        self.zoom = zoom
        super.init(frame: .zero)
        layer.zPosition = 30
        for (halo, strength) in [(others, 0.25), (glow, 0.55)] {
            halo.fillColor = Theme.uiAccent.withAlphaComponent(strength).cgColor
            layer.addSublayer(halo)
        }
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
        tap.addTarget(self, action: #selector(tapped))
        addGestureRecognizer(tap)
        place()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ geometries: [ShapeGeometry]) {
        for (index, geometry) in geometries.enumerated() { shapes[index].geometry = geometry }
        place()
    }

    func change(_ index: Int, _ edit: (inout PlacedShape) -> Void) { edit(&shapes[index]) }

    func place() {
        let box = shapes.reduce(CGRect.null) { $0.union($1.geometry.bounds) }.scaled(zoom).insetBy(dx: -Self.reach * 1.5, dy: -Self.reach * 1.5)
        frame = box
        func local(_ point: CGPoint) -> CGPoint { point * zoom - box.origin }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (halo, shapes) in [(glow, shapes.prefix(1)), (others, shapes.dropFirst())] {
            let path = CGMutablePath()
            for shape in shapes {
                let line = CGMutablePath()
                line.addLines(between: shape.geometry.outline(lineWidth: shape.style.width).map(local))
                if !shape.geometry.isOpen { line.closeSubpath() }
                // Either side of the line and not over it, which would hide the colour being chosen.
                func ribbon(_ width: CGFloat) -> CGPath { line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1) }
                let width = shape.style.drawnWidth * zoom
                path.addPath(ribbon(width + 6).subtracting(ribbon(width)))
            }
            halo.path = path
        }
        CATransaction.commit()
        for handle in handles { handle.view.center = local(shapes[handle.shape].geometry.handles[handle.handle]) }
        placeField()
    }

    // MARK: Typing

    private(set) var field: UITextView?
    var onType: ((String) -> Void)?
    var onTypingEnded: (() -> Void)?
    private let typing = UndoManager()
    private var paperIsDark = false
    /// Undoing while typing takes back letters, not whatever was done to the page before.
    override var undoManager: UndoManager? { typing }

    func beginTyping(isDark: Bool) {
        guard field == nil else { return }
        paperIsDark = isDark
        let field = UITextView()
        field.backgroundColor = .clear
        field.textContainerInset = .zero
        field.textContainer.lineFragmentPadding = 0
        field.isScrollEnabled = false
        field.clipsToBounds = false
        field.tintColor = Theme.uiAccent
        field.accessibilityLabel = "Text in \(shapes[0].geometry.name.lowercased())"
        field.text = shapes[0].record.text
        field.delegate = self
        addSubview(field)
        self.field = field
        pan.isEnabled = false
        handles.forEach { $0.view.isHidden = true }
        placeField()
        field.becomeFirstResponder()
        field.selectedRange = NSRange(location: (field.text as NSString).length, length: 0)
    }

    func endTyping() {
        guard let field else { return }
        self.field = nil
        field.delegate = nil
        field.resignFirstResponder()
        field.removeFromSuperview()
        pan.isEnabled = true
        handles.forEach { $0.view.isHidden = false }
    }

    private func placeField() {
        guard let field else { return }
        let shape = shapes[0], words: String = field.text
        let (size, box) = ShapeText.fitted(words.isEmpty ? "x" : words, size: shape.record.textSize ?? PlacedShape.textSize, in: shape.textArea)
        let attributes = ShapeText.attributes(size * zoom, color: ShapeFill.textColor(on: shape.record.fill, isDark: paperIsDark))
        // Changing the style of letters still being composed, as in Japanese, would end them early.
        if field.markedTextRange == nil {
            let selection = field.selectedRange
            field.textStorage.setAttributes(attributes, range: NSRange(location: 0, length: field.textStorage.length))
            field.selectedRange = selection
        }
        field.typingAttributes = attributes
        field.frame = box.scaled(zoom).offsetBy(dx: -frame.minX, dy: -frame.minY)
    }

    func textViewDidChange(_ textView: UITextView) {
        onType?(textView.text)
        placeField()
    }

    func textViewDidEndEditing(_ textView: UITextView) { onTypingEnded?() }

    // MARK: Touch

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

    @objc private func tapped() {
        guard field == nil else { return }
        let spot = (tap.location(in: self) + frame.origin) / zoom
        if let index = PlacedShape.topmost(at: spot, in: shapes, reach: Self.reach / zoom, inside: true) { onTap?(index) }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gesture === pan else { return true }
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
