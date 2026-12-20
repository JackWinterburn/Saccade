import UIKit

/// The selected photo or text box, lifted above the ink with handles to move, resize and type.
/// Frames here are in zoomed canvas points, so handles keep their size at every zoom.
final class ItemEditor: UIView, UITextViewDelegate {
    let pageID: UUID
    private(set) var item: Item
    var zoom: CGFloat { didSet { if zoom != oldValue { applyFont() } } }
    /// Called with the finished item after each move, resize or typing session.
    var onCommit: ((Item) -> Void)?
    var onMove: (() -> Void)?

    private let photo = ItemView()
    let textView = UITextView()
    private let mover = HandleView(symbol: "arrow.up.and.down.and.arrow.left.and.right")
    private let resizer = HandleView(symbol: "arrow.up.left.and.arrow.down.right")
    let movePan = UIPanGestureRecognizer()
    let resizePan = UIPanGestureRecognizer()
    private var startFrame = CGRect.zero
    private let pageSize: CGSize
    private let isDark: Bool
    private let photoURL: (String) -> URL

    static let reach: CGFloat = 22

    private let undo: UndoManager
    /// The canvas around it has none to offer.
    override var undoManager: UndoManager? { undo }

    init(undo: UndoManager, item: Item, page: Page, zoom: CGFloat, photoURL: @escaping (String) -> URL) {
        self.undo = undo
        self.item = item
        pageID = page.id
        pageSize = page.size
        isDark = page.isDark
        self.zoom = zoom
        self.photoURL = photoURL
        super.init(frame: .zero)
        layer.borderWidth = 1.5
        layer.borderColor = Theme.uiAccent.cgColor
        if item.kind == .photo {
            addSubview(photo)
            addGestureRecognizer(movePan)
        } else {
            textView.backgroundColor = .clear
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
            textView.isScrollEnabled = false
            textView.clipsToBounds = false
            textView.delegate = self
            textView.text = item.text
            textView.accessibilityLabel = "Text box"
            addSubview(textView)
            addSubview(mover)
            mover.addGestureRecognizer(movePan)
            mover.accessibilityLabel = "Move text box"
        }
        addSubview(resizer)
        resizer.addGestureRecognizer(resizePan)
        resizer.accessibilityLabel = "Resize"
        movePan.addTarget(self, action: #selector(movePanned))
        resizePan.addTarget(self, action: #selector(resizePanned))
        applyFont()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func applyFont() {
        guard item.kind == .text else { return }
        let attributes = TextStyle.attributes(item.fontSize * zoom, isDark: isDark)
        let selection = textView.selectedRange
        textView.attributedText = NSAttributedString(string: item.text, attributes: attributes)
        textView.typingAttributes = attributes
        textView.selectedRange = selection
        textView.tintColor = Theme.uiAccent
    }

    func setFontSize(_ size: CGFloat) {
        item.fontSize = size
        applyFont()
        fitText()
        onCommit?(item)
        onMove?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        textView.frame = bounds
        mover.frame = CGRect(x: -Self.reach * 1.6, y: -Self.reach, width: Self.reach * 2, height: Self.reach * 2)
        resizer.frame = CGRect(x: bounds.maxX - Self.reach, y: bounds.maxY - Self.reach, width: Self.reach * 2, height: Self.reach * 2)
        if item.kind == .photo {
            var shown = item
            shown.frame = CGRect(origin: .zero, size: item.frame.size)
            photo.show(shown, zoom: zoom, isDark: isDark, photoURL: photoURL)
            photo.transform = .identity
            photo.layer.position = .zero
        }
    }

    /// Handles hang over the edge, so they must catch touches outside the bounds.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point) || subviews.contains { $0 is HandleView && $0.frame.contains(point) }
    }

    @objc private func movePanned(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { startFrame = item.frame }
        let shift = pan.translation(in: superview)
        var origin = CGPoint(x: startFrame.minX + shift.x / zoom, y: startFrame.minY + shift.y / zoom)
        // Keep a corner on the page, so nothing can be lost off its edge.
        origin.x = min(max(origin.x, 24 - startFrame.width), pageSize.width - 24)
        origin.y = min(max(origin.y, 24 - startFrame.height), pageSize.height - 24)
        item.frame.origin = origin
        finish(pan)
    }

    @objc private func resizePanned(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { startFrame = item.frame }
        let shift = pan.translation(in: superview)
        let width = min(max(startFrame.width + shift.x / zoom, 40), pageSize.width * 1.5)
        if item.kind == .photo {
            item.frame.size = CGSize(width: width, height: width * startFrame.height / startFrame.width)
        } else {
            item.frame.size.width = width
            fitText()
        }
        finish(pan)
    }

    private func finish(_ pan: UIPanGestureRecognizer) {
        onMove?()
        if pan.state == .ended || pan.state == .cancelled { onCommit?(item) }
    }

    private func fitText() {
        item.frame.size.height = TextStyle.height(item.text, width: item.frame.width, size: item.fontSize)
    }

    func textViewDidChange(_ textView: UITextView) {
        item.text = textView.text
        fitText()
        onMove?()
    }

    func textViewDidEndEditing(_ textView: UITextView) { onCommit?(item) }
}

private final class HandleView: UIView {
    init(symbol: String) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        let dot = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)))
        dot.contentMode = .center
        dot.tintColor = .white
        dot.backgroundColor = Theme.uiAccent
        dot.layer.cornerRadius = 11
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        NSLayoutConstraint.activate([
            dot.centerXAnchor.constraint(equalTo: centerXAnchor), dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 22), dot.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}
