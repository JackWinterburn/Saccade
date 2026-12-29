import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Picking up ink with the lasso, then moving, turning, copying or deleting it.
@MainActor
final class LassoController: NSObject, UIGestureRecognizerDelegate, @preconcurrency UIEditMenuInteractionDelegate {
    /// What it needs from the canvas it works on.
    struct Host {
        let canvas: PKCanvasView
        /// Puts ink on the canvas as one step to undo. `saves` is false while ink is only in hand.
        let setInk: ([PKStroke], _ saves: Bool) -> Void
        /// Every shape's record, so copies keep their fills and words.
        let records: () -> [Shape]
        /// Copies of strokes with identities of their own. Shapes among them get records of their own.
        let adopt: ([PKStroke], [Shape]) -> [PKStroke]
        /// Makes one step to undo of everything done in it.
        let grouped: (() -> Void) -> Void
        /// The middle of what's on screen, for pasting from the keyboard.
        let visibleCenter: () -> CGPoint
        /// Something was picked up, so anything else selected should be put down.
        let picked: () -> Void
        /// Two fingers have hold of the selection, or have let go, so whatever the canvas is in shouldn't scroll meanwhile.
        var holds: (Bool) -> Void = { _ in }
    }

    private let host: Host
    let view = LassoView()
    /// Two fingers on the selection turn it, resize it and move it, together.
    let twist = Twist()
    let squeeze = Squeeze()

    private var canvas: PKCanvasView { host.canvas }
    private var loop: [CGPoint] = []
    private var borrowed: [(index: Int, stroke: PKStroke)] = []
    private var dragsHandle = false
    private var landed = CGPoint.zero, handleStart: CGFloat = 0
    private var wasSnapped = false
    private var settingInk = false
    private var editMenu: UIEditMenuInteraction!
    private var pastePoint: CGPoint?
    private lazy var nudge = UISelectionFeedbackGenerator()

    var hasSelection: Bool { view.selection != nil }
    /// Ink is off the canvas while it's in hand, so nothing should be saved or recorded meanwhile.
    var isBusy: Bool { !borrowed.isEmpty }

    init(_ host: Host) {
        self.host = host
        super.init()
        for gesture in twoFingers {
            gesture.addTarget(self, action: #selector(held))
            gesture.delegate = self
            gesture.isEnabled = false
        }
        twist.onGrab = { [weak self] in self?.grab(by: self?.twist) ?? false }
        squeeze.onGrab = { [weak self] in self?.grab(by: self?.squeeze) ?? false }
        twist.onRelease = { [weak self] in self?.release() }
        squeeze.onRelease = { [weak self] in self?.release() }
        view.drag.addTarget(self, action: #selector(dragged))
        view.drag.delegate = self
        view.tap.addTarget(self, action: #selector(tapped))
        // On the canvas rather than the selection, which is scaled with the page and would shrink the menu.
        editMenu = UIEditMenuInteraction(delegate: self)
        host.canvas.addInteraction(editMenu)
        view.handle.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Turn left a quarter") { [weak self] _ in self?.turnByQuarter(-1) ?? false },
            UIAccessibilityCustomAction(name: "Turn right a quarter") { [weak self] _ in self?.turnByQuarter(1) ?? false },
        ]
    }

    // MARK: Picking up

    /// The touch drawing the loop and where it has been since last time, in unscaled canvas points, or nil once it
    /// lifts or a second finger joins it. Followed through the canvas's touch watcher, as PencilKit's own view keeps
    /// gestures of the app's from starting.
    func follow(_ touch: UITouch?, through points: [CGPoint]) {
        guard let touch else { return finishLoop() }
        if touch.phase == .began {
            // A touch on what's picked up moves it instead.
            looping = touch.view?.isDescendant(of: view) != true && !isBusy
            loop = []
        }
        guard looping else { return }
        for point in points where loop.last.map({ $0.distance(to: point) * view.zoom > 1 }) ?? true { loop.append(point) }
        // Only a loop that gets going puts down what was picked up before: two fingers coming down to zoom don't.
        if hasSelection, loopLength > Self.shortest { deselect() }
        view.showLoop(loop)
    }

    private var looping = false
    /// On screen, below which a loop is a slip.
    private static let shortest: CGFloat = 16

    private var loopLength: CGFloat { zip(loop, loop.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } * view.zoom }

    private func finishLoop() {
        guard looping else { return }
        looping = false
        view.showLoop(nil)
        defer { loop = [] }
        guard loopLength > Self.shortest else { return }
        let strokes = canvas.drawing.strokes, picked = Lasso.picked(strokes, by: loop).map { strokes[$0] }
        if !picked.isEmpty { select(picked) }
    }

    private func select(_ strokes: [PKStroke]) {
        host.picked()
        view.selection = InkSelection(strokes)
        twoFingers.forEach { $0.isEnabled = true }
    }

    func deselect() {
        guard view.selection != nil else { return }
        if isBusy { putBack(turn: 0, shift: .zero) }
        view.selection = nil
        twoFingers.forEach { $0.isEnabled = false }
        editMenu.dismissMenu()
    }

    /// Ink changed some other way, such as by undoing. A selection that has lost its strokes is put down.
    func inkChanged(_ strokes: [PKStroke]) {
        guard !settingInk, let selection = view.selection else { return }
        if !Set(strokes.map(\.signature)).isSuperset(of: selection.strokes) { deselect() }
    }

    private var selectedStrokes: [PKStroke] {
        guard let selection = view.selection else { return [] }
        let ids = Set(selection.strokes)
        return canvas.drawing.strokes.filter { ids.contains($0.signature) }
    }

    // MARK: Moving and turning

    @objc private func dragged() {
        guard let selection = view.selection else { return }
        let point = view.drag.location(in: view)
        switch view.drag.state {
        case .began:
            lift()
        case .changed:
            if dragsHandle {
                let angle = Lasso.normalized(atan2(point.y - selection.center.y, point.x - selection.center.x) - handleStart)
                view.show(turn: snap(angle), shift: .zero)
            } else {
                view.show(turn: 0, shift: point - landed)
            }
        case .ended:
            if dragsHandle {
                let angle = Lasso.normalized(atan2(point.y - selection.center.y, point.x - selection.center.x) - handleStart)
                putBack(turn: snap(angle), shift: .zero)
            } else {
                putBack(turn: 0, shift: point - landed)
            }
        default:
            putBack(turn: 0, shift: .zero)
        }
    }

    private var twoFingers: [UIGestureRecognizer] { [twist, squeeze] }
    private var heldStart = CGPoint.zero, heldTurn: CGFloat = 0, heldScale: CGFloat = 1, heldShift = CGPoint.zero
    private var grabbed = false
    /// The canvas's own gestures, off while two fingers hold the selection.
    private var stilled: [UIGestureRecognizer] = []
    /// Where the page is held while two fingers hold the selection, with how it could zoom before.
    private(set) var pinnedOffset: CGPoint?
    private var freeZoom: (min: CGFloat, max: CGFloat, bounces: Bool)?

    /// Two fingers turning and pinching. Either can start first, or alone: the ink is put down once both have finished.
    @objc private func held(_ gesture: UIGestureRecognizer) {
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            // A trackpad's turn or pinch comes without touches, so the page may have started to zoom.
            if !grabbed { _ = grab(by: gesture) }
            if !isBusy {
                heldStart = point
                (heldTurn, heldScale, heldShift) = (0, 1, .zero)
                lift()
            }
            fallthrough
        case .changed:
            if gesture === twist { heldTurn = snap(twist.rotation) }
            if gesture === squeeze { heldScale = sized(squeeze.scale) }
            heldShift = point - heldStart
            view.show(turn: heldTurn, scale: heldScale, shift: heldShift)
        default:
            let isActive = twoFingers.contains { $0 !== gesture && [.began, .changed].contains($0.state) }
            if gesture.state == .cancelled { (heldTurn, heldScale, heldShift) = (0, 1, .zero) }
            guard !isActive else { return }
            putBack(turn: heldTurn, scale: heldScale, shift: heldShift)
            release()
        }
    }

    /// The resize, kept from making the selection tiny or enormous.
    private func sized(_ scale: CGFloat) -> CGFloat {
        guard let selection = view.selection else { return 1 }
        let longest = max(selection.size.width, selection.size.height, 1)
        return Lasso.snapped(scale: min(max(scale, 12 / longest), 4000 / longest))
    }

    /// Two fingers have come down. On the selection, they hold it and the page stays still.
    private func grab(by gesture: UIGestureRecognizer?) -> Bool {
        if grabbed { return true }
        guard let gesture, let selection = view.selection, gesture.numberOfTouches > 0 || gesture.state == .began,
              selection.contains(gesture.location(in: view), slack: 40 / view.zoom) else { return false }
        grabbed = true
        // Turning them off and on again stops anything they had started.
        stilled = [canvas.pinchGestureRecognizer, canvas.panGestureRecognizer].compactMap { $0 }.filter(\.isEnabled)
        stilled.forEach { $0.isEnabled = false }
        host.holds(true)
        // PencilKit's canvas can still zoom under two fingers, so the page is pinned as well.
        freeZoom = (canvas.minimumZoomScale, canvas.maximumZoomScale, canvas.bouncesZoom)
        canvas.minimumZoomScale = canvas.zoomScale
        canvas.maximumZoomScale = canvas.zoomScale
        canvas.bouncesZoom = false
        pinnedOffset = canvas.contentOffset
        return true
    }

    private func release() {
        // The page stays still until both fingers' gestures are over.
        guard grabbed, !twoFingers.contains(where: { [.began, .changed].contains($0.state) }) else { return }
        grabbed = false
        pinnedOffset = nil
        // First, as the page has no pinch at all while it can't zoom.
        if let freeZoom {
            canvas.minimumZoomScale = freeZoom.min
            canvas.maximumZoomScale = freeZoom.max
            canvas.bouncesZoom = freeZoom.bounces
        }
        freeZoom = nil
        stilled.forEach { $0.isEnabled = true }
        stilled = []
        host.holds(false)
    }

    /// The angle the selection would end up at settles on a whole eighth of a turn when it's close.
    private func snap(_ turn: CGFloat) -> CGFloat {
        let base = view.selection?.angle ?? 0, (total, isSnapped) = Lasso.snapped(base + turn)
        if isSnapped, !wasSnapped { nudge.selectionChanged() }
        wasSnapped = isSnapped
        return total - base
    }

    /// Takes the selected strokes off the canvas and shows a picture of them instead, which can follow a finger
    /// however much ink there is.
    private func lift() {
        guard view.selection != nil, borrowed.isEmpty else { return }
        editMenu.dismissMenu()
        let strokes = canvas.drawing.strokes, ids = Set(view.selection?.strokes ?? [])
        borrowed = strokes.enumerated().filter { ids.contains($0.element.signature) }.map { ($0.offset, $0.element) }
        guard !borrowed.isEmpty else { return deselect() }
        wasSnapped = false
        nudge.prepare()
        let drawing = PKDrawing(strokes: borrowed.map(\.stroke)), box = drawing.bounds.insetBy(dx: -2, dy: -2)
        let scale = min(view.zoom * canvas.traitCollection.displayScale, 4096 / max(box.width, box.height, 1))
        var image = UIImage()
        // As it looks on the canvas, which on a page is always light.
        canvas.traitCollection.performAsCurrent { image = drawing.image(from: box, scale: scale) }
        view.lift(image, frame: box)
        setInk(strokes.filter { !ids.contains($0.signature) }, saves: false)
    }

    /// Puts the strokes back where they were in the drawing's order, turned and moved, as one step to undo.
    private func putBack(turn: CGFloat, scale: CGFloat = 1, shift: CGPoint) {
        guard var selection = view.selection, !borrowed.isEmpty else { return view.drop() }
        let changed = abs(turn) > 0.0001 || abs(scale - 1) > 0.0001 || shift.length * view.zoom > 0.5
        let transform = Lasso.transform(turning: turn, scaling: scale, about: selection.center, shift: shift)
        let moved = changed ? Lasso.moved(borrowed.map(\.stroke), by: transform) : borrowed.map(\.stroke)
        var strokes = canvas.drawing.strokes
        for (place, stroke) in zip(borrowed.map(\.index), moved) { strokes.insert(stroke, at: min(place, strokes.count)) }
        borrowed = []
        if changed {
            selection.strokes = moved.map(\.signature)
            selection.angle = Lasso.normalized(selection.angle + turn)
            selection.size = selection.size * scale
            selection.center = selection.center + shift
        }
        view.drop()
        view.selection = selection
        setInk(strokes, saves: changed)
    }

    private func turnByQuarter(_ direction: CGFloat) -> Bool {
        guard hasSelection else { return false }
        lift()
        putBack(turn: direction * .pi / 2, shift: .zero)
        return true
    }

    private func setInk(_ strokes: [PKStroke], saves: Bool) {
        settingInk = true
        host.setInk(strokes, saves)
        settingInk = false
    }

    // MARK: Touch

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gesture === view.drag {
            landed = touch.location(in: view)
            dragsHandle = view.isOnHandle(landed)
            if let selection = view.selection { handleStart = atan2(landed.y - selection.center.y, landed.x - selection.center.x) }
            return true
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === twist || gesture === squeeze else { return true }
        return grabbed || view.selection?.contains(gesture.location(in: view), slack: 40 / view.zoom) == true
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // The page's own pinch and pan have to see the touches too, in case they're not on the selection.
        let mine = [twist, squeeze] as [UIGestureRecognizer]
        return mine.contains { $0 === gesture } && (mine.contains { $0 === other } || other === canvas.pinchGestureRecognizer || other === canvas.panGestureRecognizer)
    }

    // MARK: The menu

    @objc private func tapped() {
        guard hasSelection else { return }
        pastePoint = nil
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: view.tap.location(in: canvas)))
    }

    /// A tap on empty paper with the lasso offers to paste, if there's ink to paste.
    func tappedPaper(at point: CGPoint) {
        guard !hasSelection, Lasso.canPaste else { return }
        pastePoint = point
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: view.convert(point, to: canvas)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        if hasSelection {
            return UIMenu(children: [
                UIAction(title: "Cut") { [weak self] _ in self?.cutInk() },
                UIAction(title: "Copy") { [weak self] _ in self?.copyInk() },
                UIAction(title: "Delete", attributes: .destructive) { [weak self] _ in self?.deleteInk() },
                UIAction(title: "Duplicate") { [weak self] _ in self?.duplicateInk() },
            ])
        }
        guard let point = pastePoint else { return nil }
        return UIMenu(children: [UIAction(title: "Paste") { [weak self] _ in self?.pasteInk(at: point) }])
    }

    // MARK: Actions

    var canPaste: Bool { Lasso.canPaste }

    func copyInk() {
        let strokes = selectedStrokes
        guard !strokes.isEmpty else { return }
        Lasso.copy(strokes, shapes: host.records(), scale: canvas.traitCollection.displayScale)
    }

    func cutInk() {
        copyInk()
        deleteInk()
    }

    func deleteInk() {
        guard let selection = view.selection else { return }
        let ids = Set(selection.strokes)
        deselect()
        setInk(canvas.drawing.strokes.filter { !ids.contains($0.signature) }, saves: true)
    }

    func duplicateInk() {
        let strokes = selectedStrokes
        guard var box = view.selection, !strokes.isEmpty else { return }
        let shift = CGPoint(x: 24, y: 24) / view.zoom
        // The copy's box is the original's, moved along with it, so it stays turned the same way.
        box.center = box.center + shift
        add(Lasso.moved(strokes, by: CGAffineTransform(translationX: shift.x, y: shift.y)), records: host.records(), box: box)
    }

    /// At a point tapped, or the middle of the screen.
    func pasteInk(at point: CGPoint? = nil) {
        guard let (strokes, records) = Lasso.pasted() else { return }
        let box = strokes.reduce(CGRect.null) { $0.union($1.renderBounds) }, target = point ?? host.visibleCenter()
        add(Lasso.moved(strokes, by: CGAffineTransform(translationX: target.x - box.midX, y: target.y - box.midY)), records: records, box: nil)
    }

    /// New ink, picked up so it can be moved straight away.
    private func add(_ strokes: [PKStroke], records: [Shape], box: InkSelection?) {
        var copies: [PKStroke] = []
        host.grouped {
            copies = host.adopt(strokes, records)
            setInk(canvas.drawing.strokes + copies, saves: true)
        }
        deselect()
        select(copies)
        if var box {
            box.strokes = copies.map(\.signature)
            view.selection = box
        }
    }
}

/// Two fingers turning, which also tells when they first land.
final class Twist: UIRotationGestureRecognizer {
    /// Both fingers are down. Returns whether they're on the selection.
    var onGrab: (() -> Bool)?
    var onRelease: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard numberOfTouches == 2, state == .possible else { return }
        if onGrab?() != true { state = .failed }
    }

    override func reset() {
        super.reset()
        onRelease?()
    }
}

/// Two fingers pinching, which also tells when they first land.
final class Squeeze: UIPinchGestureRecognizer {
    var onGrab: (() -> Bool)?
    var onRelease: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard numberOfTouches == 2, state == .possible else { return }
        if onGrab?() != true { state = .failed }
    }

    override func reset() {
        super.reset()
        onRelease?()
    }
}
