import PencilKit

extension PKStroke {
    /// Ties a stroke to the record of the shape it draws.
    var shapeID: Int64 { Int64((path.creationDate.timeIntervalSinceReferenceDate * 1000).rounded()) }
}

/// How a shape is drawn: which ink, and how thick.
struct ShapeStyle {
    var ink: PKInk
    /// Every point of the shape is this one, somewhere else.
    private var sample: PKStrokePoint

    /// What PencilKit is told.
    var width: CGFloat { sample.size.width }
    /// What it draws, which isn't the same: pens reach nothing at all by a width of 2. Measured from its pictures.
    var drawnWidth: CGFloat {
        get {
            switch ink.inkType {
            case .pen, .monoline, .fountainPen: max(width * 2 - 4, 0.25)
            case .pencil: width * 1.25
            default: width
            }
        }
        set {
            switch ink.inkType {
            case .pen, .monoline, .fountainPen: setWidth(newValue / 2 + 2)
            case .pencil: setWidth(newValue / 1.25)
            default: setWidth(newValue)
            }
        }
    }
    var hex: String { ink.color.hex }

    /// Keeps what makes a highlighter see-through.
    mutating func setColor(_ hex: String) { ink = PKInk(ink.inkType, color: UIColor(hex: hex).withAlphaComponent(ink.color.cgColor.alpha)) }

    private mutating func setWidth(_ width: CGFloat) {
        let factor = width / sample.size.width
        sample = PKStrokePoint(location: .zero, timeOffset: 0, size: sample.size * factor, opacity: sample.opacity, force: sample.force,
                               azimuth: sample.azimuth, altitude: sample.altitude, secondaryScale: sample.secondaryScale / factor)
    }

    /// PencilKit's idea of a width depends on the pen. These are measured from strokes drawn at an even pace, and only
    /// stand in until there is a real stroke to copy.
    init(_ tool: PKInkingTool) {
        ink = tool.ink
        let factor: CGFloat
        switch tool.inkType {
        case .pen: factor = 1.32
        case .monoline: factor = 1.8
        case .pencil: factor = 0.49
        case .marker: factor = 0.667
        default: factor = 1.03
        }
        let width = tool.width * factor
        sample = PKStrokePoint(location: .zero, timeOffset: 0, size: CGSize(width: width, height: width), opacity: tool.inkType == .pencil ? 0.2 : 1,
                               force: 0, azimuth: tool.inkType == .marker ? -.pi : .pi / 2, altitude: .pi / 2, secondaryScale: 1 / width)
    }

    /// The style of a stroke already on the page: its middling width, away from ends that taper.
    init?(_ stroke: PKStroke) {
        let points = stroke.path.sorted { $0.size.width < $1.size.width }
        guard !points.isEmpty else { return nil }
        ink = stroke.ink
        let middle = points[points.count / 2], opacity = points.map(\.opacity).sorted()[points.count / 2]
        sample = PKStrokePoint(location: .zero, timeOffset: 0, size: middle.size, opacity: opacity, force: middle.force, azimuth: middle.azimuth,
                               altitude: middle.altitude, secondaryScale: middle.secondaryScale)
    }

    func stroke(_ geometry: ShapeGeometry, id: Int64) -> PKStroke {
        let points = geometry.spline(lineWidth: width).enumerated().map { index, location in
            sample.neat(at: index, location: location)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: Shape.date(id)))
    }
}

/// Remembers how heavily each pen has been used, so a shape matches the handwriting around it.
struct PenMemory {
    private struct Pen: Hashable { let ink: String, width: CGFloat }
    private var styles: [Pen: ShapeStyle] = [:]

    mutating func learn(_ stroke: PKStroke, from tool: PKInkingTool) {
        styles[Pen(ink: tool.inkType.rawValue, width: tool.width)] = ShapeStyle(stroke)
    }

    func style(for tool: PKInkingTool) -> ShapeStyle {
        guard var style = styles[Pen(ink: tool.inkType.rawValue, width: tool.width)] else { return ShapeStyle(tool) }
        style.ink = PKInk(style.ink.inkType, color: tool.color)
        return style
    }
}

/// A shape as it now stands on the canvas, in unscaled canvas points.
struct PlacedShape {
    var record: Shape
    var geometry: ShapeGeometry
    var style: ShapeStyle

    func touches(_ other: PlacedShape) -> Bool {
        func meets(_ a: ShapeGeometry, _ b: ShapeGeometry) -> Bool { a.tips.contains { tip in b.anchors.contains { $0.distance(to: tip) < 0.75 } } }
        return meets(geometry, other.geometry) || meets(other.geometry, geometry)
    }

    /// Whole strokes only: once part of one is rubbed out, what's left is plain ink.
    static func find(in strokes: [PKStroke], records: [Shape]) -> [PlacedShape] {
        guard !records.isEmpty else { return [] }
        let records = Dictionary(records.map { ($0.id, $0) }) { first, _ in first }
        var seen: [Int64: Int] = [:]
        for stroke in strokes { seen[stroke.shapeID, default: 0] += 1 }
        return strokes.compactMap { stroke in
            guard let record = records[stroke.shapeID], seen[record.id] == 1, stroke.mask == nil, let style = ShapeStyle(stroke) else { return nil }
            return PlacedShape(record: record, geometry: record.geometry.applying(stroke.transform), style: style)
        }
    }

    /// The one whose outline is closest, or failing that the smallest one around the point.
    static func topmost(at point: CGPoint, in shapes: [PlacedShape], reach: CGFloat, inside: Bool) -> Int? {
        let away = shapes.map { $0.geometry.distance(to: point) }
        if let near = shapes.indices.min(by: { away[$0] < away[$1] }), away[near] < reach { return near }
        guard inside else { return nil }
        func area(_ index: Int) -> CGFloat { shapes[index].geometry.bounds.width * shapes[index].geometry.bounds.height }
        return shapes.indices.filter { shapes[$0].geometry.isHit(at: point, reach: 0, inside: true) }.min { area($0) < area($1) }
    }

    /// The shapes joined to this one, itself included. Being in the same group isn't enough: a piece carried away with
    /// the lasso has left.
    static func joined(to id: Int64, in shapes: [PlacedShape]) -> [PlacedShape] {
        guard let first = shapes.first(where: { $0.record.id == id }) else { return [] }
        return connected([first], in: shapes.filter { $0.record.group == first.record.group })
    }

    static func connected(_ start: [PlacedShape], in shapes: [PlacedShape]) -> [PlacedShape] {
        var result = start, rest = shapes.filter { shape in !start.contains { $0.record.id == shape.record.id } }
        while let index = rest.firstIndex(where: { shape in result.contains { $0.touches(shape) } }) { result.append(rest.remove(at: index)) }
        return result
    }
}
