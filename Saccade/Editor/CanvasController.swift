import PencilKit
import SwiftUI
import UIKit

/// The scrolling, zooming document. One PencilKit canvas spans every page; pages sit beneath it and are created as
/// they come into view.
final class CanvasController: UIViewController, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    private let model: EditorModel
    private var doc: NoteDocument { model.doc }
    private var tools: ToolState { model.tools }
    private var isBoard: Bool { doc.note.kind == .whiteboard }

    private let canvas = InkCanvas()
    private let underlay = UIView()
    private let grid = BoardGrid()
    private let selectionLayer = CAShapeLayer()
    private let marker = UIView()
    private var layout: PageLayout
    private var pageViews: [Int: PageView] = [:]
    private var editor: ItemEditor?
    private var shapes: ShapeController!
    private var appliedTool: Tool?

    private var signatures: [Int] = []
    private var recordedInk: [PKStroke] = []
    /// Where the eraser has been since ink was last recorded.
    private var eraserPasses: [NeatCut.Pass] = []
    private var eraserTask: Task<Void, Never>?
    private var loadingInk = false
    private var usingTool = false
    private var inkReloadPending = false
    private var inkTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var laidOut: (size: CGSize, insets: UIEdgeInsets)?
    private var keyboardHeight: CGFloat = 0

    private var texts: [Int: PageText] = [:] // by PDF page
    private var dragAnchor: (page: Int, word: Int)?
    private let tap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let press = UILongPressGestureRecognizer()
    private let pointerDrag = UIPanGestureRecognizer()
    private let undoTap = UITapGestureRecognizer()
    private let redoTap = UITapGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    private let eraserRing = EraserRing()
    private var lastPencilTouch = Date.distantPast
    /// The ink as it was when the eraser came down, to tell whether it has rubbed anything out.
    private var inkBeforeErasing: Int?

    init(model: EditorModel) {
        self.model = model
        layout = PageLayout(pages: model.doc.note.pages, isBoard: model.doc.note.kind == .whiteboard)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Set-up

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = isBoard ? .white : Theme.uiDesk
        grid.isHidden = !isBoard
        view.addSubview(grid)

        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light // paper is white, so ink must not flip in dark mode
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.accessibilityIdentifier = "canvas"
        view.addSubview(canvas)

        underlay.layer.anchorPoint = .zero
        underlay.isUserInteractionEnabled = false
        canvas.insertSubview(underlay, at: 0)
        selectionLayer.fillColor = Theme.uiAccent.withAlphaComponent(0.28).cgColor
        selectionLayer.zPosition = 10
        selectionLayer.actions = ["path": NSNull()]
        underlay.layer.addSublayer(selectionLayer)

        marker.backgroundColor = Theme.uiFixation.withAlphaComponent(0.16)
        marker.layer.cornerRadius = 2
        marker.layer.zPosition = 11
        marker.isHidden = true
        let rule = UIView()
        rule.backgroundColor = Theme.uiFixation
        rule.autoresizingMask = [.flexibleWidth, .flexibleTopMargin]
        rule.frame = CGRect(x: 0, y: -1.6, width: 0, height: 1.6)
        marker.addSubview(rule)
        underlay.addSubview(marker)

        view.addSubview(eraserRing)
        setUpGestures()
        canvas.addInteraction(UIPencilInteraction(delegate: self))

        doc.onContentChange = { [weak self] page in self?.contentChanged(page) }
        doc.onInkReplaced = { [weak self] in self?.inkReplaced() }
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged), name: name, object: nil)
        }
        shapes = ShapeController(ShapeController.Host(
            canvas: canvas, doc: doc,
            page: { [unowned self] y in doc.note.pages[layout.index(atY: y)].id },
            setInk: { [unowned self] in setInk($0, saves: $1) },
            selectionChanged: { [unowned self] in shapesSelected($0) }
        ))
        loadInk()
        observeTools()
    }

    /// Something on the page is selected, so touches belong to it and not to the tool.
    private var hasSelection: Bool { editor != nil || shapes.editor != nil }

    override var undoManager: UndoManager? { doc.undoManager }
    override var canBecomeFirstResponder: Bool { true }
    /// The system's own three-finger gestures would undo or redo a second time on top of ours.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    /// Re-applies the tool whenever any of its settings change.
    private func observeTools() {
        withObservationTracking { applyTool() } onChange: { [weak self] in
            Task { @MainActor in self?.observeTools() }
        }
    }

    private func applyTool() {
        finishErasing()
        let tool = tools.pencilKitTool
        let fingerDraws = EditorModel.isMac || tools.fingerDraws
        // Picking up a pen puts down the photo or text box; a pen already in hand waits until that's done.
        let changed = appliedTool != tools.tool
        appliedTool = tools.tool
        if changed, tools.tool.draws { endEditing() }
        if let tool { canvas.tool = tool }
        let draws = tool != nil && !hasSelection
        canvas.isDrawingEnabled = draws
        // While any input may draw, PencilKit keeps one finger from scrolling, even with nothing to draw with.
        canvas.drawingPolicy = draws && fingerDraws ? .anyInput : .pencilOnly
        // With a Pencil drawing, fingers stay free to tap highlights and photos.
        let touchIsFree = tool == nil || !fingerDraws || hasSelection || tools.tool == .lasso
        tap.isEnabled = touchIsFree
        let reading = tools.tool == .read && !isBoard
        [doubleTap, press, pointerDrag].forEach { $0.isEnabled = reading }
        if !reading { clearSelection() }
        if tools.tool != .eraser { eraserRing.isHidden = true }
    }

    // MARK: Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = view.safeAreaInsets
        guard laidOut?.size != view.bounds.size || laidOut?.insets != insets else { return }
        relayout(first: laidOut == nil)
        laidOut = (view.bounds.size, insets)
    }

    private var baseInsets: UIEdgeInsets {
        let safe = view.safeAreaInsets
        return UIEdgeInsets(top: safe.top + (isBoard ? 0 : 62), left: safe.left, bottom: max(safe.bottom + 92, keyboardHeight + 60), right: safe.right)
    }

    private var fitZoom: CGFloat {
        let room = view.bounds.width - baseInsets.left - baseInsets.right
        let margin: CGFloat = room < 500 ? 0 : 24
        return min(room - margin * 2, 940) / layout.size.width
    }

    private func relayout(first: Bool) {
        guard view.bounds.width > 0, layout.size.width > 0 else { return }
        let wasFit = !first && abs(canvas.zoomScale - canvas.minimumZoomScale) < 0.001
        let anchor = first ? nil : CGPoint(x: canvas.bounds.midX / canvas.zoomScale,
                                           y: (canvas.contentOffset.y + canvas.contentInset.top) / canvas.zoomScale)
        canvas.frame = view.bounds
        grid.frame = view.bounds
        canvas.minimumZoomScale = isBoard ? 0.1 : fitZoom
        canvas.maximumZoomScale = isBoard ? 4 : max(5, fitZoom * 3)
        if first { canvas.zoomScale = isBoard ? 0.8 : fitZoom } else if wasFit, !isBoard { canvas.zoomScale = fitZoom }
        canvas.contentSize = layout.size * canvas.zoomScale
        updateInsets()

        if let anchor {
            canvas.contentOffset = clamped(CGPoint(x: anchor.x * canvas.zoomScale - canvas.bounds.width / 2,
                                                   y: anchor.y * canvas.zoomScale - canvas.contentInset.top))
        } else if isBoard {
            let page = doc.note.pages[0]
            let used = PageRenderer.snapshotRect(page, doc.content(page.id), doc.drawings[page.id])
            canvas.contentOffset = clamped(CGPoint(x: used.midX * canvas.zoomScale - canvas.bounds.width / 2,
                                                   y: used.midY * canvas.zoomScale - canvas.bounds.height / 2))
        } else {
            canvas.contentOffset = CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top)
            model.canvasReady()
        }
        refresh()
        settle()
    }

    private func updateInsets() {
        var insets = baseInsets
        let spare = canvas.bounds.width - insets.left - insets.right - canvas.contentSize.width
        if spare > 0 {
            insets.left += spare / 2
            insets.right += spare / 2
        }
        if canvas.contentInset != insets { canvas.contentInset = insets }
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {
        let inset = canvas.contentInset
        let maxX = max(-inset.left, canvas.contentSize.width - canvas.bounds.width + inset.right)
        let maxY = max(-inset.top, canvas.contentSize.height - canvas.bounds.height + inset.bottom)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX), y: min(max(offset.y, -inset.top), maxY))
    }

    /// The visible part of the document in unscaled canvas points.
    private var visible: CGRect { canvas.bounds.scaled(1 / canvas.zoomScale) }

    private func refresh() {
        let zoom = canvas.zoomScale
        underlay.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        underlay.layer.position = .zero
        if canvas.subviews.first !== underlay { canvas.sendSubviewToBack(underlay) }
        if isBoard { grid.update(offset: canvas.contentOffset, zoom: zoom, paper: doc.note.pages[0].paper) }
        placeEditor()
        shapes.place()

        let pages = doc.note.pages
        let wanted = layout.indices(in: visible.insetBy(dx: 0, dy: -visible.height * 0.6)).clamped(to: 0..<pages.count)
        for (index, pageView) in pageViews where !wanted.contains(index) {
            pageView.removeFromSuperview()
            pageViews[index] = nil
        }
        for index in wanted where pageViews[index] == nil {
            let pageView = PageView(page: pages[index], isBoard: isBoard, renderer: doc.renderer) { [doc] in doc.photoURL($0) }
            pageView.frame.origin = layout.frames[index].origin
            pageView.show(doc.content(pages[index].id))
            pageView.liftedItem = editor?.item.id
            pageViews[index] = pageView
            underlay.insertSubview(pageView, at: 0)
            sharpen(index)
        }
        let current = layout.index(atY: visible.minY + visible.height * 0.4)
        if model.currentPage != current { model.currentPage = min(current, pages.count - 1) }
    }

    private func sharpen(_ index: Int) {
        let origin = layout.frames[index].origin
        pageViews[index]?.sharpen(zoom: canvas.zoomScale, screenScale: traitCollection.displayScale,
                                  visible: visible.offsetBy(dx: -origin.x, dy: -origin.y))
    }

    /// Runs once scrolling and zooming stop.
    private func settle() {
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, !canvas.isZooming else { return }
            pageViews.keys.forEach(sharpen)
            guard !isBoard else { return }
            for index in layout.indices(in: visible) { _ = await text(forPage: index) }
            model.viewSettled()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard laidOut != nil else { return }
        refresh()
        settle()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard laidOut != nil else { return }
        updateInsets()
        refresh()
        settle()
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
        let showing = notification.name == UIResponder.keyboardWillShowNotification
        keyboardHeight = showing && editor != nil ? max(0, view.bounds.maxY - view.convert(frame, from: nil).minY) : 0
        updateInsets()
        if let editor, keyboardHeight > 0 { canvas.scrollRectToVisible(editor.frame.insetBy(dx: 0, dy: -40), animated: true) }
    }

    // MARK: Moving around

    func scroll(toPage index: Int, animated: Bool = false) {
        guard layout.frames.indices.contains(index) else { return }
        let target = clamped(CGPoint(x: canvas.contentOffset.x, y: layout.frames[index].minY * canvas.zoomScale - canvas.contentInset.top))
        canvas.setContentOffset(target, animated: animated)
    }

    func screenRect(page: Int, _ rect: CGRect) -> CGRect {
        let origin = layout.frames[page].origin
        return canvas.convert(rect.offsetBy(dx: origin.x, dy: origin.y).scaled(canvas.zoomScale), to: nil)
    }

    func isOnScreen(page: Int, _ rect: CGRect) -> Bool {
        guard layout.frames.indices.contains(page) else { return false }
        return view.bounds.inset(by: baseInsets).contains(view.convert(screenRect(page: page, rect), from: nil).center)
    }

    /// Scrolls only if the rectangle isn't already comfortably in view.
    func reveal(page: Int, _ rect: CGRect) {
        guard layout.frames.indices.contains(page), !isOnScreen(page: page, rect) else { return }
        let origin = layout.frames[page].origin
        let target = rect.offsetBy(dx: origin.x, dy: origin.y).scaled(canvas.zoomScale)
        let x = canvas.contentSize.width > canvas.bounds.width ? target.midX - canvas.bounds.width / 2 : canvas.contentOffset.x
        canvas.setContentOffset(clamped(CGPoint(x: x, y: target.midY - canvas.bounds.height * 0.4)), animated: false)
        refresh()
    }

    private func zoomBy(_ factor: CGFloat) {
        let target = min(max(canvas.zoomScale * factor, canvas.minimumZoomScale), canvas.maximumZoomScale)
        canvas.setZoomScale(target, animated: true)
    }

    func showMarker(page: Int, _ rect: CGRect?) {
        guard let rect, layout.frames.indices.contains(page) else { return marker.isHidden = true }
        let origin = layout.frames[page].origin
        marker.frame = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -1.5)
        marker.isHidden = false
    }

    // MARK: Ink

    private func loadInk() {
        loadingInk = true
        var all = PKDrawing()
        for (page, frame) in zip(doc.note.pages, layout.frames) {
            guard let drawing = doc.drawings[page.id], !drawing.strokes.isEmpty else { continue }
            all.append(drawing.transformed(using: CGAffineTransform(translationX: frame.minX, y: frame.minY)))
        }
        canvas.drawing = all
        recordedInk = canvas.drawing.strokes
        signatures = strokesByPage().map(Self.signature)
        loadingInk = false
    }

    private func setInk(_ strokes: [PKStroke], saves: Bool) {
        loadingInk = true
        if let lasso = canvas.tool as? PKLassoTool {
            // Its outline would stay behind, around ink that has gone. Only changing tools clears it.
            canvas.tool = PKInkingTool(.pen)
            canvas.tool = lasso
        }
        canvas.drawing = PKDrawing(strokes: strokes)
        loadingInk = false
        guard saves else { return }
        recordInk()
        commitInk()
    }

    private func strokesByPage() -> [[PKStroke]] {
        var result = Array(repeating: [PKStroke](), count: layout.frames.count)
        guard !result.isEmpty else { return result }
        for stroke in canvas.drawing.strokes { result[layout.index(atY: stroke.renderBounds.midY)].append(stroke) }
        return result
    }

    /// Changes whenever a page's ink does.
    private static func signature(_ strokes: [PKStroke]) -> Int { strokes.map(\.signature).hashValue }

    private func inkChanged() {
        guard !eraserPasses.isEmpty else { return recordInk() }
        // Wait for a pause: the ink may need swapping, and PencilKit drops a touch that lands in the middle of that.
        eraserTask?.cancel()
        eraserTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.finishErasing()
        }
    }

    /// Records what the eraser has done without waiting for the pause.
    func finishErasing() {
        guard !usingTool, eraserTask != nil else { return }
        eraserTask?.cancel()
        eraserTask = nil
        recordInk()
        eraserPasses = []
    }

    /// Makes whatever has happened to the ink since the last step one step to undo.
    private func recordInk() {
        var strokes = canvas.drawing.strokes
        if !eraserPasses.isEmpty {
            let masked = strokes.count { $0.mask != nil }
            strokes = NeatCut.repaired(strokes, before: recordedInk, eraser: eraserPasses, newID: shapes.newID)
            if strokes.count(where: { $0.mask != nil }) != masked {
                let wasLoading = loadingInk
                loadingInk = true
                canvas.drawing = PKDrawing(strokes: strokes)
                loadingInk = wasLoading
            }
        }
        guard let change = InkChange(from: recordedInk, to: strokes) else { return }
        eraserPasses = []
        recordedInk = strokes
        doc.undoManager.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.setInk(change.undone(in: controller.canvas.drawing.strokes), saves: true) }
        }
    }

    /// Hands changed ink to the document, page by page.
    func commitInk() {
        finishErasing()
        inkTask?.cancel()
        guard isViewLoaded, !loadingInk, !shapes.isBusy else { return }
        for (index, strokes) in strokesByPage().enumerated() {
            let signature = Self.signature(strokes)
            guard signatures.indices.contains(index), signatures[index] != signature else { continue }
            signatures[index] = signature
            let origin = layout.frames[index].origin
            let drawing = PKDrawing(strokes: strokes).transformed(using: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            doc.setDrawing(drawing, page: doc.note.pages[index].id)
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loadingInk else { return }
        returnEraserIfDone()
        // An eraser reports many changes on its way; together they are one step.
        if !usingTool { inkChanged() }
        if let tool = canvas.tool as? PKInkingTool, let stroke = canvas.drawing.strokes.last, stroke.ink.color.hex == tool.color.hex {
            shapes.drew(stroke, with: tool)
        }
        inkTask?.cancel()
        inkTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            commitInk()
        }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        usingTool = true
        inkBeforeErasing = tools.eraserIsBorrowed ? Self.signature(canvas.drawing.strokes) : nil
    }

    /// Goes back to the pen after the first touch that rubs something out. A touch that misses leaves the eraser in
    /// hand. PencilKit may report the change before or after the touch ends, so this is called for both.
    private func returnEraserIfDone() {
        guard let before = inkBeforeErasing, !usingTool, Self.signature(canvas.drawing.strokes) != before else { return }
        inkBeforeErasing = nil
        // Not from inside PencilKit's own callback, which still has the stroke to finish.
        Task { tools.returnEraser() }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        usingTool = false
        inkChanged()
        returnEraserIfDone()
        if inkReloadPending { inkReplaced() }
    }

    /// Ink arrived from another device. Wait for the pen to lift before swapping it in.
    private func inkReplaced() {
        inkReloadPending = usingTool || shapes.isBusy
        guard !inkReloadPending else { return }
        finishErasing()
        loadInk()
    }

    private func contentChanged(_ page: UUID?) {
        if let page {
            for pageView in pageViews.values where pageView.page.id == page { pageView.show(doc.content(page)) }
            return
        }
        endEditing()
        layout = PageLayout(pages: doc.note.pages, isBoard: isBoard)
        pageViews.values.forEach { $0.removeFromSuperview() }
        pageViews = [:]
        loadInk()
        canvas.contentSize = layout.size * canvas.zoomScale
        canvas.contentOffset = clamped(canvas.contentOffset)
        refresh()
        settle()
        model.pagesChanged()
    }

    // MARK: Touch

    private func setUpGestures() {
        tap.addTarget(self, action: #selector(tapped))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(doubleTapped))
        press.minimumPressDuration = 0.28
        press.addTarget(self, action: #selector(dragged))
        press.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        // A Pencil or a mouse selects text straight away; a finger has to pause first, because it also scrolls.
        pointerDrag.addTarget(self, action: #selector(dragged))
        pointerDrag.allowedTouchTypes = [UITouch.TouchType.pencil, .indirectPointer].map { $0.rawValue as NSNumber }
        pointerDrag.maximumNumberOfTouches = 1
        // Only fingers: on a Mac trackpad a two-finger tap is a right-click.
        for (gesture, touches, action) in [(undoTap, 2, #selector(undoTapped)), (redoTap, 3, #selector(redoTapped))] {
            gesture.numberOfTouchesRequired = touches
            gesture.addTarget(self, action: action)
            gesture.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
            gesture.isEnabled = !EditorModel.isMac
        }
        for gesture in [tap, doubleTap, press, pointerDrag, undoTap, redoTap] {
            gesture.delegate = self
            canvas.addGestureRecognizer(gesture)
        }
        let watcher = TouchWatcher()
        watcher.onPencil = { [weak self] in self?.lastPencilTouch = Date() }
        watcher.onPencilLifted = { [weak self] in self?.tools.pencilSeen() }
        watcher.onMove = { [weak self] in self?.touchMoved($0, trail: $1) }
        watcher.delegate = self
        canvas.addGestureRecognizer(watcher)
        hover.addTarget(self, action: #selector(hovered))
        hover.delegate = self
        canvas.addGestureRecognizer(hover)
    }

    @objc private func undoTapped() { model.undo(showing: true) }
    @objc private func redoTapped() { model.redo(showing: true) }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        // On empty paper the lasso's taps are PencilKit's, for its Paste menu.
        if gesture === tap, tools.tool == .lasso, !hasSelection { return shape(under: tap) != nil }
        // Two knuckles of a resting hand look just like a two-finger tap, so ignore them while writing.
        guard gesture === undoTap || gesture === redoTap else { return true }
        return Date().timeIntervalSince(lastPencilTouch) > 0.7
    }

    // MARK: Eraser ring

    private func touchMoved(_ touch: UITouch?, trail: [UITouch]) {
        // A finger that only scrolls draws nothing.
        let touch = touch.flatMap { $0.type != .direct || tools.fingerDraws ? $0 : nil }
        let points = trail.map { $0.preciseLocation(in: canvas) / canvas.zoomScale }
        placeEraser(at: touch?.preciseLocation(in: view))
        if let touch, tools.tool == .eraser, !tools.erasesWholeStrokes {
            if touch.phase == .began || eraserPasses.isEmpty {
                // Left over from a touch that scrolled.
                if eraserTask == nil { eraserPasses = [] }
                eraserPasses.append(NeatCut.Pass(radius: tools.eraserWidth / 2 / canvas.zoomScale))
            }
            eraserPasses[eraserPasses.count - 1].points += points
        }
        shapes.follow(hasSelection ? nil : touch, through: points, tool: tools.neatShapes ? tools.pencilKitTool as? PKInkingTool : nil)
        if inkReloadPending, !usingTool { inkReplaced() }
    }

    /// With a mouse, or a Pencil that can be sensed above the screen, the ring shows before anything is touched.
    @objc private func hovered() {
        let isOver = hover.state == .began || hover.state == .changed
        placeEraser(at: isOver ? hover.location(in: view) : nil)
    }

    private func placeEraser(at point: CGPoint?) {
        guard let point, tools.tool == .eraser, !hasSelection else { return eraserRing.isHidden = true }
        let width = tools.erasesWholeStrokes ? EraserRing.wholeStrokeWidth : tools.eraserWidth
        eraserRing.show(at: point, width: width)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let editor: UIView = editor ?? shapes.editor, gesture !== tap || touch.view?.isDescendant(of: editor) == true else { return true }
        return gesture is TouchWatcher
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let passive: (UIGestureRecognizer) -> Bool = { $0 is TouchWatcher || $0 === self.hover || $0 === self.undoTap || $0 === self.redoTap }
        // The lasso is in PencilKit's hands, but a tap with it can still pick up a shape.
        let lassoTap = gesture === tap && other === canvas.drawingGestureRecognizer
        return passive(gesture) || passive(other) || (gesture === tap && other === doubleTap) || lassoTap
    }

    /// Ours come before PencilKit's own taps. Those open a menu that takes the keyboard from a text box just made.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === tap && other is UITapGestureRecognizer && ![doubleTap, undoTap, redoTap].contains(other)
    }

    private func shape(under gesture: UIGestureRecognizer) -> Int64? {
        shapes.hit(gesture.location(in: canvas) / canvas.zoomScale, inside: tools.tool == .lasso)
    }

    /// The page and page point under a gesture.
    private func locate(_ gesture: UIGestureRecognizer) -> (page: Int, point: CGPoint)? {
        let spot = gesture.location(in: canvas)
        let point = CGPoint(x: spot.x / canvas.zoomScale, y: spot.y / canvas.zoomScale)
        let index = layout.index(atY: point.y)
        guard layout.frames.indices.contains(index) else { return nil }
        let frame = layout.frames[index]
        return (index, CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    @objc private func tapped() {
        becomeFirstResponder()
        let hadSelection = hasSelection
        endEditing()
        guard let (index, point) = locate(tap) else { return }
        let page = doc.note.pages[index]
        // A tap on another shape goes straight to it; anywhere else just puts down what was held.
        if tools.tool != .text, let shape = shape(under: tap) {
            clearSelection()
            model.activeMark = nil
            return shapes.select(shape)
        }
        guard !hadSelection, tools.tool != .lasso else { return }
        let content = doc.content(page.id)
        let slack = 4 / canvas.zoomScale
        if let item = content.items.last(where: { $0.frame.insetBy(dx: -slack, dy: -slack).contains(point) }) {
            return edit(item, on: page)
        }
        if tools.tool == .text {
            if CGRect(origin: .zero, size: page.size).contains(point) { addText(at: point, on: page) }
            return
        }
        if let mark = content.marks.last(where: { $0.rects.contains { $0.insetBy(dx: -slack, dy: -slack).contains(point) } }) {
            clearSelection()
            model.activeMark = MarkReference(page: page.id, mark: mark)
            return
        }
        model.activeMark = nil
        guard tools.tool == .read else { return }
        guard let word = texts(for: index)?.word(near: point, reach: 10) else { return clearSelection() }
        select(page: index, word...word)
    }

    @objc private func doubleTapped() {
        guard !hasSelection, let (index, point) = locate(doubleTap) else { return }
        Task {
            guard let word = await text(forPage: index).word(near: point, reach: 24) else { return }
            await model.startReading(at: ReadingPosition(page: index, word: word))
        }
    }

    @objc private func dragged(_ gesture: UIGestureRecognizer) {
        guard let (index, point) = locate(gesture), let text = texts(for: index) else { return }
        switch gesture.state {
        case .began:
            model.activeMark = nil
            dragAnchor = text.word(near: point, reach: 60).map { (index, $0) }
            if let dragAnchor { select(page: index, dragAnchor.word...dragAnchor.word) }
        case .changed:
            guard let dragAnchor, dragAnchor.page == index, let word = text.word(near: point, reach: 400) else { return }
            select(page: index, min(dragAnchor.word, word)...max(dragAnchor.word, word))
        default:
            dragAnchor = nil
        }
    }

    private func texts(for index: Int) -> PageText? { doc.note.pages[index].pdfIndex.flatMap { texts[$0] } }

    private func text(forPage index: Int) async -> PageText {
        guard doc.note.pages.indices.contains(index), let pdfIndex = doc.note.pages[index].pdfIndex else { return PageText() }
        if let hit = texts[pdfIndex] { return hit }
        let text = await doc.text.page(pdfIndex)
        texts[pdfIndex] = text
        return text
    }

    /// The first word below the top bar, for starting to read “from here”.
    func firstVisibleWord() async -> ReadingPosition? {
        let area = canvas.bounds.inset(by: baseInsets).scaled(1 / canvas.zoomScale)
        for index in layout.indices(in: area) {
            let top = area.minY - layout.frames[index].minY
            let words = await text(forPage: index).words
            if let word = words.firstIndex(where: { !$0.isFurniture && $0.rect.minY >= top - 2 }) {
                return ReadingPosition(page: index, word: word)
            }
        }
        return nil
    }

    private func select(page index: Int, _ range: ClosedRange<Int>) {
        guard let text = texts(for: index) else { return }
        let selection = TextSelection(page: index, range: range, text: text.text(range), rects: text.lineRects(range))
        guard selection != model.selection else { return }
        model.selection = selection
        let origin = layout.frames[index].origin
        let path = CGMutablePath()
        selection.rects.forEach { path.addRoundedRect(in: $0.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1.5, dy: -1), cornerWidth: 2, cornerHeight: 2) }
        selectionLayer.path = path
    }

    func clearSelection() {
        selectionLayer.path = nil
        if model.selection != nil { model.selection = nil }
    }

    // MARK: Photos and text boxes

    private func addText(at point: CGPoint, on page: Page) {
        let size: CGFloat = isBoard ? 20 : 14
        let right = isBoard ? point.x + 320 : page.width - 36
        let width = max(140, right - point.x)
        let frame = CGRect(x: min(point.x, page.width - 60), y: point.y - size * 0.7, width: width, height: size * 1.6)
        edit(Item(kind: .text, frame: frame, fontSize: size), on: page)
    }

    func insertPhoto(named name: String, size: CGSize) {
        let area = canvas.bounds.inset(by: baseInsets).scaled(1 / canvas.zoomScale)
        let index = isBoard ? 0 : min(model.currentPage, layout.frames.count - 1)
        let frame = layout.frames[index], page = doc.note.pages[index]
        let room = isBoard ? CGSize(width: area.width * 0.5, height: area.height * 0.5) : CGSize(width: page.width * 0.5, height: page.height * 0.4)
        let scale = min(room.width / size.width, room.height / size.height)
        let fitted = size * scale
        let seen = area.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(CGRect(origin: .zero, size: page.size))
        let center = seen.isNull ? CGPoint(x: page.width / 2, y: page.height / 2) : seen.center
        let item = Item(kind: .photo, frame: CGRect(x: center.x - fitted.width / 2, y: center.y - fitted.height / 2, width: fitted.width, height: fitted.height), photo: name)
        doc.edit(page.id) { $0.items.append(item) }
        edit(item, on: page)
    }

    private func edit(_ item: Item, on page: Page) {
        endEditing()
        clearSelection()
        model.activeMark = nil
        let editor = ItemEditor(undo: doc.undoManager, item: item, page: page, zoom: canvas.zoomScale) { [doc] in doc.photoURL($0) }
        editor.onMove = { [weak self] in self?.placeEditor() }
        editor.onCommit = { [weak self] item in self?.commit(item, on: page.id) }
        canvas.addSubview(editor)
        canvas.panGestureRecognizer.require(toFail: editor.movePan)
        canvas.panGestureRecognizer.require(toFail: editor.resizePan)
        self.editor = editor
        model.editingItem = item
        pageViews.values.forEach { $0.liftedItem = item.id }
        placeEditor()
        applyTool()
        if item.kind == .text { editor.textView.becomeFirstResponder() }
    }

    private func placeEditor() {
        guard let editor, let index = doc.note.pages.firstIndex(where: { $0.id == editor.pageID }) else { return }
        let origin = layout.frames[index].origin
        editor.zoom = canvas.zoomScale
        editor.frame = editor.item.frame.offsetBy(dx: origin.x, dy: origin.y).scaled(canvas.zoomScale)
        editor.setNeedsLayout()
    }

    private func commit(_ item: Item, on page: UUID) {
        let isEmpty = item.kind == .text && item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        doc.edit(page) { content in
            if let index = content.items.firstIndex(where: { $0.id == item.id }) {
                if isEmpty { content.items.remove(at: index) } else { content.items[index] = item }
            } else if !isEmpty {
                content.items.append(item)
            }
        }
    }

    func endEditing() {
        shapes.deselect()
        guard let editor else { return }
        self.editor = nil
        if editor.item.kind == .text {
            commit(editor.item, on: editor.pageID)
            editor.onCommit = nil
            editor.textView.resignFirstResponder()
        }
        editor.removeFromSuperview()
        pageViews.values.forEach { $0.liftedItem = nil }
        model.editingItem = nil
        applyTool()
        becomeFirstResponder()
    }

    private func shapesSelected(_ selection: ShapeSelection?) {
        guard selection != model.shapes else { return }
        model.shapes = selection
        applyTool()
        becomeFirstResponder()
    }

    func separateShapes() { shapes.separate() }
    func joinShapes() { shapes.join() }
    func duplicateShapes() { shapes.duplicate() }
    @objc func deleteShapes() { shapes.delete() }

    func deleteEditedItem() {
        guard let editor else { return }
        let id = editor.item.id, page = editor.pageID
        editor.onCommit = nil
        self.editor = nil
        editor.removeFromSuperview()
        pageViews.values.forEach { $0.liftedItem = nil }
        model.editingItem = nil
        doc.edit(page) { $0.items.removeAll { $0.id == id } }
        applyTool()
        becomeFirstResponder()
    }

    func changeFontSize(by step: CGFloat) {
        guard let editor else { return }
        editor.setFontSize(min(max(editor.item.fontSize + step, 8), 96))
    }

    // MARK: Pencil double tap and squeeze

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        perform(UIPencilInteraction.preferredTapAction)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction) }
    }

    private func perform(_ action: UIPencilPreferredAction) {
        switch action {
        case .ignore, .runSystemShortcut: break
        case .switchPrevious: tools.pencilSwitched(toPrevious: true)
        default: tools.pencilSwitched(toPrevious: false)
        }
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        if shapes.editor != nil {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape)),
                    UIKeyCommand(title: "Delete shape", action: #selector(deleteShapes), input: UIKeyCommand.inputDelete),
                    UIKeyCommand(title: "Undo", action: #selector(undoEdit), input: "z", modifierFlags: .command)]
        }
        guard editor == nil else {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
        }
        func key(_ input: String, _ title: String, _ action: Selector, _ flags: UIKeyModifierFlags = []) -> UIKeyCommand {
            let command = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        var commands = [
            key("z", "Undo", #selector(undoEdit), .command), key("z", "Redo", #selector(redoEdit), [.command, .shift]),
            key(UIKeyCommand.inputEscape, "Back to the page", #selector(escape)),
        ]
        if doc.note.kind == .pdf { commands.append(key(" ", model.isReading ? "Pause or carry on" : "Speed read", #selector(toggleReading))) }
        if model.isReading {
            commands += [
                key(UIKeyCommand.inputLeftArrow, "Previous sentence", #selector(previousSentence)),
                key(UIKeyCommand.inputRightArrow, "Next sentence", #selector(nextSentence)),
                key(UIKeyCommand.inputUpArrow, "Faster", #selector(faster)),
                key(UIKeyCommand.inputDownArrow, "Slower", #selector(slower)),
                key("h", "Highlight this sentence", #selector(highlightSentence)),
                key("n", "Add a note", #selector(noteSentence)),
            ]
        } else {
            commands += [
                key("=", "Zoom in", #selector(zoomIn), .command), key("-", "Zoom out", #selector(zoomOut), .command),
                key("v", "Read and select", #selector(pickTool)), key("p", "Pen", #selector(pickTool)),
                key("m", "Highlighter", #selector(pickTool)), key("e", "Eraser", #selector(pickTool)),
                key("l", "Lasso", #selector(pickTool)), key("t", "Text", #selector(pickTool)),
            ]
        }
        return commands
    }

    @objc private func undoEdit() { model.undo() }
    @objc private func redoEdit() { model.redo() }
    @objc private func escape() {
        if model.isReading { model.stopReading() } else if hasSelection { endEditing() } else { clearSelection(); model.activeMark = nil }
    }
    @objc private func toggleReading() { model.toggleReading() }
    @objc private func previousSentence() { model.player.step(-1) }
    @objc private func nextSentence() { model.player.step(1) }
    @objc private func faster() { model.player.wpm += 25 }
    @objc private func slower() { model.player.wpm -= 25 }
    @objc private func highlightSentence() { model.highlightCurrentSentence() }
    @objc private func noteSentence() { model.noteCurrentSentence() }
    @objc private func zoomIn() { zoomBy(1.25) }
    @objc private func zoomOut() { zoomBy(0.8) }
    @objc private func pickTool(_ command: UIKeyCommand) {
        let keys: [String: Tool] = ["v": .read, "p": .pen, "m": .highlighter, "e": .eraser, "l": .lasso, "t": .text]
        if let tool = keys[command.input ?? ""] { tools.tool = tool }
    }
}

/// The whiteboard's background: one screenful of dots that shifts with the scroll, so the board can be huge.
private final class BoardGrid: UIView {
    private let tile = UIView()
    private var key: (CGFloat, Paper)?
    private var step: CGFloat = 24

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .white
        isUserInteractionEnabled = false
        addSubview(tile)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(offset: CGPoint, zoom: CGFloat, paper: Paper) {
        if key == nil || abs(key!.0 - zoom) > 0.001 || key!.1 != paper {
            key = (zoom, paper)
            step = PageRenderer.paperSpacing * zoom
            while step < 14 { step *= 2 }
            let step = step
            let image = UIGraphicsImageRenderer(size: CGSize(width: step, height: step)).image { context in
                UIColor(cgColor: PageRenderer.paperLine).setFill()
                switch paper {
                case .plain: break
                case .dots:
                    let size = min(2.4, max(1.4, 1.8 * zoom))
                    context.cgContext.fillEllipse(in: CGRect(x: step / 2 - size / 2, y: step / 2 - size / 2, width: size, height: size))
                case .ruled: context.fill(CGRect(x: 0, y: step / 2, width: step, height: 0.6))
                case .grid:
                    context.fill(CGRect(x: 0, y: step / 2, width: step, height: 0.6))
                    context.fill(CGRect(x: step / 2, y: 0, width: 0.6, height: step))
                }
            }
            tile.backgroundColor = UIColor(patternImage: image)
        }
        let shift = { (value: CGFloat) -> CGFloat in -(value.truncatingRemainder(dividingBy: self.step) + self.step) }
        tile.frame = CGRect(x: shift(offset.x), y: shift(offset.y), width: bounds.width + step * 3, height: bounds.height + step * 3)
    }
}

struct CanvasView: UIViewControllerRepresentable {
    let model: EditorModel

    func makeUIViewController(context: Context) -> CanvasController {
        let controller = CanvasController(model: model)
        model.canvas = controller
        return controller
    }

    func updateUIViewController(_ controller: CanvasController, context: Context) {}
}
