import SwiftUI
import UIKit

/// The notes as lights, with lines between those that are linked. Everything in it can also be reached with the arrow keys and
/// with VoiceOver, and the list has all of it in words.
struct GraphCanvas: View {
    let model: GraphModel
    let onOpen: (NoteGraph.Node) -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityDifferentiateWithoutColor) private var usesShapes
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Read here and not while drawing, or a change wouldn't be noticed.
        let picture = GraphPicture(model, usesShapes: usesShapes, hasMoreContrast: contrast == .increased, isDark: scheme == .dark)
        Canvas { context, size in picture.draw(in: &context, size) }
            .accessibilityChildren { stops(picture) }
            .accessibilityLabel("Graph")
            .overlay { GraphTouches(model: model, onOpen: { open($0) }).accessibilityHidden(true) }
            .background(Theme.paper)
            .clipped()
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .overlay { if isFocused { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink, lineWidth: 3).padding(2).allowsHitTesting(false) } }
            .onKeyPress(.upArrow) { go(.up) }
            .onKeyPress(.downArrow) { go(.down) }
            .onKeyPress(.leftArrow) { go(.left) }
            .onKeyPress(.rightArrow) { go(.right) }
            .onKeyPress(.return) { confirm() }
            .onKeyPress(.escape) {
                guard model.isLinking else { return .ignored }
                model.stopLinking()
                return .handled
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { model.resize($0) }
    }

    private func go(_ way: GraphModel.Direction) -> KeyPress.Result {
        model.go(way)
        return .handled
    }

    /// Links to the note the arrow keys are on, or opens the chosen one.
    private func confirm() -> KeyPress.Result {
        if model.isLinking { if let aim = model.aim { model.choose(aim) } } else if let chosen = model.chosen { open(chosen) }
        return .handled
    }

    private func open(_ id: UUID) { if let node = model.graph[id] { onOpen(node) } }

    /// Where VoiceOver, Switch Control and Voice Control find each note.
    private func stops(_ picture: GraphPicture) -> some View {
        ZStack {
            ForEach(picture.lights) { light in
                Color.clear
                    .frame(width: 44, height: 44)
                    .accessibilityElement()
                    .accessibilityLabel(model.words(for: light.node))
                    .accessibilityHint(model.isLinking && !light.isChosen ? "Links to it" : "Shows its links")
                    .accessibilityAddTraits(light.isChosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { model.choose(light.id) }
                    .accessibilityAction(named: "Open") { onOpen(light.node) }
                    .position(light.at)
            }
        }
    }
}

/// One moment of the graph, ready to be drawn.
private struct GraphPicture {
    struct Light: Identifiable {
        let node: NoteGraph.Node
        let at: CGPoint
        /// Where it is when it isn't trembling, which is what its name goes by.
        let rest: CGPoint
        let color: Color
        /// Across.
        let size: CGFloat
        let links: Int
        let isLit: Bool
        let isChosen: Bool
        let isAimed: Bool
        let isNear: Bool
        let nameIsAbove: Bool
        var id: UUID { node.id }
        /// Out to the ring around a chosen one.
        var edge: CGFloat { size / 2 + (isChosen || isAimed ? 8 : 0) }
    }

    struct Line {
        let from: CGPoint, to: CGPoint
        /// From the chosen note.
        let isHot: Bool
        let isLit: Bool
    }

    let lights: [Light]
    private let lines: [Line]
    private let usesShapes: Bool
    private let hasMoreContrast: Bool
    private let isDark: Bool

    @MainActor init(_ model: GraphModel, usesShapes: Bool, hasMoreContrast: Bool, isDark: Bool) {
        (self.usesShapes, self.hasMoreContrast, self.isDark) = (usesShapes, hasMoreContrast, isDark)
        let graph = model.graph, chosen = model.chosen, near = Set(chosen.map(graph.linked) ?? [])
        let chosenY = chosen.flatMap(model.restingPlace)?.y ?? 0
        var places: [UUID: CGPoint] = [:], colors: [GraphModel.Group: Color] = [:]
        lights = model.shown.compactMap { node in
            guard let place = model.place(of: node.id) else { return nil }
            let at = model.onScreen(place), group = model.group(of: node), links = graph.count(of: node.id)
            places[node.id] = at
            let color = colors[group] ?? model.color(of: group)
            colors[group] = color
            // The chosen one swells a little.
            let size = (12 + CGFloat(min(links, 8)) * 2) * min(max(model.scale, 0.5), 1.4) * (node.id == chosen ? 1.3 : 1)
            return Light(node: node, at: at, rest: model.restingPlace(of: node.id).map(model.onScreen) ?? at, color: color, size: size, links: links,
                         isLit: model.isLit(node.id), isChosen: node.id == chosen, isAimed: node.id == model.aim, isNear: near.contains(node.id), nameIsAbove: (model.restingPlace(of: node.id) ?? place).y < chosenY - 40)
        }
        lines = graph.lines.compactMap { ends in
            guard let from = places[ends.a], let to = places[ends.b] else { return nil }
            return Line(from: from, to: to, isHot: chosen.map(ends.has) == true, isLit: model.isLit(ends.a) && model.isLit(ends.b))
        }
    }

    func draw(in context: inout GraphicsContext, _ size: CGSize) {
        let window = CGRect(origin: .zero, size: size), seen = lights.filter { window.insetBy(dx: -100, dy: -60).contains($0.at) }
        // The chosen note's lines go over the rest.
        for (isHot, isLit) in [(false, false), (false, true), (true, false), (true, true)] {
            var path = Path()
            for line in lines where line.isHot == isHot && line.isLit == isLit {
                path.move(to: line.from)
                path.addLine(to: line.to)
            }
            let color = isHot ? Theme.inkTwo : hasMoreContrast ? Theme.edge : isLit ? Theme.line : Theme.hairline
            context.stroke(path, with: .color(color), lineWidth: isHot ? 2 : 1)
        }
        if !usesShapes { for light in seen { glow(light, in: &context) } }
        for light in seen { fill(light, in: &context) }
        names(of: seen, in: &context, window)
    }

    /// Every light glows. Those linked to the chosen one are brighter, and it's the brightest.
    private func glow(_ light: Light, in context: inout GraphicsContext) {
        let reach = light.size * (light.isChosen ? 2.8 : light.isNear ? 2.2 : 1.9)
        let strength = (isDark ? 0.55 : 0.38) * (light.isChosen ? 1.6 : light.isNear ? 1.3 : 1)
        let stops = [(0.2, 1.0), (0.35, 0.55), (0.55, 0.22), (0.78, 0.06), (1, 0)].map { Gradient.Stop(color: light.color.opacity(strength * $0.1), location: $0.0) }
        context.fill(Path(ellipseIn: CGRect(center: light.at, side: reach * 2)), with: .radialGradient(Gradient(stops: stops), center: light.at, startRadius: 0, endRadius: reach))
    }

    private func fill(_ light: Light, in context: inout GraphicsContext) {
        let shape = usesShapes ? light.node.kind.shape(center: light.at, size: light.size * 1.1) : Path(ellipseIn: CGRect(center: light.at, side: light.size))
        // So that no line is seen through it.
        context.fill(shape, with: .color(Theme.paper))
        if usesShapes {
            context.fill(shape, with: .color(light.color))
        } else {
            let core = light.color.mix(with: .white, by: isDark ? 0.9 : 0.65)
            context.fill(shape, with: .radialGradient(Gradient(stops: [.init(color: core, location: 0), .init(color: light.color, location: 0.62)]), center: light.at, startRadius: 0, endRadius: light.size / 2))
        }
        if light.isChosen || light.isAimed {
            let ring = Path(ellipseIn: CGRect(center: light.at, side: light.size + 14))
            context.stroke(ring, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2, dash: light.isChosen ? [] : [4, 4]))
        }
    }

    /// The chosen note's name, then its links', then the most linked. Each goes on the other side of its light if there's something
    /// in the way. Any that would still run into another waits until there's more room, which zooming in makes.
    private func names(of seen: [Light], in context: inout GraphicsContext, _ window: CGRect) {
        func rank(_ light: Light) -> Int { light.isChosen ? 0 : light.isAimed ? 1 : light.isNear ? 2 : light.isLit ? 3 : 4 }
        let order = seen.sorted { (rank($0), -$0.links, $0.id.uuidString) < (rank($1), -$1.links, $1.id.uuidString) }
        let lights = seen.map { ($0.id, CGRect(center: $0.rest, side: $0.edge * 2)) }
        // The zoom buttons are over the corner.
        var taken = [CGRect(x: window.maxX - 68, y: window.maxY - 156, width: 68, height: 156)]
        var placed: [(GraphicsContext.ResolvedText, CGRect)] = []
        for light in order.prefix(400) {
            let title = light.node.title.count > 30 ? light.node.title.prefix(29).trimmingCharacters(in: .whitespaces) + "…" : light.node.title
            let words = context.resolve(Text(title).font(.kit(.description, weight: light.isChosen ? .semibold : nil)).foregroundStyle(light.isLit ? Theme.ink : Theme.inkThree))
            let size = words.measure(in: CGSize(width: 1000, height: 200)), away = light.edge + 5 + size.height / 2
            let width = size.width + 10, mustShow = light.isChosen || light.isAimed
            // One that has to be there can also go to the left or right, or right beside its light.
            var sides = (mustShow ? [0, -0.4, 0.4] : [0]).flatMap { along in
                (light.nameIsAbove ? [-away, away] : [away, -away]).map { down in
                    let left = light.rest.x + width * (along - 0.5)
                    // Moved along rather than cut off at the side, as long as its light can be seen.
                    let x = window.contains(light.rest) ? max(min(left, window.maxX - width - 2), window.minX + 2) : left
                    return CGRect(x: x, y: light.rest.y + down - size.height / 2, width: width, height: size.height)
                }
            }
            if mustShow {
                let beside = [light.rest.x + light.edge + 3, light.rest.x - light.edge - 3 - width].map { CGRect(x: $0, y: light.rest.y - size.height / 2, width: width, height: size.height) }
                sides += beside.filter(window.contains)
            }
            func covered(_ box: CGRect) -> Int { taken.count(where: box.intersects) + lights.count { $0.0 != light.id && $0.1.intersects(box) } }
            // Where there's no free place for it, it covers as little as it can.
            let free = sides.first { covered($0) == 0 } ?? (mustShow ? sides.min { covered($0) < covered($1) } : nil)
            guard let box = free, box.intersects(window) else { continue }
            taken.append(box)
            // It goes along with its light.
            placed.append((words, box.offsetBy(dx: light.at.x - light.rest.x, dy: light.at.y - light.rest.y)))
        }
        // Soft at the edges, or it would cut straight across a glow.
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 3))
            for (_, box) in placed { layer.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(Theme.paper)) }
        }
        for (words, box) in placed { context.draw(words, at: box.center) }
    }
}

private extension CGRect {
    init(center: CGPoint, side: CGFloat) { self.init(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side) }
}

// MARK: - Colours and shapes

extension NoteGraph.Kind {
    var color: Color {
        switch self {
        case .document: NoteKind.document.color
        case .notebook: NoteKind.notebook.color
        case .whiteboard: NoteKind.whiteboard.color
        case .pdf: NoteKind.pdf.color
        case .database: Color(Theme.uiDatabase)
        }
    }

    /// In place of a light, for people who can't go by its colour.
    func shape(center: CGPoint, size: CGFloat) -> Path {
        let half = size / 2, box = CGRect(center: center, side: size)
        switch self {
        case .document: return Path(ellipseIn: box)
        case .notebook: return Path(roundedRect: box.insetBy(dx: size * 0.06, dy: size * 0.06), cornerRadius: size * 0.12)
        case .whiteboard: return Self.polygon([(0, -1.15), (1.15, 0), (0, 1.15), (-1.15, 0)], center, half)
        case .pdf: return Self.polygon([(0, -1.1), (1.15, 0.9), (-1.15, 0.9)], center, half)
        case .database:
            let arm = 0.38
            return Self.polygon([(-arm, -1), (arm, -1), (arm, -arm), (1, -arm), (1, arm), (arm, arm), (arm, 1), (-arm, 1), (-arm, arm), (-1, arm), (-1, -arm), (-arm, -arm)], center, half)
        }
    }

    private static func polygon(_ corners: [(CGFloat, CGFloat)], _ center: CGPoint, _ half: CGFloat) -> Path {
        var path = Path()
        path.addLines(corners.map { CGPoint(x: center.x + $0.0 * half, y: center.y + $0.1 * half) })
        path.closeSubpath()
        return path
    }
}

extension GraphModel {
    func color(of group: Group) -> Color {
        switch group {
        case .kind(let kind): kind.color
        case .folder(let id): (library.tree[id]?.color ?? .gray).color
        case .databases: Color(Theme.uiDatabase)
        }
    }

    func name(of group: Group) -> String {
        switch group {
        case .kind(let kind): kind.plural
        case .folder(let id): library.tree[id]?.name ?? "Unsorted"
        case .databases: "Databases"
        }
    }

    /// What kind of note it is and where.
    func detail(of node: NoteGraph.Node) -> String {
        node.kind == .database ? node.kind.name : "\(node.kind.name) in \(library.tree[node.folder]?.name ?? "Unsorted")"
    }

    /// All there is to say about one, for VoiceOver.
    func words(for node: NoteGraph.Node) -> String { "\(node.title), \(detail(of: node)), \(Self.links(graph.count(of: node.id)))" }

    static func links(_ count: Int) -> String { count == 0 ? "No links yet" : count == 1 ? "1 link" : "\(count) links" }
}

/// The dot of a colour beside words, or its shape.
struct GraphDot: View {
    let color: Color
    var kind: NoteGraph.Kind?
    var isOn = true
    @Environment(\.accessibilityDifferentiateWithoutColor) private var usesShapes

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let shape = usesShapes && kind != nil ? kind!.shape(center: middle, size: 12) : Path(ellipseIn: CGRect(center: middle, side: isOn ? 12 : 10))
            if isOn { context.fill(shape, with: .color(color)) } else { context.stroke(shape, with: .color(color), lineWidth: 2) }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

// MARK: - Fingers, pointer and trackpad

/// Taps, drags, pinches and scrolling. SwiftUI's own gestures can't tell a trackpad's scroll from a drag.
private struct GraphTouches: UIViewRepresentable {
    let model: GraphModel
    let onOpen: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), coordinator = context.coordinator
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan))
        pan.allowedScrollTypesMask = .all
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch))
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap))
        // Doesn't hold up the single tap, which chooses the note that this opens.
        let twice = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapTwice))
        twice.numberOfTapsRequired = 2
        let hover = UIHoverGestureRecognizer(target: coordinator, action: #selector(Coordinator.hover))
        for recogniser in [pan, pinch, tap, twice, hover] {
            recogniser.delegate = coordinator
            view.addGestureRecognizer(recogniser)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onOpen = onOpen }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let model: GraphModel
        var onOpen: (UUID) -> Void = { _ in }
        private var isDragging = false
        private var last = CGPoint.zero
        /// Where the pointer was, while it's over the graph.
        private var pointer: CGPoint?

        init(_ model: GraphModel) { self.model = model }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            let place = pan.location(in: pan.view), moved = pan.translation(in: pan.view)
            switch pan.state {
            case .began:
                last = .zero
                // From where the finger came down, and not where it had got to when this began. Scrolling never drags a note.
                if pan.numberOfTouches == 1, !model.isLinking, let id = model.light(at: place - moved) {
                    isDragging = true
                    model.pickUp(id, at: place - moved)
                    model.drag(to: place)
                }
            case .changed:
                if isDragging { model.drag(to: place) } else { model.pan(by: moved - last) }
                last = moved
            default: drop()
            }
        }

        @objc func pinch(_ pinch: UIPinchGestureRecognizer) {
            // A second finger means the graph is wanted and not the note.
            if pinch.state == .began { drop() }
            guard pinch.state == .changed else { return }
            model.zoom(by: pinch.scale, at: pinch.location(in: pinch.view))
            pinch.scale = 1
        }

        @objc func tap(_ tap: UITapGestureRecognizer) { if let id = model.light(at: tap.location(in: tap.view)) { model.choose(id) } }

        @objc func tapTwice(_ tap: UITapGestureRecognizer) {
            if !model.isLinking, let id = model.light(at: tap.location(in: tap.view)), id == model.chosen { onOpen(id) }
        }

        @objc func hover(_ hover: UIHoverGestureRecognizer) {
            let place = hover.location(in: hover.view)
            if hover.state == .changed, let pointer { model.stir(at: place, by: place - pointer) }
            pointer = hover.state == .began || hover.state == .changed ? place : nil
        }

        private func drop() {
            guard isDragging else { return }
            isDragging = false
            model.letGo()
        }

        func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { one.view === other.view }
    }
}
