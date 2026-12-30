import PencilKit
import UIKit

/// What the bar at the bottom needs to know about the selected shapes.
struct ShapeSelection: Equatable {
    var name: String
    var count: Int
    /// Others touch it but aren't joined to it.
    var canJoin: Bool
    /// Lines and arrows have no inside to colour or write in.
    var isOpen: Bool
    var fill: ShapeFill?
    var outline: String
    var thickness: CGFloat
    var hasText: Bool
    var isTyping: Bool
}

/// Draw and hold, joining, and editing shapes on the canvas.
@MainActor
final class ShapeController {
    /// What it needs from the canvas it works on.
    struct Host {
        let canvas: PKCanvasView
        let pages: any InkPages
        let page: (CGFloat) -> UUID
        /// Puts ink on the canvas as one step to undo. `saves` is false while a drag is only borrowing it.
        let setInk: ([PKStroke], _ saves: Bool) -> Void
        let selectionChanged: (ShapeSelection?) -> Void
        /// The insides of shapes need drawing again.
        let decorChanged: () -> Void
    }

    private let host: Host
    let preview = ShapePreview()
    private(set) var editor: ShapeEditor?

    private var canvas: PKCanvasView { host.canvas }
    private var zoom: CGFloat { canvas.zoomScale }
    /// How close two points must be to join, in unscaled canvas points: the same on screen at every zoom.
    private var reach: CGFloat { 14 / zoom }

    init(_ host: Host) {
        self.host = host
        canvas.addSubview(preview)
        haptic.prepare()
    }

    /// Follows the canvas as it scrolls and zooms.
    func place() {
        preview.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        preview.layer.position = .zero
        guard let editor, editor.zoom != zoom else { return }
        editor.zoom = zoom
        editor.place()
    }

    // MARK: Draw and hold

    private var points: [CGPoint] = []
    private var restingPlace = CGPoint.zero
    private var holdTask: Task<Void, Never>?
    private var held: Held?
    /// A shape was made neat and the pen is still down, though PencilKit has given up the stroke.
    var isHolding: Bool { held != nil }
    private var pens = PenMemory()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private lazy var nudge = UISelectionFeedbackGenerator()

    /// A shape that has been recognised, with the pen still down.
    private struct Held {
        var shape: PlacedShape
        let start: CGPoint
        let drawn: ShapeGeometry
        let others: [PlacedShape]
        /// The line this stroke gave an arrowhead to.
        var replaces: Int64?
        var joints: [CGPoint] = []
    }

    /// How long the pen must rest, and how much it may tremble meanwhile, in screen points.
    private static let pause = Duration.milliseconds(450), tremble: CGFloat = 5

    /// The touch drawing a stroke and where it has been since last time, or nil once it lifts.
    func follow(_ touch: UITouch?, through trail: [CGPoint], tool: PKInkingTool?) {
        guard let touch, let tool, let point = trail.last else { return lifted() }
        if touch.phase == .began {
            points = []
            held = nil
        }
        if held != nil { return adjust(to: point) }
        if points.isEmpty || point.distance(to: restingPlace) > Self.tremble / zoom {
            restingPlace = point
            holdTask?.cancel()
            holdTask = Task { [weak self] in
                try? await Task.sleep(for: Self.pause)
                guard !Task.isCancelled else { return }
                self?.rested(tool)
            }
        }
        points += trail
    }

    /// An ordinary stroke has just been finished.
    func drew(_ stroke: PKStroke, with tool: PKInkingTool) { pens.learn(stroke, from: tool) }

    private func rested(_ tool: PKInkingTool) {
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard held == nil, let last = points.last, hypot(box.width, box.height) * zoom > 24 else { return }
        let others = placed(), style = pens.style(for: tool)
        if let arrow = arrow(from: others) {
            held = Held(shape: arrow, start: last, drawn: arrow.geometry, others: others.filter { $0.record.id != arrow.record.id }, replaces: arrow.record.id)
        } else if let geometry = ShapeRecognizer.recognize(points) {
            held = Held(shape: PlacedShape(record: Shape(id: 0, geometry: geometry), geometry: geometry, style: style), start: last, drawn: geometry, others: others)
        } else {
            return
        }
        // Takes the rough stroke back off the page; nothing more is drawn until the pen lifts.
        canvas.drawingGestureRecognizer.isEnabled = false
        if let replaced = held?.replaces { borrow([replaced]) }
        haptic.impactOccurred()
        adjust(to: last)
    }

    /// A V drawn at the end of a line makes it an arrow.
    private func arrow(from others: [PlacedShape]) -> PlacedShape? {
        guard let tip = ShapeRecognizer.arrowhead(points), let first = points.first, let last = points.last else { return nil }
        let opening = first.middle(last) - tip
        for shape in others where shape.geometry.kind == .line || shape.geometry.kind == .arrow {
            let ends = shape.geometry.points
            for (index, end) in ends.enumerated() where end.distance(to: tip) < 24 / zoom {
                let shaft = ends[1 - index] - end
                // It has to point the same way as the line.
                guard opening.length < shaft.length * 0.8, opening.unit.dot(shaft.unit) > 0.75 else { continue }
                var result = shape
                if shape.geometry.kind == .arrow {
                    guard index == 0 else { continue }
                    result.geometry.kind = .doubleArrow
                } else {
                    result.geometry = ShapeGeometry(kind: .arrow, points: [ends[1 - index], end])
                }
                return result
            }
        }
        return nil
    }

    /// With the pen still down, the shape follows it: the far end of a line, or the size and tilt of anything else.
    private func adjust(to point: CGPoint) {
        guard var held else { return }
        if held.replaces == nil {
            let (shape, joints) = fitted(held, point)
            held.shape.geometry = shape
            if joints != held.joints, !joints.isEmpty { nudge.selectionChanged() }
            held.joints = joints
        }
        self.held = held
        preview.show([held.shape])
        showAnchors(near: [held.shape.geometry], others: held.others, joints: held.joints)
    }

    private func fitted(_ held: Held, _ point: CGPoint) -> (ShapeGeometry, [CGPoint]) {
        var shape = held.drawn
        // Holding perfectly still is impossible, so small movements change nothing.
        if point.distance(to: held.start) * zoom > 8 {
            if shape.isOpen {
                shape = shape.movingEnd(1, to: shape.tips[1] + point - held.start)
                shape = ShapeRecognizer.levelled(shape, within: .pi / 60)
            } else {
                let center = shape.center, from = held.start - center, to = point - center
                shape = shape.scaled(max(to.length, 6 / zoom) / max(from.length, 1), about: center)
                let turn = atan2(from.cross(to), from.dot(to))
                if abs(turn) > .pi / 12, shape.name != "Circle" { shape = shape.mapped { $0.rotated(Self.settled(turn), about: center) } }
            }
        }
        let fit = ShapeSnap.fit(shape, to: anchors(of: held.others, near: shape), reach: reach)
        return (fit.geometry, fit.joints)
    }

    /// Catches at every eighth of a turn.
    private static func settled(_ turn: CGFloat) -> CGFloat {
        let eighth = CGFloat.pi / 4, nearest = (turn / eighth).rounded() * eighth
        return abs(turn - nearest) < .pi / 36 ? nearest : turn
    }

    private func lifted() {
        holdTask?.cancel()
        points = []
        guard let held else { return }
        self.held = nil
        canvas.drawingGestureRecognizer.isEnabled = true
        commit([held.shape], replacing: held.replaces.map { [$0] } ?? [], in: takeBack(), joints: held.joints)
        UIAccessibility.post(notification: .announcement, argument: held.shape.geometry.name)
    }

    // MARK: What's on the canvas

    private func placed() -> [PlacedShape] {
        PlacedShape.find(in: canvas.drawing.strokes, records: host.pages.contents.values.flatMap(\.shapes))
    }

    /// Only within a page: a shape can't belong to two.
    private func anchors(of others: [PlacedShape], near shape: ShapeGeometry) -> [CGPoint] {
        let page = host.page(shape.bounds.midY)
        return others.filter { host.page($0.geometry.bounds.midY) == page }.flatMap(\.geometry.anchors)
    }

    private func showAnchors(near shapes: [ShapeGeometry], others: [PlacedShape], joints: [CGPoint]) {
        let tips = shapes.flatMap(\.tips), range = 70 / zoom
        let near = shapes.first.map { anchors(of: others, near: $0) } ?? []
        preview.show(anchors: near.filter { anchor in tips.contains { $0.distance(to: anchor) < range } }, joined: joints, zoom: zoom)
    }

    // MARK: Changing the ink

    /// Strokes lifted off the canvas during a drag, with where they were.
    private var borrowed: [(index: Int, stroke: PKStroke)] = []
    private var lastID: Int64 = 0

    /// The canvas isn't as it will be saved, so ink from elsewhere has to wait.
    var isBusy: Bool { held != nil || !borrowed.isEmpty }

    func newID() -> Int64 {
        lastID = max(lastID + 1, Int64((Date().timeIntervalSinceReferenceDate * 1000).rounded()))
        return lastID
    }

    /// Draws shapes in place of older versions of themselves, joins them to whatever they now touch, and makes the
    /// whole change one step to undo. Returns the new identities, in order.
    @discardableResult
    private func commit(_ shapes: [PlacedShape], replacing old: [Int64], in strokes: [PKStroke], joints: [CGPoint]) -> [Int64] {
        var strokes = strokes, records: [Shape] = []
        let others = PlacedShape.find(in: strokes, records: host.pages.contents.values.flatMap(\.shapes)).filter { !old.contains($0.record.id) }
        for (index, shape) in shapes.enumerated() {
            let id = newID(), stroke = shape.style.stroke(shape.geometry, id: id)
            var record = shape.record
            (record.id, record.geometry) = (id, shape.geometry)
            records.append(record)
            if old.indices.contains(index), let place = strokes.firstIndex(where: { $0.shapeID == old[index] }) {
                strokes[place] = stroke
            } else {
                strokes.append(stroke)
            }
        }
        // Everything met at a joint becomes one group.
        let group = records.first?.group ?? UUID()
        let met = Set(others.filter { other in other.geometry.anchors.contains { anchor in joints.contains { $0.distance(to: anchor) < 0.75 } } }.map(\.record.group))
        let page = host.page(shapes.first?.geometry.bounds.midY ?? 0)

        host.pages.grouped {
            for (other, content) in host.pages.contents where other != page && content.shapes.contains(where: { met.contains($0.group) }) {
                host.pages.edit(other) { Self.regroup(&$0.shapes, met, as: group) }
            }
            host.pages.edit(page) { content in
                Self.regroup(&content.shapes, met, as: group)
                content.shapes += records
            }
            host.setInk(strokes, true)
        }
        fadePreview()
        return records.map(\.id)
    }

    private static func regroup(_ shapes: inout [Shape], _ old: Set<UUID>, as group: UUID) {
        for index in shapes.indices where old.contains(shapes[index].group) { shapes[index].group = group }
    }

    /// PencilKit takes a moment to draw new ink, so the preview stays until it has.
    private func fadePreview() {
        preview.show(anchors: [], joined: [], zoom: zoom)
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.held == nil, self.borrowed.isEmpty else { return }
            self.preview.clear()
        }
    }
    private var previewTask: Task<Void, Never>?

    // MARK: Selecting

    /// The topmost shape under a tap. Taps inside a closed shape count only with the lasso, so text in a box stays in reach.
    func hit(_ point: CGPoint, inside: Bool) -> Int64? {
        let shapes = placed()
        return PlacedShape.topmost(at: point, in: shapes, reach: 12 / zoom, inside: inside).map { shapes[$0].record.id }
    }

    /// The closed shape that a tap with the Text tool means to write in: one that already has words, or whose middle was
    /// tapped. Elsewhere in a large shape, a tap still makes a text box.
    func writable(at point: CGPoint) -> Int64? {
        let shapes = placed().filter { !$0.geometry.isOpen }
        guard let index = PlacedShape.topmost(at: point, in: shapes, reach: 0, inside: true) else { return nil }
        return shapes[index].hasText || shapes[index].geometry.center.distance(to: point) * zoom < 60 ? shapes[index].record.id : nil
    }

    func select(_ id: Int64) { select(PlacedShape.joined(to: id, in: placed())) }

    private func select(_ shapes: [PlacedShape]) {
        deselect()
        guard !shapes.isEmpty else { return }
        let editor = ShapeEditor(shapes: shapes, zoom: zoom)
        editor.onDrag = { [weak self] in self?.dragged($0, by: $1, $2) }
        editor.onTap = { [weak self] in self?.tapped($0) }
        editor.onType = { [weak self] in self?.typed($0) }
        editor.onTypingEnded = { [weak self] in self?.endTyping() }
        canvas.addSubview(editor)
        canvas.panGestureRecognizer.require(toFail: editor.pan)
        self.editor = editor
        report()
    }

    private func report() {
        guard let editor else { return host.selectionChanged(nil) }
        let main = editor.shapes[0], count = editor.shapes.count
        if !isRestyled { canJoin = PlacedShape.connected(editor.shapes, in: placed()).count > count }
        host.selectionChanged(ShapeSelection(name: count == 1 ? main.geometry.name : "\(count) shapes", count: count, canJoin: canJoin, isOpen: main.geometry.isOpen,
                                             fill: main.record.fill, outline: main.style.hex, thickness: main.style.drawnWidth, hasText: main.hasText, isTyping: isTyping))
    }
    private var canJoin = false

    func deselect() {
        guard let editor else { return }
        editor.endTyping()
        settle()
        if !borrowed.isEmpty { giveBack() }
        self.editor = nil
        editor.removeFromSuperview()
        host.selectionChanged(nil)
        refreshDecor()
    }

    /// Tapping another of the joined shapes turns to that one. Tapping the same one again writes in it.
    private func tapped(_ index: Int) {
        guard let editor else { return }
        if index > 0 { select(editor.shapes[index].record.id) } else { beginTyping() }
    }

    // MARK: Colours and words

    /// Shapes with something inside, as they are now, from the bottom up.
    private(set) var decor: [PlacedShape] = []
    var isTyping: Bool { editor?.field != nil }
    /// Where typing is going, on the zoomed canvas: its shape if that's no taller than `height`, or else only the words.
    /// The editor's own frame is no use, as it covers every shape joined to this one.
    func typingFrame(within height: CGFloat) -> CGRect? {
        guard let editor, let field = editor.field else { return nil }
        let shape = editor.shapes[0].geometry.bounds.scaled(editor.zoom)
        return shape.height <= height ? shape : field.frame.offsetBy(dx: editor.frame.minX, dy: editor.frame.minY)
    }
    var typingID: Int64? { isTyping ? editor?.shapes[0].record.id : nil }
    /// The selected shapes have changes the note doesn't know about yet.
    private var isRestyled = false
    private var settleTask: Task<Void, Never>?

    /// Finds them all again, after the ink or the note has changed.
    func refreshDecor() {
        let records = host.pages.contents.values.flatMap(\.shapes).filter { $0.fill != nil || $0.text?.isEmpty == false }
        decor = records.isEmpty ? [] : PlacedShape.find(in: returned(), records: records)
        redrawDecor()
    }

    /// Puts the selected shapes' current look in place of what was found.
    private func redrawDecor() {
        for shape in editor?.shapes ?? [] {
            if let index = decor.firstIndex(where: { $0.record.id == shape.record.id }) { decor[index] = shape } else { decor.append(shape) }
        }
        decor.removeAll { !$0.isDecorated }
        host.decorChanged()
    }

    /// Changes how the tapped shape looks, or all of those selected. The change shows at once and is kept a moment after
    /// the last one, so a drag along a slider is one step to undo.
    func restyle(all: Bool, redraws: Bool = false, after delay: Duration = .milliseconds(350), _ change: (inout PlacedShape) -> Void) {
        guard let editor else { return }
        for index in editor.shapes.indices.prefix(all ? .max : 1) { editor.change(index, change) }
        isRestyled = true
        if redraws {
            previewTask?.cancel()
            preview.show(editor.shapes)
            if borrowed.isEmpty { borrow(Set(editor.shapes.map(\.record.id))) }
        }
        editor.place()
        redrawDecor()
        report()
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.settle() }
        }
    }

    func setFill(_ fill: ShapeFill?, all: Bool) { restyle(all: all) { if !$0.geometry.isOpen { $0.record.fill = fill } } }
    func setOutline(_ hex: String, all: Bool) { restyle(all: all, redraws: true) { $0.style.setColor(hex) } }
    func setThickness(_ width: CGFloat, all: Bool) { restyle(all: all, redraws: true) { $0.style.drawnWidth = width } }
    func changeTextSize(by step: CGFloat) {
        restyle(all: false) { $0.record.textSize = min(max(($0.record.textSize ?? PlacedShape.textSize) + step, 6), 96) }
    }

    /// Hands the changes to the note.
    func settle() {
        settleTask?.cancel()
        guard isRestyled, let editor else { return }
        isRestyled = false
        let shapes = editor.shapes
        if borrowed.isEmpty {
            let looks = Dictionary(shapes.map { ($0.record.id, $0.record) }) { first, _ in first }
            editRecords(Set(looks.keys)) { record in
                guard let look = looks[record.id] else { return }
                (record.fill, record.textSize) = (look.fill, look.textSize)
                record.text = look.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? look.text : nil
            }
        } else {
            let new = commit(shapes, replacing: shapes.map(\.record.id), in: takeBack(), joints: [])
            for (index, id) in new.enumerated() { editor.change(index) { ($0.record.id, $0.record.geometry) = (id, $0.geometry) } }
        }
        refreshDecor()
        report()
    }

    /// Selects a shape and writes in it.
    func write(in id: Int64) {
        select(id)
        beginTyping()
    }

    func beginTyping() {
        guard let editor, !isTyping, !editor.shapes[0].geometry.isOpen else { return }
        settle()
        let page = host.page(editor.shapes[0].geometry.bounds.midY)
        editor.beginTyping(isDark: host.pages.isDark(page))
        redrawDecor()
        report()
    }

    private func typed(_ text: String) { restyle(all: false, after: .seconds(1)) { $0.record.text = text } }

    private func endTyping() {
        editor?.endTyping()
        settle()
        redrawDecor()
        report()
    }

    /// Words from shapes whose outline the eraser has just broken, with where they were on the canvas. The shape is only
    /// ink after that, but nobody meant to rub out what it said.
    func freedText(from old: [PKStroke], to new: [PKStroke]) -> [(text: String, size: CGFloat, frame: CGRect)] {
        let records = host.pages.contents.values.flatMap(\.shapes).filter { $0.text?.isEmpty == false }
        guard !records.isEmpty else { return [] }
        let whole = Set(PlacedShape.find(in: new, records: records).map(\.record.id))
        return PlacedShape.find(in: old, records: records).filter { !whole.contains($0.record.id) }.map { shape in
            let text = shape.record.text ?? "", fitted = ShapeText.fitted(text, size: shape.record.textSize ?? PlacedShape.textSize, in: shape.textArea)
            return (text, fitted.size, fitted.frame)
        }
    }

    // MARK: Moving and reshaping

    private var dragStart: [ShapeGeometry] = []
    private var dragOthers: [PlacedShape] = []
    private var dragJoints: [CGPoint] = []

    private func dragged(_ drag: ShapeEditor.Drag, by shift: CGPoint, _ state: UIGestureRecognizer.State) {
        guard let editor else { return }
        if state == .began {
            settle()
            let ids = Set(editor.shapes.map(\.record.id))
            dragStart = editor.shapes.map(\.geometry)
            dragOthers = placed().filter { !ids.contains($0.record.id) }
            dragJoints = []
            previewTask?.cancel()
            preview.show(editor.shapes)
            borrow(ids)
        }
        guard !borrowed.isEmpty else { return }
        if state == .cancelled || state == .failed {
            editor.show(dragStart)
            redrawDecor()
            return giveBack()
        }
        let (geometries, joints) = result(of: drag, shift)
        if joints != dragJoints, !joints.isEmpty { nudge.selectionChanged() }
        dragJoints = joints
        editor.show(geometries)
        preview.show(editor.shapes)
        redrawDecor()
        showAnchors(near: geometries, others: dragOthers, joints: joints)
        guard state == .ended else { return }
        if geometries == dragStart { return giveBack() }
        let ids = editor.shapes.map(\.record.id)
        let new = commit(editor.shapes, replacing: ids, in: takeBack(), joints: joints)
        if let first = new.first { select(first) }
    }

    private func result(of drag: ShapeEditor.Drag, _ shift: CGPoint) -> ([ShapeGeometry], [CGPoint]) {
        switch drag {
        case .move:
            let moved = dragStart.map { $0.moved(by: shift) }
            guard let snap = ShapeSnap.shift(for: moved, to: anchors(of: dragOthers, near: moved[0]), reach: reach) else { return (moved, []) }
            return (moved.map { $0.moved(by: snap.shift) }, [snap.joint])
        case .handle(let shape, let handle):
            var target = dragStart[shape].handles[handle] + shift
            // Pieces of the same group can be joined to as well, unless they're being dragged along.
            let free = ShapeSnap.reshape(dragStart, shape: shape, handle: handle, to: target)
            let still = dragStart.indices.filter { $0 != shape && free[$0] == dragStart[$0] }.flatMap { dragStart[$0].anchors }
            let joint = (anchors(of: dragOthers, near: dragStart[shape]) + still).filter { $0.distance(to: target) < reach }.min { $0.distance(to: target) < $1.distance(to: target) }
            if let joint { target = joint } else if dragStart[shape].isOpen, dragStart[shape].kind != .curve {
                // Lies flat or stands upright when nearly so.
                let other = dragStart[shape].points[1 - handle]
                target = ShapeRecognizer.levelled(ShapeGeometry(kind: .line, points: [other, target]), within: .pi / 60).points[1]
            }
            let geometries = ShapeSnap.reshape(dragStart, shape: shape, handle: handle, to: target, exactly: joint != nil)
            // A shape can't always reach: its corner only counts as joined if it got there.
            let joints = joint.map { joint in geometries[shape].handles[handle].distance(to: joint) < 0.75 ? [joint] : [] } ?? []
            return (geometries, joints)
        }
    }

    private func borrow(_ ids: Set<Int64>) {
        let strokes = canvas.drawing.strokes
        borrowed = strokes.enumerated().filter { ids.contains($0.element.shapeID) }.map { ($0.offset, $0.element) }
        host.setInk(strokes.filter { !ids.contains($0.shapeID) }, false)
    }

    /// The canvas's strokes with the borrowed ones back in their places.
    private func takeBack() -> [PKStroke] {
        defer { borrowed = [] }
        return returned()
    }

    private func returned() -> [PKStroke] {
        var strokes = canvas.drawing.strokes
        for (index, stroke) in borrowed { strokes.insert(stroke, at: min(index, strokes.count)) }
        return strokes
    }

    private func giveBack() {
        host.setInk(takeBack(), true)
        fadePreview()
    }

    // MARK: The bar's actions

    /// Takes joined shapes apart. They stay where they are, each on its own.
    func separate() {
        settle()
        guard let editor else { return }
        let ids = Set(editor.shapes.map(\.record.id))
        editRecords(ids) { $0.group = UUID() }
        deselect()
    }

    /// Joins everything the selection touches.
    func join() {
        settle()
        guard let editor, let group = editor.shapes.first?.record.group else { return }
        let all = Set(PlacedShape.connected(editor.shapes, in: placed()).map(\.record.id))
        editRecords(all) { $0.group = group }
        select(editor.shapes[0].record.id)
    }

    private func editRecords(_ ids: Set<Int64>, _ change: (inout Shape) -> Void) {
        host.pages.grouped {
            for (page, content) in host.pages.contents where content.shapes.contains(where: { ids.contains($0.id) }) {
                host.pages.edit(page) { content in
                    for index in content.shapes.indices where ids.contains(content.shapes[index].id) { change(&content.shapes[index]) }
                }
            }
        }
    }

    func duplicate() {
        settle()
        guard let editor else { return }
        let shift = CGPoint(x: 24, y: 24) / zoom, group = UUID()
        let copies = editor.shapes.map { shape -> PlacedShape in
            var copy = shape
            copy.geometry = shape.geometry.moved(by: shift)
            copy.record.group = group
            return copy
        }
        let new = commit(copies, replacing: [], in: canvas.drawing.strokes, joints: [])
        if let first = new.first { select(first) }
    }

    /// Copies of strokes with identities of their own, for the lasso. Those that drew shapes get copies of their
    /// records, in groups of their own, so they keep their fills and words.
    func adopt(_ strokes: [PKStroke], records: [Shape]) -> [PKStroke] {
        let known = Dictionary(records.map { ($0.id, $0) }) { first, _ in first }
        var copies: [Shape] = [], groups: [UUID: UUID] = [:]
        let result = strokes.map { stroke -> PKStroke in
            let id = newID()
            if var record = known[stroke.shapeID], stroke.mask == nil {
                let group = groups[record.group] ?? UUID()
                groups[record.group] = group
                (record.id, record.group) = (id, group)
                copies.append(record)
            }
            return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: Array(stroke.path), creationDate: Shape.date(id)),
                            transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
        }
        if let first = result.first, !copies.isEmpty { host.pages.edit(host.page(first.renderBounds.midY)) { $0.shapes += copies } }
        return result
    }

    func delete() {
        settle()
        guard let editor else { return }
        let ids = Set(editor.shapes.map(\.record.id))
        deselect()
        host.setInk(canvas.drawing.strokes.filter { !ids.contains($0.shapeID) }, true)
    }
}
