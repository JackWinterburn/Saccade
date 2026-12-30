import ImageIO
import PDFKit
import PencilKit
import UIKit
import UniformTypeIdentifiers

extension PDFPage {
    /// Size as displayed, after the crop box and rotation.
    var displaySize: CGSize {
        let box = bounds(for: .cropBox)
        return rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// From PDF page space to page points with the origin at the top left.
    var displayTransform: CGAffineTransform {
        transform(for: .cropBox).concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: displaySize.height))
    }

    /// Draws into a context whose origin is the top left of the page.
    func drawUpright(in context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: displaySize.height)
        context.scaleBy(x: 1, y: -1)
        draw(with: .cropBox, to: context)
        context.restoreGState()
    }
}

/// Draws page backgrounds off the main thread from its own copy of the PDF.
actor PageRenderer {
    private let data: Data?
    private lazy var pdf: PDFDocument? = data.flatMap(PDFDocument.init(data:))

    init(pdf: Data?) { data = pdf }

    /// Renders `rect` of a page at `scale` pixels per page point.
    func background(_ page: Page, rect: CGRect, scale: CGFloat) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return Self.bitmap(size: rect.size * scale) { context in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            Self.drawBackground(page, pdf: page.pdfIndex.flatMap { self.pdf?.page(at: $0) }, clip: rect, in: context)
        }
    }

    /// A small picture of a page with everything on it.
    func snapshot(_ page: Page, _ content: PageContent, _ drawing: PKDrawing?, width: CGFloat,
                  photo: @Sendable (String) -> URL) -> CGImage? {
        var rect = Self.snapshotRect(page, content, drawing)
        // A board's picture is the shape of the library's cards, which would otherwise cut its sides off.
        if page.size.width >= Page.board.width {
            rect = rect.insetBy(dx: -max(0, rect.height * 0.8 - rect.width) / 2, dy: -max(0, rect.width / 0.8 - rect.height) / 2)
        }
        let scale = width / rect.width
        return Self.bitmap(size: rect.size * scale) { context in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            Self.drawBackground(page, pdf: page.pdfIndex.flatMap { self.pdf?.page(at: $0) }, clip: rect, in: context)
            Self.drawContent(content, drawing, on: page, clip: rect, inkScale: scale, photo: photo, in: context)
        }
    }

    /// Whiteboards are mostly empty, so show only the part in use.
    static func snapshotRect(_ page: Page, _ content: PageContent, _ drawing: PKDrawing?) -> CGRect {
        let full = CGRect(origin: .zero, size: page.size)
        guard page.size.width >= Page.board.width else { return full }
        var used = content.items.reduce(CGRect.null) { $0.union($1.frame) }
        if let drawing, !drawing.strokes.isEmpty { used = used.union(drawing.bounds) }
        if used.isNull { used = CGRect(x: full.midX - 300, y: full.midY - 400, width: 600, height: 800) }
        return used.insetBy(dx: -40, dy: -40).intersection(full)
    }

    /// Runs `draw` in a white bitmap with UIKit's top-left origin.
    static func bitmap(size: CGSize, draw: (CGContext) -> Void) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        return context.makeImage()
    }

    // MARK: Drawing, shared by the canvas, thumbnails and export

    static func drawBackground(_ page: Page, pdf: PDFPage?, clip: CGRect, in context: CGContext) {
        if let pdf {
            pdf.drawUpright(in: context)
            return
        }
        context.setFillColor(page.paperColor.cgColor)
        context.fill(clip)
        drawLines(page, clip: clip, in: context)
    }

    /// What's printed on the paper, if anything.
    static func drawLines(_ page: Page, clip: CGRect, in context: CGContext) {
        let step = page.spacing
        // None right at the bottom, where the edge of the page is already a line.
        let area = clip.intersection(CGRect(x: 0, y: 0, width: page.width, height: page.height - step / 3))
        // Lines below one pixel only turn the page grey.
        guard !area.isNull, abs(context.ctm.a) * step >= 4 else { return }
        let rows = stride(from: max(step, (area.minY / step).rounded(.down) * step), to: area.maxY, by: step)
        let columns = stride(from: max(step, (area.minX / step).rounded(.down) * step), to: area.maxX, by: step)
        context.setStrokeColor(page.lineColor.cgColor)
        context.setFillColor(page.lineColor.cgColor)
        context.setLineWidth(0.6)
        switch page.paper {
        case .plain:
            break
        case .ruled:
            let heading: CGFloat = page.lineHeight == nil ? 3 : 2 // clear space at the top
            for y in rows where y >= step * heading - 0.01 {
                context.strokeLineSegments(between: [CGPoint(x: area.minX, y: y), CGPoint(x: area.maxX, y: y)])
            }
        case .grid:
            for y in rows { context.strokeLineSegments(between: [CGPoint(x: area.minX, y: y), CGPoint(x: area.maxX, y: y)]) }
            for x in columns { context.strokeLineSegments(between: [CGPoint(x: x, y: area.minY), CGPoint(x: x, y: area.maxY)]) }
        case .dots:
            for y in rows { for x in columns { context.fillEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)) } }
        }
    }

    static func drawContent(_ content: PageContent, _ drawing: PKDrawing?, on page: Page, clip: CGRect, inkScale: CGFloat,
                            photo: (String) -> URL, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.multiply)
        for mark in content.marks {
            context.setFillColor(UIColor(hex: mark.color.hex).withAlphaComponent(0.55).cgColor)
            mark.rects.forEach { context.fill($0) }
        }
        context.restoreGState()
        for item in content.items where item.kind == .photo {
            if let name = item.photo, let image = PhotoInfo.image(at: photo(name), maxPixels: max(item.frame.width, item.frame.height) * inkScale) {
                UIImage(cgImage: image).draw(in: item.frame)
            }
        }
        for shape in PlacedShape.find(in: drawing?.strokes ?? [], records: content.shapes) where shape.isDecorated {
            shape.drawDecor(isDark: page.isDark, in: context)
        }
        for item in content.items where item.kind == .text {
            (item.text as NSString).draw(with: item.frame, options: [.usesLineFragmentOrigin], attributes: TextStyle.attributes(item.fontSize, isDark: page.isDark), context: nil)
        }
        if let drawing, !drawing.strokes.isEmpty {
            let area = drawing.bounds.intersection(clip)
            guard !area.isNull, !area.isEmpty else { return }
            // Ink would flip with the system's dark mode. Paper doesn't, so always draw it as light.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                drawing.image(from: area, scale: max(1, inkScale)).draw(in: area)
            }
        }
    }
}

extension Page {
    var paperColor: UIColor { isDark ? .black : .white }
    var lineColor: UIColor { isDark ? UIColor(white: 0.24, alpha: 1) : UIColor(red: 0.80, green: 0.81, blue: 0.84, alpha: 1) }
}

/// Keeps ink readable when the paper under it changes colour.
enum InkColor {
    static let black = "17211E", white = "FFFFFF"

    /// What a colour should become on this paper, or nil if it can be read as it is. Black and white swap; other
    /// colours stay, unless they are so dark that they would vanish into black.
    static func adapted(_ hex: String, toDark isDark: Bool) -> String? {
        let value = UInt32(hex, radix: 16) ?? 0
        let parts = [value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF].map { Double($0) / 255 }
        let light = zip(parts, [0.2126, 0.7152, 0.0722]).map { pow($0, 2.2) * $1 }.reduce(0, +)
        let high = parts.max() ?? 0, isGrey = high - (parts.min() ?? 0) < 0.15
        guard isDark else { return isGrey && light > 0.75 ? black : nil }
        guard light < 0.05 else { return nil }
        if isGrey { return white }
        // As bright as it goes, and a little paler: pure blue is hard to read on black.
        return parts.map { String(format: "%02X", Int((($0 / high) * 0.6 + 0.4) * 255)) }.joined()
    }

    /// How PencilKit shows a colour in dark mode, where it's left to turn black white by itself, or the other way round.
    static func converted(_ hex: String, from old: UIUserInterfaceStyle, to new: UIUserInterfaceStyle) -> String {
        old == new ? hex : PKInkingTool.convertColor(UIColor(hex: hex), from: old, to: new).hex
    }
}

extension PKDrawing {
    func adapted(toDark isDark: Bool) -> PKDrawing {
        PKDrawing(strokes: strokes.map { stroke in
            guard let hex = InkColor.adapted(stroke.ink.color.hex, toDark: isDark) else { return stroke }
            var stroke = stroke
            stroke.ink = PKInk(stroke.ink.inkType, color: UIColor(hex: hex).withAlphaComponent(stroke.ink.color.cgColor.alpha))
            return stroke
        })
    }
}

extension CGImage {
    /// The colour along the top edge, for carrying a page's background past its end.
    var topColor: UIColor? {
        guard let row = cropping(to: CGRect(x: 0, y: 0, width: width, height: 1)) else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(row, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }
}

extension UIColor {
    var isDark: Bool {
        var white: CGFloat = 1
        getWhite(&white, alpha: nil)
        return white < 0.5
    }
}

enum TextStyle {
    /// Avenir Next scales evenly, unlike the system font, so lines break in the same place at every zoom.
    static func attributes(_ size: CGFloat, isDark: Bool = false) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.1
        return [
            .font: UIFont(name: "AvenirNext-Regular", size: size) ?? .systemFont(ofSize: size),
            .foregroundColor: UIColor(hex: isDark ? InkColor.white : InkColor.black),
            .paragraphStyle: paragraph,
        ]
    }

    static func height(_ text: String, width: CGFloat, size: CGFloat) -> CGFloat {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + "x" : text
        let bounds = (sample as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                       options: .usesLineFragmentOrigin, attributes: attributes(size), context: nil)
        return ceil(bounds.height) + 2
    }
}

struct PhotoInfo {
    var size: CGSize
    var pathExtension: String

    /// `nil` when the data isn't an image.
    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        let turned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        pathExtension = (CGImageSourceGetType(source) as String?).flatMap(UTType.init)?.preferredFilenameExtension ?? "img"
    }

    /// Decodes no more pixels than needed, so a page of large photos stays light.
    static func image(at url: URL, maxPixels: CGFloat) -> CGImage? {
        guard let data = try? LibraryDisk.read(url), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixels),
        ] as CFDictionary)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let value = UInt32(hex, radix: 16) ?? 0
        self.init(red: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let byte = { (value: CGFloat) in Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
