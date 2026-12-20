import PencilKit
import UIKit

/// What the bar at the bottom needs to know about the selected shapes.
struct ShapeSelection: Equatable {
    var name: String
    var count: Int
    /// Others touch it but aren't joined to it.
    var canJoin: Bool
}

/// Draw and hold, joining, and editing shapes on the canvas.
@MainActor
final class ShapeController {
    /// What it needs from the canvas it works on.
    struct Host {
        let canvas: PKCanvasView
        let doc: NoteDocument
        let page: (CGFloat) -> UUID
        /// Puts ink on the canvas as one step to undo. `saves` is false while a drag is only borrowing it.
        let setInk: ([PKStroke], _ saves: Bool) -> Void
        let selectionChanged: (ShapeSelection?) -> Void
    }

    private let host: Host
    private let preview = ShapePreview()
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
        PlacedShape.find(in: canvas.drawing.strokes, records: host.doc.contents.values.flatMap(\.shapes))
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
        let others = PlacedShape.find(in: strokes, records: host.doc.contents.values.flatMap(\.shapes)).filter { !old.contains($0.record.id) }
        for (index, shape) in shapes.enumerated() {
            let id = newID(), stroke = shape.style.stroke(shape.geometry, id: id)
            records.append(Shape(id: id, geometry: shape.geometry, group: shape.record.group))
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

        let undo = host.doc.undoManager
        undo.beginUndoGrouping()
        for (other, content) in host.doc.contents where other != page && content.shapes.contains(where: { met.contains($0.group) }) {
            host.doc.edit(other) { Self.regroup(&$0.shapes, met, as: group) }
        }
        host.doc.edit(page) { content in
            Self.regroup(&content.shapes, met, as: group)
            content.shapes += records
        }
        host.setInk(strokes, true)
        undo.endUndoGrouping()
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
        let shapes = placed(), reach = 12 / zoom
        let near = shapes.filter { $0.geometry.distance(to: point) < reach }.min { $0.geometry.distance(to: point) < $1.geometry.distance(to: point) }
        return (near ?? (inside ? shapes.last { $0.geometry.isHit(at: point, reach: 0, inside: true) } : nil))?.record.id
    }

    func select(_ id: Int64) { select(PlacedShape.joined(to: id, in: placed())) }

    private func select(_ shapes: [PlacedShape]) {
        deselect()
        guard !shapes.isEmpty else { return }
        let editor = ShapeEditor(shapes: shapes, zoom: zoom)
        editor.onDrag = { [weak self] in self?.dragged($0, by: $1, $2) }
        canvas.addSubview(editor)
        canvas.panGestureRecognizer.require(toFail: editor.pan)
        self.editor = editor
        report()
    }

    private func report() {
        guard let editor else { return host.selectionChanged(nil) }
        let canJoin = PlacedShape.connected(editor.shapes, in: placed()).count > editor.shapes.count
        host.selectionChanged(ShapeSelection(name: editor.shapes.count == 1 ? editor.shapes[0].geometry.name : "\(editor.shapes.count) shapes",
                                             count: editor.shapes.count, canJoin: canJoin))
    }

    func deselect() {
        guard let editor else { return }
        if !borrowed.isEmpty { giveBack() }
        self.editor = nil
        editor.removeFromSuperview()
        host.selectionChanged(nil)
    }

    // MARK: Moving and reshaping

    private var dragStart: [ShapeGeometry] = []
    private var dragOthers: [PlacedShape] = []
    private var dragJoints: [CGPoint] = []

    private func dragged(_ drag: ShapeEditor.Drag, by shift: CGPoint, _ state: UIGestureRecognizer.State) {
        guard let editor else { return }
        if state == .began {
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
            return giveBack()
        }
        let (geometries, joints) = result(of: drag, shift)
        if joints != dragJoints, !joints.isEmpty { nudge.selectionChanged() }
        dragJoints = joints
        editor.show(geometries)
        preview.show(editor.shapes)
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
        var strokes = canvas.drawing.strokes
        for (index, stroke) in borrowed { strokes.insert(stroke, at: min(index, strokes.count)) }
        borrowed = []
        return strokes
    }

    private func giveBack() {
        host.setInk(takeBack(), true)
        fadePreview()
    }

    // MARK: The bar's actions

    /// Takes joined shapes apart. They stay where they are, each on its own.
    func separate() {
        guard let editor else { return }
        let ids = Set(editor.shapes.map(\.record.id))
        editRecords(ids) { $0.group = UUID() }
        deselect()
    }

    /// Joins everything the selection touches.
    func join() {
        guard let editor, let group = editor.shapes.first?.record.group else { return }
        let all = Set(PlacedShape.connected(editor.shapes, in: placed()).map(\.record.id))
        editRecords(all) { $0.group = group }
        select(editor.shapes[0].record.id)
    }

    private func editRecords(_ ids: Set<Int64>, _ change: (inout Shape) -> Void) {
        let undo = host.doc.undoManager
        undo.beginUndoGrouping()
        for (page, content) in host.doc.contents where content.shapes.contains(where: { ids.contains($0.id) }) {
            host.doc.edit(page) { content in
                for index in content.shapes.indices where ids.contains(content.shapes[index].id) { change(&content.shapes[index]) }
            }
        }
        undo.endUndoGrouping()
    }

    func duplicate() {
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

    func delete() {
        guard let editor else { return }
        let ids = Set(editor.shapes.map(\.record.id))
        deselect()
        host.setInk(canvas.drawing.strokes.filter { !ids.contains($0.shapeID) }, true)
    }
}
