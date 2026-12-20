import UIKit

/// Where every page sits on the canvas, in unscaled canvas points.
struct PageLayout {
    let frames: [CGRect]
    let size: CGSize
    static let gap: CGFloat = 14

    init(pages: [Page], isBoard: Bool) {
        if isBoard {
            let size = pages.first?.size ?? Page.board
            frames = [CGRect(origin: .zero, size: size)]
            self.size = size
            return
        }
        let width = pages.map(\.width).max() ?? Page.a4.width
        var y: CGFloat = 0
        frames = pages.map { page in
            defer { y += page.height + Self.gap }
            return CGRect(x: (width - page.width) / 2, y: y, width: page.width, height: page.height)
        }
        size = CGSize(width: width, height: max(1, y - Self.gap))
    }

    /// The page at a height; a point in a gap belongs to the page above it.
    func index(atY y: CGFloat) -> Int {
        var low = 0, high = frames.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if frames[middle].minY <= y { low = middle } else { high = middle - 1 }
        }
        return max(0, low)
    }

    func indices(in rect: CGRect) -> Range<Int> {
        guard !frames.isEmpty else { return 0..<0 }
        return index(atY: rect.minY)..<(index(atY: rect.maxY) + 1)
    }
}

/// A sheet: its background, highlights, photos and text. Sits beneath the ink.
final class PageView: UIView {
    let page: Page
    private let renderer: PageRenderer
    private let photoURL: (String) -> URL
    private let showsBackground: Bool

    private let base = CALayer()
    private let patch = CALayer()
    private let markLayer = CALayer()
    private let itemLayer = UIView()
    private var itemViews: [UUID: ItemView] = [:]

    private var baseScale: CGFloat = 0
    private var baseTask: Task<Void, Never>?
    private var patchTask: Task<Void, Never>?
    private var patchKey: (CGRect, CGFloat)?
    private var zoom: CGFloat = 1

    /// Lifted onto the canvas for editing, so hidden here.
    var liftedItem: UUID? { didSet { itemViews.forEach { $1.isHidden = $0 == liftedItem } } }

    init(page: Page, isBoard: Bool, renderer: PageRenderer, photoURL: @escaping (String) -> URL) {
        self.page = page
        self.renderer = renderer
        self.photoURL = photoURL
        showsBackground = !isBoard
        super.init(frame: CGRect(origin: .zero, size: page.size))
        isUserInteractionEnabled = false
        if showsBackground {
            backgroundColor = .white
            layer.shadowOpacity = 0.14
            layer.shadowRadius = 5
            layer.shadowOffset = CGSize(width: 0, height: 1)
            layer.shadowPath = CGPath(rect: bounds, transform: nil)
        }
        base.frame = bounds
        let still: [String: CAAction] = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        [base, patch, markLayer].forEach { $0.actions = still; layer.addSublayer($0) }
        markLayer.compositingFilter = "multiplyBlendMode" // like real highlighter ink: the print stays black
        addSubview(itemLayer)
        itemLayer.frame = bounds
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    deinit {
        baseTask?.cancel()
        patchTask?.cancel()
    }

    func show(_ content: PageContent) {
        markLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        for mark in content.marks {
            let shape = CAShapeLayer()
            let path = CGMutablePath()
            mark.rects.forEach { path.addRoundedRect(in: $0.insetBy(dx: -1, dy: -0.5), cornerWidth: 1.5, cornerHeight: 1.5) }
            shape.path = path
            shape.fillColor = UIColor(hex: mark.color.hex).withAlphaComponent(0.55).cgColor
            markLayer.addSublayer(shape)
            if !mark.note.isEmpty, let last = mark.rects.last {
                let tab = CAShapeLayer()
                tab.path = CGPath(roundedRect: CGRect(x: last.maxX + 2, y: last.minY - 1, width: 7, height: 7), cornerWidth: 2, cornerHeight: 2, transform: nil)
                tab.fillColor = Theme.uiAccent.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor
                markLayer.addSublayer(tab)
            }
        }
        let ids = Set(content.items.map(\.id))
        for (id, view) in itemViews where !ids.contains(id) {
            view.removeFromSuperview()
            itemViews[id] = nil
        }
        for item in content.items {
            let view = itemViews[item.id] ?? ItemView()
            if itemViews[item.id] == nil { itemViews[item.id] = view }
            view.show(item, zoom: zoom, photoURL: photoURL)
            view.isHidden = item.id == liftedItem
            itemLayer.addSubview(view)
        }
    }

    /// Sharpens the page for the current zoom. `visible` is in page points.
    func sharpen(zoom: CGFloat, screenScale: CGFloat, visible: CGRect) {
        if abs(self.zoom - zoom) > 0.001 {
            self.zoom = zoom
            itemViews.values.forEach { $0.rescale(zoom) }
        }
        guard showsBackground else { return }
        let wanted = zoom * screenScale
        // About six million pixels covers a whole page at reading size; beyond that only the visible part is redrawn.
        let limit = (6_000_000 / max(1, page.width * page.height)).squareRoot()
        let scale = min(wanted, limit)
        if baseScale == 0 || scale > baseScale * 1.05 || scale < baseScale * 0.5 {
            baseScale = scale
            baseTask?.cancel()
            baseTask = Task { [renderer, page] in
                let image = await renderer.background(page, rect: CGRect(origin: .zero, size: page.size), scale: scale)
                guard !Task.isCancelled, let image else { return }
                base.contents = image
            }
        }
        let area = visible.intersection(bounds)
        guard wanted > limit * 1.1, !area.isNull, area.width > 1, area.height > 1 else {
            patchTask?.cancel()
            patch.contents = nil
            patchKey = nil
            return
        }
        if let patchKey, patchKey.0 == area, patchKey.1 == wanted { return }
        patchKey = (area, wanted)
        patchTask?.cancel()
        patchTask = Task { [renderer, page] in
            let image = await renderer.background(page, rect: area, scale: wanted)
            guard !Task.isCancelled, let image else { return }
            patch.frame = area
            patch.contents = image
        }
    }
}

/// A photo or text box, drawn at the zoomed size and scaled back so it stays sharp.
final class ItemView: UIView {
    private let image = UIImageView()
    private let label = UILabel()
    private(set) var item: Item?
    private var zoom: CGFloat = 1
    private var loaded: (name: String, pixels: CGFloat)?
    private var photoURL: ((String) -> URL)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.anchorPoint = .zero
        image.contentMode = .scaleToFill
        image.backgroundColor = UIColor(white: 0.92, alpha: 1)
        label.numberOfLines = 0
        addSubview(image)
        addSubview(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ item: Item, zoom: CGFloat, photoURL: @escaping (String) -> URL) {
        self.item = item
        self.zoom = zoom
        self.photoURL = photoURL
        apply()
    }

    func rescale(_ zoom: CGFloat) {
        self.zoom = zoom
        apply()
    }

    private func apply() {
        guard let item else { return }
        transform = .identity
        bounds = CGRect(origin: .zero, size: item.frame.size * zoom)
        layer.position = item.frame.origin
        transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
        image.isHidden = item.kind != .photo
        label.isHidden = item.kind != .text
        if item.kind == .text {
            label.attributedText = NSAttributedString(string: item.text, attributes: TextStyle.attributes(item.fontSize * zoom))
            label.frame = CGRect(origin: .zero, size: label.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)))
            label.frame.size.width = bounds.width
        } else {
            image.frame = bounds
            loadPhoto(item)
        }
    }

    private func loadPhoto(_ item: Item) {
        guard let name = item.photo, let url = photoURL?(name) else { return }
        let pixels = min(3000, max(bounds.width, bounds.height) * max(1, traitCollection.displayScale))
        if let loaded, loaded.name == name, loaded.pixels >= pixels * 0.9 { return }
        loaded = (name, pixels)
        Task {
            let result = await Task.detached { PhotoInfo.image(at: url, maxPixels: pixels) }.value
            guard self.item?.photo == name else { return }
            if let result {
                image.image = UIImage(cgImage: result)
                image.backgroundColor = nil
            } else {
                loaded = nil
            }
        }
    }
}
