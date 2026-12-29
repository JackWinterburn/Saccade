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
    /// Carries the first page on upwards, behind the bars.
    private let topFill = UIView()
    /// The page that would come next. It shows below the last one, and joins the note once something is written on it.
    private var spare: Page
    private var spareView: PageView?
    /// How far ink reaches above the first page, in page points.
    private var inkAbove: CGFloat = 0
    private let marker = UIView()
    private var layout: PageLayout
    private var pageViews: [Int: PageView] = [:]
    private var editor: ItemEditor?
    private var shapes: ShapeController!
    private var lasso: LassoController!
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
    /// Keeps the page still under the laser pointer and the lasso.
    private let holdStill = UIPanGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    private let eraserRing = EraserRing()
    private let laser = LaserView()
    /// The ink as it was when the eraser came down, to tell whether it has rubbed anything out.
    private var inkBeforeErasing: Int?

    init(model: EditorModel) {
        self.model = model
        layout = PageLayout(pages: model.doc.note.pages, isBoard: model.doc.note.kind == .whiteboard)
        spare = Self.pageAfter(model.doc.note.pages)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Set-up

    override func viewDidLoad() {
        super.viewDidLoad()
        grid.isHidden = !isBoard
        view.addSubview(grid)

        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        if #available(iOS 26, *) { canvas.topEdgeEffect.isHidden = true } // it would blur the top of the page
        canvas.overrideUserInterfaceStyle = .light // paper keeps its colour in dark mode, so ink must too
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.accessibilityIdentifier = "canvas"
        view.addSubview(canvas)

        underlay.layer.anchorPoint = .zero
        underlay.isUserInteractionEnabled = false
        canvas.insertSubview(underlay, at: 0)
        topFill.isHidden = isBoard
        underlay.addSubview(topFill)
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

        canvas.addSubview(laser)
        view.addSubview(eraserRing)
        setUpGestures()
        canvas.addInteraction(UIPencilInteraction(delegate: self))

        doc.onContentChange = { [weak self] page in self?.contentChanged(page) }
        doc.onPaperChange = { [weak self] in self?.paperChanged() }
        doc.onInkReplaced = { [weak self] in self?.inkReplaced() }
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged), name: name, object: nil)
        }
        fillEdges()
        shapes = ShapeController(ShapeController.Host(
            canvas: canvas, doc: doc,
            page: { [unowned self] y in doc.note.pages[layout.index(atY: y)].id },
            setInk: { [unowned self] in setInk($0, saves: $1) },
            selectionChanged: { [unowned self] in shapesSelected($0) },
            decorChanged: { [unowned self] in pageViews.keys.forEach(showDecor) }
        ))
        setUpLasso()
        loadInk()
        observeTools()
    }

    /// Something on the page is selected, so touches belong to it and not to the tool.
    private var hasSelection: Bool { editor != nil || shapes.editor != nil }

    override var undoManager: UndoManager? { doc.undoManager }

    /// The clock and battery sit on the paper, so they go by its colour and not by the system's dark mode.
    /// Beside the sidebar they sit on both, and left alone the system suits each to what's under it.
    override var preferredStatusBarStyle: UIStatusBarStyle { model.stage != nil || besideNotes ? .default : model.topIsDark ? .lightContent : .darkContent }
    var besideNotes = false { didSet { if besideNotes != oldValue { setNeedsStatusBarAppearanceUpdate() } } }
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
        let draws = tool != nil && !hasSelection && !model.isFollowing
        canvas.isDrawingEnabled = draws
        // While any input may draw, PencilKit keeps one finger from scrolling, even with nothing to draw with.
        canvas.drawingPolicy = (draws || tools.tool == .laser || tools.tool == .lasso) && fingerDraws ? .anyInput : .pencilOnly
        // With a Pencil drawing, fingers stay free to tap highlights and photos.
        let touchIsFree = tool == nil || !fingerDraws || hasSelection
        tap.isEnabled = touchIsFree && tools.tool != .laser
        let drawingTouches = ([.pencil, .indirectPointer] + (fingerDraws ? [.direct] : []) as [UITouch.TouchType]).map { $0.rawValue as NSNumber }
        holdStill.isEnabled = tools.tool == .laser || (tools.tool == .lasso && !hasSelection)
        holdStill.allowedTouchTypes = drawingTouches
        if tools.tool != .laser { laser.clear() }
        if tools.tool != .lasso { lasso.deselect() }
        let reading = tools.tool == .read && !isBoard && !model.isFollowing
        [doubleTap, press, pointerDrag].forEach { $0.isEnabled = reading }
        if !reading { clearSelection() }
        if tools.tool != .eraser { eraserRing.isHidden = true }
        if model.stage == nil || model.stage?.isLeaving == false { setNeedsStatusBarAppearanceUpdate() }
    }

    // MARK: Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = safeArea
        guard laidOut?.size != view.bounds.size || laidOut?.insets != insets else { return }
        relayout(first: laidOut == nil)
        laidOut = (view.bounds.size, insets)
    }

    /// The view's own changes with every frame while the note is scaled in or out.
    var safeArea = UIEdgeInsets.zero { didSet { if safeArea != oldValue { viewIfLoaded?.setNeedsLayout() } } }

    private var baseInsets: UIEdgeInsets {
        let safe = safeArea
        return UIEdgeInsets(top: safe.top + (isBoard ? 0 : 62), left: 0, bottom: max(safe.bottom + 92, keyboardHeight + 60), right: 0)
    }

    /// Pages always reach both sides of the screen, and can't be made smaller than that.
    private var fitZoom: CGFloat { view.bounds.width / layout.size.width }

    private static func pageAfter(_ pages: [Page]) -> Page {
        let size = pages.last?.size ?? Page.a4
        return pages.last { $0.pdfIndex == nil }?.blankCopy(size: size) ?? .blank(.plain, size: size)
    }

    /// Paper beyond the pages, so there is never an empty edge.
    private func fillEdges() {
        let first = doc.note.pages[0]
        topFill.frame = CGRect(x: -layout.size.width, y: -3000, width: layout.size.width * 3, height: 3000)
        topFill.backgroundColor = first.paperColor
        view.backgroundColor = isBoard ? first.paperColor : spare.paperColor
    }

    private func pageView(_ page: Page, at frame: CGRect, index: Int) -> PageView {
        let pageView = PageView(page: page, width: layout.size.width, isFirst: index == 0, isBoard: isBoard, renderer: doc.renderer) { [doc] in doc.photoURL($0) }
        pageView.frame.origin = frame.origin
        if index == 0 { pageView.onColor = { [weak self] in self?.topFill.backgroundColor = $0; self?.refresh() } }
        underlay.insertSubview(pageView, at: 0)
        return pageView
    }

    /// Where the spare page sits, just past the last one.
    private var spareFrame: CGRect { CGRect(x: (layout.size.width - spare.width) / 2, y: layout.size.height, width: spare.width, height: spare.height) }

    /// Includes the spare page, because PencilKit ignores strokes that start outside its content.
    private var contentSize: CGSize { CGSize(width: layout.size.width, height: layout.size.height + (isBoard ? 0 : spare.height)) }

    private func showSpare() {
        guard !isBoard, visible.maxY > layout.size.height else {
            spareView?.removeFromSuperview()
            spareView = nil
            return
        }
        if spareView == nil {
            spareView = pageView(spare, at: spareFrame, index: doc.note.pages.count)
            sharpenSpare()
        }
    }

    private func sharpenSpare() {
        let origin = spareFrame.origin
        spareView?.sharpen(zoom: canvas.zoomScale, screenScale: traitCollection.displayScale, visible: visible.offsetBy(dx: -origin.x, dy: -origin.y))
    }

    /// Makes the spare page part of the note. Everything already there stays where it is.
    private func addSpare() {
        doc.append(spare)
        pageViews[doc.note.pages.count - 1] = spareView
        spareView = nil
        layout = PageLayout(pages: doc.note.pages, isBoard: false)
        signatures.append(Self.signature([]))
        spare = Self.pageAfter(doc.note.pages)
        canvas.contentSize = contentSize * canvas.zoomScale
        updateInsets()
        refresh()
    }

    private func relayout(first: Bool) {
        guard view.bounds.width > 0, layout.size.width > 0 else { return }
        let wasFit = !first && abs(canvas.zoomScale - canvas.minimumZoomScale) < 0.001
        let anchor = first ? nil : CGPoint(x: canvas.bounds.midX / canvas.zoomScale,
                                           y: (canvas.contentOffset.y + canvas.contentInset.top) / canvas.zoomScale)
        canvas.frame = view.bounds
        grid.frame = view.bounds
        canvas.minimumZoomScale = isBoard ? max(0.1, max(view.bounds.width, view.bounds.height) / layout.size.width) : fitZoom
        canvas.maximumZoomScale = isBoard ? 4 : max(5, fitZoom * 3)
        if first { canvas.zoomScale = isBoard ? 0.8 : fitZoom } else if wasFit, !isBoard { canvas.zoomScale = fitZoom }
        canvas.contentSize = contentSize * canvas.zoomScale
        updateInsets()

        if let anchor {
            canvas.contentOffset = clamped(CGPoint(x: anchor.x * canvas.zoomScale - canvas.bounds.width / 2,
                                                   y: anchor.y * canvas.zoomScale - canvas.contentInset.top))
        } else if isBoard {
            model.isDrawn = true
            let page = doc.note.pages[0]
            let used = PageRenderer.snapshotRect(page, doc.content(page.id), doc.drawings[page.id])
            canvas.contentOffset = clamped(CGPoint(x: used.midX * canvas.zoomScale - canvas.bounds.width / 2,
                                                   y: used.midY * canvas.zoomScale - canvas.bounds.height / 2))
        } else {
            canvas.contentOffset = CGPoint(x: 0, y: -canvas.contentInset.top)
            model.canvasReady()
        }
        refresh()
        settle()
    }

    private func updateInsets() {
        var insets = baseInsets
        insets.top += max(0, inkAbove * canvas.zoomScale - 62)
        let spare = max(0, canvas.bounds.width - canvas.contentSize.width) // while pinched smaller than it will stay
        insets.left = spare / 2
        insets.right = spare / 2
        // Stops scrolling where the note ends, though the spare page goes on past it.
        insets.bottom -= (contentSize.height - layout.size.height) * canvas.zoomScale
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
        if isBoard { grid.update(offset: canvas.contentOffset, zoom: zoom, page: doc.note.pages[0]) }
        placeEditor()
        shapes.place()
        laser.transform = underlay.transform
        laser.layer.position = .zero
        lasso.view.follow(zoom: zoom)

        let pages = doc.note.pages
        let wanted = layout.indices(in: visible.insetBy(dx: 0, dy: -visible.height * 0.6)).clamped(to: 0..<pages.count)
        for (index, pageView) in pageViews where !wanted.contains(index) {
            pageView.removeFromSuperview()
            pageViews[index] = nil
        }
        for index in wanted where pageViews[index] == nil {
            let pageView = pageView(pages[index], at: layout.frames[index], index: index)
            pageView.show(doc.content(pages[index].id))
            pageView.liftedItem = editor?.item.id
            pageViews[index] = pageView
            pageView.onDrawn = { [weak self] in
                guard let self, layout.indices(in: visible).contains(index) else { return }
                model.isDrawn = true
            }
            sharpen(index)
            showDecor(index)
        }
        showSpare()
        let topIsDark = pageViews[layout.index(atY: visible.minY)]?.color.isDark ?? pages[0].isDark
        if model.topIsDark != topIsDark {
            model.topIsDark = topIsDark
            setNeedsStatusBarAppearanceUpdate()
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
            sharpenSpare()
            guard !isBoard else { return }
            model.scrollSettled()
            for index in layout.indices(in: visible) { _ = await text(forPage: index) }
            model.viewSettled()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard laidOut != nil else { return }
        // Two fingers holding what the lasso picked up keep the page where it is.
        if let pinned = lasso.pinnedOffset, scrollView.contentOffset != pinned { return scrollView.contentOffset = pinned }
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
        let isTyping = editor != nil || shapes.isTyping
        keyboardHeight = showing && isTyping ? max(0, view.bounds.maxY - view.convert(frame, from: nil).minY) : 0
        updateInsets()
        // Worked out here because scrollRectToVisible takes no account of the inset that hides the spare page.
        var offset = canvas.contentOffset
        let room = 24.0, height = canvas.bounds.height - canvas.contentInset.top - baseInsets.bottom - room * 2
        if keyboardHeight > 0, let typed = editor?.frame ?? shapes.typingFrame(within: height) {
            offset.y = max(offset.y, typed.maxY + room - canvas.bounds.height + baseInsets.bottom)
            offset.y = min(offset.y, typed.minY - room - canvas.contentInset.top)
        }
        offset = clamped(offset)
        if offset != canvas.contentOffset { canvas.setContentOffset(offset, animated: true) }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // Looking around means the reader has stopped following.
        if model.isFollowing, !model.isPaused { model.togglePause() }
    }

    // MARK: Moving around

    /// `down` is how far down the page to go, in page points.
    func scroll(toPage index: Int, down: CGFloat = 0, animated: Bool = false) {
        guard layout.frames.indices.contains(index) else { return }
        let target = clamped(CGPoint(x: canvas.contentOffset.x, y: (layout.frames[index].minY + down) * canvas.zoomScale - canvas.contentInset.top))
        canvas.setContentOffset(target, animated: animated)
    }

    /// The page at the top of the screen, how far down it that is, and the page being read.
    var place: (page: Int, down: CGFloat, reading: Int) {
        let y = (canvas.contentOffset.y + canvas.contentInset.top) / canvas.zoomScale
        let index = layout.index(atY: y)
        // Scrolled as far as it goes is the last page, even if that one is too short to fill the screen.
        let isAtEnd = canvas.contentOffset.y >= canvas.contentSize.height - canvas.bounds.height + canvas.contentInset.bottom - 4
        return (index, y - layout.frames[index].minY, isAtEnd ? layout.frames.count - 1 : min(model.currentPage, layout.frames.count - 1))
    }

    /// Where part of a page is now, in this view, which may have a sidebar beside it.
    func screenRect(page: Int, _ rect: CGRect) -> CGRect {
        let origin = layout.frames[page].origin
        return canvas.convert(rect.offsetBy(dx: origin.x, dy: origin.y).scaled(canvas.zoomScale), to: view)
    }

    func isOnScreen(page: Int, _ rect: CGRect) -> Bool {
        guard layout.frames.indices.contains(page) else { return false }
        return view.bounds.inset(by: baseInsets).contains(screenRect(page: page, rect).center)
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
        marker.layer.removeAllAnimations()
        marker.frame = markerFrame(page, rect)
        marker.isHidden = false
    }

    private func markerFrame(_ page: Int, _ rect: CGRect) -> CGRect {
        let origin = layout.frames[page].origin
        return rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -1.5)
    }

    /// Moves the marker to the next word and keeps it in view. Returns true if the page had to move, so the words can
    /// wait for the eye to catch up.
    func follow(page: Int, _ rect: CGRect) -> Bool {
        guard layout.frames.indices.contains(page) else { return false }
        let target = markerFrame(page, rect), still = UIAccessibility.isReduceMotionEnabled
        // Along a line the marker glides, which is easier to follow than a jump. A new line is a jump for the eye too.
        let isSameLine = !marker.isHidden && abs(target.midY - marker.frame.midY) < target.height * 0.6
        if isSameLine, target.minX > marker.frame.minX, !still {
            UIView.animate(withDuration: 0.09, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) { self.marker.frame = target }
        } else {
            showMarker(page: page, rect)
        }
        let room = view.bounds.inset(by: baseInsets)
        let comfortable = CGRect(x: 8, y: room.minY + 4, width: room.width - 16, height: room.height * 0.72)
        let word = target.scaled(canvas.zoomScale)
        let seen = word.offsetBy(dx: -canvas.contentOffset.x, dy: -canvas.contentOffset.y)
        guard !comfortable.contains(seen) else { return false }
        var offset = canvas.contentOffset
        if seen.minY < comfortable.minY || seen.maxY > comfortable.maxY { offset.y = word.minY - room.minY - room.height * 0.16 }
        if seen.minX < comfortable.minX || seen.maxX > comfortable.maxX { offset.x = word.minX - 24 }
        offset = clamped(offset)
        guard hypot(offset.x - canvas.contentOffset.x, offset.y - canvas.contentOffset.y) > 2 else { return false }
        canvas.setContentOffset(offset, animated: !still)
        return true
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
        lasso.inkChanged(canvas.drawing.strokes)
        measureInkAbove()
        shapes.refreshDecor()
    }

    private func showDecor(_ index: Int) {
        let shapes = shapes.decor.filter { layout.index(atY: $0.geometry.bounds.midY) == index }
        pageViews[index]?.show(shapes, origin: layout.frames[index].origin, typing: self.shapes.typingID)
    }

    /// Ink in the strip above the first page has to stay within reach, whatever the screen.
    private func measureInkAbove() {
        guard !isBoard else { return }
        let above = max(0, -(canvas.drawing.strokes.map(\.renderBounds.minY).min() ?? 0))
        guard abs(above - inkAbove) > 1 else { return }
        inkAbove = above
        if laidOut != nil { updateInsets() }
    }

    private func setInk(_ strokes: [PKStroke], saves: Bool) {
        loadingInk = true
        canvas.drawing = PKDrawing(strokes: strokes)
        loadingInk = false
        lasso.inkChanged(strokes)
        shapes.refreshDecor()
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
        guard !eraserPasses.isEmpty else {
            recordInk()
            return
        }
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

    /// Brings the note up to date with the canvas, so the next step to undo is the last thing that was done.
    func finishInk() {
        finishErasing()
        if !usingTool, !loadingInk, !shapes.isBusy, !lasso.isBusy { recordInk() }
    }

    /// Makes whatever has happened to the ink since the last step one step to undo.
    @discardableResult
    private func recordInk() -> InkChange? {
        let erased = !eraserPasses.isEmpty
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
        guard let change = InkChange(from: recordedInk, to: strokes) else { return nil }
        eraserPasses = []
        let before = recordedInk
        recordedInk = strokes
        doc.undoManager.beginUndoGrouping()
        doc.undoManager.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.setInk(change.undone(in: controller.canvas.drawing.strokes), saves: true) }
        }
        if erased { keepText(from: before, to: strokes) }
        doc.undoManager.endUndoGrouping()
        return change
    }

    /// Words in a shape that has just been partly rubbed out become a text box in the same place.
    private func keepText(from old: [PKStroke], to new: [PKStroke]) {
        for text in shapes.freedText(from: old, to: new) {
            let index = layout.index(atY: text.frame.midY), origin = layout.frames[index].origin
            doc.edit(doc.note.pages[index].id) {
                $0.items.append(Item(kind: .text, frame: text.frame.offsetBy(dx: -origin.x, dy: -origin.y), text: text.text, fontSize: text.size))
            }
        }
    }

    /// Hands changed ink to the document, page by page.
    func commitInk() {
        finishErasing()
        inkTask?.cancel()
        guard isViewLoaded, !loadingInk, !shapes.isBusy, !lasso.isBusy else { return }
        if !isBoard, !usingTool {
            while canvas.drawing.strokes.contains(where: { $0.renderBounds.midY > layout.size.height }) { addSpare() }
        }
        measureInkAbove()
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
        shapes.refreshDecor()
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
        inkReloadPending = usingTool || shapes.isBusy || lasso.isBusy
        guard !inkReloadPending else { return }
        finishErasing()
        loadInk()
    }

    /// The same pages on different paper, so everything on them stays put.
    private func paperChanged() {
        for (index, pageView) in pageViews { pageView.restyle(doc.note.pages[index]) }
        spare = Self.pageAfter(doc.note.pages)
        spareView?.restyle(spare)
        fillEdges()
        refresh()
        pageViews.keys.forEach(sharpen)
        sharpenSpare()
    }

    private func contentChanged(_ page: UUID?) {
        if let page {
            shapes.refreshDecor()
            for pageView in pageViews.values where pageView.page.id == page { pageView.show(doc.content(page)) }
            return
        }
        endEditing()
        layout = PageLayout(pages: doc.note.pages, isBoard: isBoard)
        pageViews.values.forEach { $0.removeFromSuperview() }
        pageViews = [:]
        spareView?.removeFromSuperview()
        spareView = nil
        spare = Self.pageAfter(doc.note.pages)
        fillEdges()
        loadInk()
        canvas.contentSize = contentSize * canvas.zoomScale
        updateInsets()
        canvas.contentOffset = clamped(canvas.contentOffset)
        refresh()
        settle()
        model.pagesChanged()
    }

    // MARK: Touch

    private func setUpLasso() {
        lasso = LassoController(LassoController.Host(
            canvas: canvas,
            setInk: { [unowned self] in setInk($0, saves: $1) },
            records: { [unowned self] in doc.contents.values.flatMap(\.shapes) },
            adopt: { [unowned self] in shapes.adopt($0, records: $1) },
            undoManager: doc.undoManager,
            visibleCenter: { [unowned self] in canvas.bounds.inset(by: baseInsets).scaled(1 / canvas.zoomScale).center },
            picked: { [unowned self] in
                endEditing()
                becomeFirstResponder()
            }
        ))
        canvas.addSubview(lasso.view)
        canvas.addGestureRecognizer(lasso.twist)
        canvas.addGestureRecognizer(lasso.squeeze)
        // A finger moving what it picked up doesn't scroll the page.
        canvas.panGestureRecognizer.require(toFail: lasso.view.drag)
    }

    // MARK: Cut, copy and paste

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(cut(_:)), #selector(copy(_:)), #selector(delete(_:)), #selector(duplicate(_:)): lasso.hasSelection
        case #selector(paste(_:)): tools.tool == .lasso && editor == nil && lasso.canPaste
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    override func cut(_ sender: Any?) { lasso.cutInk() }
    override func copy(_ sender: Any?) { lasso.copyInk() }
    override func paste(_ sender: Any?) { lasso.pasteInk() }
    override func delete(_ sender: Any?) { lasso.deleteInk() }
    override func duplicate(_ sender: Any?) { lasso.duplicateInk() }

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
        holdStill.maximumNumberOfTouches = 1
        canvas.panGestureRecognizer.require(toFail: holdStill)
        for gesture in [tap, doubleTap, press, pointerDrag, holdStill] {
            gesture.delegate = self
            canvas.addGestureRecognizer(gesture)
        }
        let watcher = TouchWatcher()
        watcher.onFingerTap = { [weak self] in self?.fingersTapped($0) }
        watcher.onPencilLifted = { [weak self] in self?.tools.pencilSeen() }
        watcher.onMove = { [weak self] in self?.touchMoved($0, trail: $1) }
        watcher.delegate = self
        canvas.addGestureRecognizer(watcher)
        hover.addTarget(self, action: #selector(hovered))
        hover.delegate = self
        canvas.addGestureRecognizer(hover)
    }

    /// Two fingers undo and three redo.
    private func fingersTapped(_ count: Int) {
        guard editor == nil, !shapes.isTyping, count < 4 else { return }
        Task {
            // PencilKit may still be finishing the stroke that should be undone.
            for _ in 0..<8 where usingTool { try? await Task.sleep(for: .milliseconds(25)) }
            if count == 2 { model.undo(showing: true) } else { model.redo(showing: true) }
        }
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
        if tools.tool == .laser {
            if touch != nil { laser.draw(through: points, color: UIColor(hex: tools.laserColor), zoom: canvas.zoomScale) } else { laser.lift(fadingAfter: tools.laserTime) }
        }
        if tools.tool == .lasso, !hasSelection { lasso.follow(touch, through: points) }
        shapes.follow(hasSelection ? nil : touch, through: points, tool: tools.neatShapes ? tools.pencilKitTool as? PKInkingTool : nil)
        if inkReloadPending, !usingTool { inkReplaced() }
    }

    /// With a mouse, or a Pencil that can be sensed above the screen, the ring shows before anything is touched.
    @objc private func hovered() {
        let isOver = hover.state == .began || hover.state == .changed
        placeEraser(at: isOver ? hover.location(in: view) : nil)
        if tools.tool == .laser {
            laser.point(at: isOver ? hover.location(in: canvas) / canvas.zoomScale : nil, color: UIColor(hex: tools.laserColor), zoom: canvas.zoomScale)
        }
    }

    private func placeEraser(at point: CGPoint?) {
        guard let point, tools.tool == .eraser, !hasSelection else { return eraserRing.isHidden = true }
        let width = tools.erasesWholeStrokes ? EraserRing.wholeStrokeWidth : tools.eraserWidth
        eraserRing.show(at: point, width: width)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Ink the lasso picked up handles its own touches.
        if touch.view?.isDescendant(of: lasso.view) == true { return gesture is TouchWatcher }
        guard let editor: UIView = editor ?? shapes.editor, gesture !== tap || touch.view?.isDescendant(of: editor) == true else { return true }
        return gesture is TouchWatcher
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let passive: (UIGestureRecognizer) -> Bool = { $0 is TouchWatcher || $0 === self.hover }
        return passive(gesture) || passive(other) || (gesture === tap && other === doubleTap)
    }

    /// Ours come before PencilKit's own taps. Those open a menu that takes the keyboard from a text box just made.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === tap && other is UITapGestureRecognizer && other !== doubleTap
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
        if model.isFollowing { return followTapped() }
        let hadSelection = hasSelection, hadInk = lasso.hasSelection
        endEditing()
        lasso.deselect()
        if tools.tool == .text, !hadSelection, !isBoard, tap.location(in: canvas).y / canvas.zoomScale > layout.size.height { addSpare() }
        guard let (index, spot) = locate(tap) else { return }
        // The strip above the first page looks like part of it.
        let point = isBoard ? spot : CGPoint(x: spot.x, y: max(spot.y, 12))
        let page = doc.note.pages[index]
        // A tap on another shape goes straight to it; anywhere else just puts down what was held.
        if tools.tool != .text, let shape = shape(under: tap) {
            clearSelection()
            model.activeMark = nil
            return shapes.select(shape)
        }
        if tools.tool == .lasso, !hadSelection, !hadInk { lasso.tappedPaper(at: tap.location(in: lasso.view)) }
        guard !hadSelection, tools.tool != .lasso else { return }
        let content = doc.content(page.id)
        let slack = 4 / canvas.zoomScale
        if let item = content.items.last(where: { $0.frame.insetBy(dx: -slack, dy: -slack).contains(point) }) {
            return edit(item, on: page)
        }
        if tools.tool == .text {
            if let shape = shapes.writable(at: tap.location(in: canvas) / canvas.zoomScale) { return shapes.write(in: shape) }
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

    /// Pauses, or moves to another word while paused.
    private func followTapped() {
        guard model.isPaused else { return model.togglePause() }
        guard let (index, point) = locate(tap) else { return }
        Task {
            guard let word = await text(forPage: index).word(near: point, reach: 24) else { return }
            await model.follow(from: ReadingPosition(page: index, word: word))
        }
    }

    @objc private func doubleTapped() {
        guard model.readingMode != nil, !hasSelection, let (index, point) = locate(doubleTap) else { return }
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
        let wasSelected = model.shapes != nil
        model.shapes = selection
        guard wasSelected != (selection != nil) || selection == nil else { return }
        applyTool()
        becomeFirstResponder()
    }

    func setShapeFill(_ fill: ShapeFill?, all: Bool) { shapes.setFill(fill, all: all) }
    func setShapeOutline(_ hex: String, all: Bool) { shapes.setOutline(hex, all: all) }
    func setShapeThickness(_ width: CGFloat, all: Bool) { shapes.setThickness(width, all: all) }
    func typeInShape() { shapes.beginTyping() }
    func changeShapeTextSize(by step: CGFloat) { shapes.changeTextSize(by: step) }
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
        if shapes.editor != nil, !shapes.isTyping {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape)),
                    UIKeyCommand(title: "Delete shape", action: #selector(deleteShapes), input: UIKeyCommand.inputDelete),
                    UIKeyCommand(title: "Undo", action: #selector(undoEdit), input: "z", modifierFlags: .command)]
        }
        guard editor == nil, !shapes.isTyping else {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
        }
        if lasso.hasSelection {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape)),
                    UIKeyCommand(title: "Delete", action: #selector(delete(_:)), input: UIKeyCommand.inputDelete),
                    UIKeyCommand(title: "Duplicate", action: #selector(duplicate(_:)), input: "d", modifierFlags: .command),
                    UIKeyCommand(title: "Undo", action: #selector(undoEdit), input: "z", modifierFlags: .command),
                    UIKeyCommand(title: "Redo", action: #selector(redoEdit), input: "z", modifierFlags: [.command, .shift])]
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
        if let mode = model.readingMode, model.canRead {
            commands.append(key(" ", model.isReading ? "Pause or carry on" : mode.name, #selector(toggleReading)))
        }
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
                key("k", "Laser pointer", #selector(pickTool)),
            ]
        }
        return commands
    }

    @objc private func undoEdit() { model.undo() }
    @objc private func redoEdit() { model.redo() }
    @objc private func escape() {
        if model.isReading { model.stopReading() } else if hasSelection { endEditing() } else if lasso.hasSelection { lasso.deselect() } else { clearSelection(); model.activeMark = nil }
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
        let keys: [String: Tool] = ["v": .read, "p": .pen, "m": .highlighter, "e": .eraser, "l": .lasso, "t": .text, "k": .laser]
        if let tool = keys[command.input ?? ""] { tools.tool = tool }
    }
}

/// The whiteboard's background: one screenful of dots that shifts with the scroll, so the board can be huge.
private final class BoardGrid: UIView {
    private let tile = UIView()
    private struct Key: Equatable { let zoom: CGFloat, paper: Paper, isDark: Bool, spacing: CGFloat }
    private var key: Key?
    private var step: CGFloat = 24

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        addSubview(tile)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(offset: CGPoint, zoom: CGFloat, page: Page) {
        let wanted = Key(zoom: zoom, paper: page.paper, isDark: page.isDark, spacing: page.spacing)
        if key != wanted {
            key = wanted
            backgroundColor = page.paperColor
            step = page.spacing * zoom
            while step < 14 { step *= 2 }
            let step = step
            let image = UIGraphicsImageRenderer(size: CGSize(width: step, height: step)).image { context in
                page.lineColor.setFill()
                switch page.paper {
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
    var besideNotes = false
    let safeArea: EdgeInsets

    func makeUIViewController(context: Context) -> CanvasController {
        let controller = CanvasController(model: model)
        controller.safeArea = insets
        model.canvas = controller
        return controller
    }

    func updateUIViewController(_ controller: CanvasController, context: Context) {
        controller.besideNotes = besideNotes
        controller.safeArea = insets
    }

    private var insets: UIEdgeInsets { UIEdgeInsets(top: safeArea.top, left: safeArea.leading, bottom: safeArea.bottom, right: safeArea.trailing) }
}
