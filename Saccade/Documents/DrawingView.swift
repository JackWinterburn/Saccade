import Forme
import PencilKit

/// One drawing in a document. It does what a page of a notebook does, with the same shapes, lasso, text boxes and laser pointer,
/// but it's part of the text: it scrolls with it, grows as it's filled, and changes with the system's appearance.
final class DrawingView: UIView, InkEditing, InkPages, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    private let drawings: Drawings
    private weak var editor: BlockEditor?
    private var block: Block
    private let canvas = InkCanvas()
    private let paper = DrawingPaperView()
    /// Holds what's under the ink, scaled as the ink is.
    private let underlay = UIView()
    private var under: PageView!
    private(set) var shapes: ShapeController!
    private var lasso: LassoController!
    private let laser = LaserView()
    private var itemEditor: ItemEditor?
    private let tap = UITapGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    /// Keeps the document still under the laser pointer and the lasso.
    private let holdStill = UIPanGestureRecognizer()
    /// What scrolls the document, and anything in it that this is in.
    private var scrolls: [UIPanGestureRecognizer] = []
    /// What the shapes are, and the text boxes and photos.
    private var content: PageContent
    /// While several changes are made into one step: the ink and content before them.
    private var before: (ink: InkChange.Strokes, content: PageContent)?
    private var inkMoved = false
    /// Where the eraser has been since the last step.
    private var eraserPasses: [NeatCut.Pass] = []
    private var eraserTask: Task<Void, Never>?
    private let message = UILabel()
    private let grip = UIView()
    private let eraserRing = EraserRing()
    private let watcher = TouchWatcher()
    /// The ink as of the last step.
    private var recorded = InkChange.Strokes([])
    /// Stands in for the ink while the canvas changes size.
    private let picture = UIImageView()
    private var covered = CGRect.zero
    private var coverTask: Task<Void, Never>?
    private var fitTask: Task<Void, Never>?
    private var isShowing = false
    /// From the pen coming down until its stroke is part of the ink.
    private var isDrawing = false
    private var liftTask: Task<Void, Never>?
    private var waits = false
    private var heightBefore = 0.0

    var file: UUID? { Drawings.file(block.source) }
    var id: UUID { block.id }
    private var isActive: Bool { drawings.active == block.id }

    init(_ block: Block, _ drawings: Drawings, _ editor: BlockEditor) {
        (self.block, self.drawings, self.editor) = (block, drawings, editor)
        content = block.drawn
        super.init(frame: .zero)
        addSubview(paper)
        underlay.layer.anchorPoint = .zero
        underlay.isUserInteractionEnabled = false
        addSubview(underlay)
        layer.cornerRadius = 12
        layer.borderWidth = 1
        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.pinchGestureRecognizer?.isEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        clipsToBounds = true
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = "Drawing"
        canvas.accessibilityIdentifier = "drawing"
        canvas.onActivate = { [weak self] in
            guard let self, !isActive, message.isHidden else { return false }
            self.drawings.activate(self.block.id)
            return true
        }
        addSubview(canvas)
        message.text = "Waiting for this drawing"
        message.font = .kit(.detail)
        message.textColor = Theme.uiInkTwo
        message.textAlignment = .center
        addSubview(message)
        canvas.addSubview(laser)
        addSubview(eraserRing)

        grip.isAccessibilityElement = true
        grip.accessibilityLabel = "Resize drawing"
        let bar = UIView(frame: CGRect(x: 32, y: 10, width: 36, height: 5))
        bar.backgroundColor = Theme.uiEdge
        bar.layer.cornerRadius = 2.5
        grip.addSubview(bar)
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resized)))
        addSubview(grip)

        tap.addTarget(self, action: #selector(tapped))
        tap.delegate = self
        canvas.addGestureRecognizer(tap)
        watcher.delegate = self
        watcher.onFingerTap = { [weak self] in self?.fingersTapped($0) }
        watcher.onPencilLifted = { [weak self] in self?.drawings.tools.pencilSeen() }
        watcher.onMove = { [weak self] in self?.moved($0, trail: $1) }
        canvas.addGestureRecognizer(watcher)
        hover.addTarget(self, action: #selector(hovered))
        holdStill.maximumNumberOfTouches = 1
        for gesture in [hover, holdStill] {
            gesture.delegate = self
            canvas.addGestureRecognizer(gesture)
        }
        canvas.addInteraction(UIPencilInteraction(delegate: self))

        setUpTools()
        drawings.register(self)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown), name: UIResponder.keyboardDidShowNotification, object: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DrawingView, _) in
            view.matchAppearance()
            view.showContent()
            view.activeChanged()
        }
        showInk()
        activeChanged()
        observeTools()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var undoManager: UndoManager? { editor?.undoManager }
    override var canBecomeFirstResponder: Bool { true }
    /// The system's own three-finger gestures would undo a second time on top of ours.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        matchAppearance()
        // A stroke must be able to start where a drag would otherwise scroll the document.
        var above = superview
        scrolls = []
        while let view = above {
            if let scroll = view as? UIScrollView { scrolls.append(scroll.panGestureRecognizer) }
            above = view.superview
        }
        [canvas.drawingGestureRecognizer, holdStill, lasso.view.drag].forEach(comesFirst)
        // Once whatever put it here has finished with the caret.
        if isActive { DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() } }
    }

    /// PencilKit turns black ink light in dark mode, but goes on as it was when it was made, which is before it's in a window.
    /// Without this, a pen would write in black on black.
    private func matchAppearance() {
        let style = traitCollection.userInterfaceStyle
        guard canvas.overrideUserInterfaceStyle != style else { return }
        canvas.overrideUserInterfaceStyle = style
        shapes.preview.style = style
        canvas.tool = PKEraserTool(.vector)
        applyTool()
        showInk()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        fitCanvas()
        if canvas.contentSize != canvas.frame.size { canvas.contentSize = canvas.frame.size }
        if canvas.contentOffset != .zero { canvas.contentOffset = .zero }
        place()
        message.frame = bounds.insetBy(dx: 12, dy: 0)
        grip.frame = CGRect(x: bounds.midX - 50, y: bounds.maxY - 22, width: 100, height: 26)
    }

    /// Makes the canvas taller than what shows, to have somewhere to grow into. Not much taller: it costs memory, several
    /// times over.
    private func fitCanvas() {
        fitTask?.cancel()
        let size = CGSize(width: bounds.width, height: ((bounds.height + 300) / 400).rounded(.up) * 400)
        guard !isDrawing, canvas.frame.size != size else { return }
        // Not between one stroke and the next, unless the room has nearly run out.
        guard canvas.frame.width != size.width || canvas.frame.height < bounds.height + 80 || !isActive else {
            fitTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled, let self, !isDrawing { resizeCanvas(to: CGSize(width: bounds.width, height: size.height)) }
            }
            return
        }
        resizeCanvas(to: size)
    }

    private func resizeCanvas(to size: CGSize) {
        cover()
        let scale = size.width / DrawingEmbed.width
        // Or PencilKit would stretch the old ink to the new size and let it settle.
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.frame = CGRect(origin: .zero, size: size)
            // Before it's laid out, which is when PencilKit decides how much to draw. At the old scale it would leave some out.
            if abs(canvas.zoomScale - scale) > 0.0001 {
                canvas.minimumZoomScale = min(scale, canvas.minimumZoomScale)
                canvas.maximumZoomScale = scale
                canvas.minimumZoomScale = scale
                canvas.zoomScale = scale
            }
            canvas.contentSize = size
            canvas.contentOffset = .zero
            canvas.layoutIfNeeded()
            CATransaction.commit()
        }
    }

    /// PencilKit blanks its ink when its size changes, and takes a moment to draw it again. A picture of it stands in until then.
    private func cover() {
        coverTask?.cancel()
        if picture.superview == nil, window != nil, !canvas.drawing.strokes.isEmpty, canvas.zoomScale > 0 {
            let shown = CGRect(origin: .zero, size: bounds.size * (1 / canvas.zoomScale)), area = canvas.drawing.bounds.intersection(shown)
            guard !area.isNull, !area.isEmpty else { return }
            traitCollection.performAsCurrent { picture.image = canvas.drawing.image(from: area, scale: canvas.zoomScale * traitCollection.displayScale) }
            covered = area
            insertSubview(picture, aboveSubview: canvas)
            // Or both would show, and anything see-through would be twice as dark. Any less, and it wouldn't feel the next stroke.
            canvas.alpha = 0.011
        }
        guard picture.superview != nil else { return }
        picture.frame = covered.scaled(bounds.width / DrawingEmbed.width)
        coverTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.uncover()
        }
    }

    private func uncover() {
        coverTask?.cancel()
        picture.removeFromSuperview()
        canvas.alpha = 1
    }

    // MARK: Showing

    func show(_ block: Block) {
        let moved = block.source != self.block.source, changed = block.props["items"] != self.block.props["items"] || block.props["shapes"] != self.block.props["shapes"]
        self.block = block
        // What's being changed here is the later.
        if changed, before == nil { content = block.drawn }
        if moved { showInk() }
        showContent()
        setNeedsLayout()
    }

    /// Goes back to what the document says, whatever was in hand.
    func reread() {
        if let block = editor?.block(block.id) { self.block = block }
        content = block.drawn
        showContent()
    }

    /// Everything under the ink.
    private func showContent() {
        let page = page
        paper.show(page)
        under.restyle(page)
        under.show(content)
        shapes.refreshDecor()
    }

    private var page: Page { block.drawingPage(isDark: traitCollection.userInterfaceStyle == .dark) }

    /// Follows the canvas as its scale changes.
    private func place() {
        let zoom = canvas.zoomScale
        guard zoom > 0 else { return }
        paper.frame = bounds
        for view in [underlay, laser] {
            view.transform = CGAffineTransform(scaleX: zoom, y: zoom)
            view.layer.position = .zero
        }
        under.sharpen(zoom: zoom, screenScale: traitCollection.displayScale, visible: .zero)
        shapes.place()
        lasso.view.follow(zoom: zoom)
        placeEditor()
    }

    func showInk() {
        // Swapping the ink while the pen is down would lose the stroke being drawn, and so would doing it with some in hand.
        waits = isDrawing || shapes.isBusy || lasso.isBusy
        guard !waits, let file else { return }
        (eraserPasses, eraserTask) = ([], nil)
        let ink = drawings.drawing(file)
        if ink == nil { drawings.load(file) }
        message.isHidden = ink != nil
        canvas.drawingGestureRecognizer.isEnabled = ink != nil
        isShowing = true
        canvas.drawing = ink ?? PKDrawing()
        isShowing = false
        recorded = InkChange.Strokes(canvas.drawing.strokes)
        lasso.inkChanged(recorded.strokes)
        shapes.refreshDecor()
    }

    func activeChanged() {
        let line = isActive ? Theme.uiMark : Theme.uiHairline
        layer.borderColor = line.resolvedColor(with: traitCollection).cgColor
        grip.isHidden = !isActive
        if !isActive {
            eraserRing.isHidden = true
            laser.clear()
        }
        applyTool()
        takeFocus()
        // Giving up focus alone would hand it to the text around this, and bring the keyboard up.
        if !isActive, isFirstResponder { editor?.endEditing() }
    }

    func takeFocus() { if isActive, window != nil, !isFirstResponder, !isTyping { _ = becomeFirstResponder() } }

    private func observeTools() {
        withObservationTracking { applyTool() } onChange: { [weak self] in Task { @MainActor in self?.observeTools() } }
    }

    private func applyTool() {
        let tools = drawings.tools
        finishErasing()
        // Picking up a pen puts down the photo or text box; a pen already in hand waits until that's done.
        if appliedTool != tools.tool, tools.tool.draws { endEditing() }
        appliedTool = tools.tool
        if tools.tool != .laser { laser.clear() }
        if tools.tool != .lasso || !isActive { lasso.deselect() }
        canvas.isDrawingEnabled = tools.pencilKitTool != nil && !hasSelection
        let draws = isActive && (EditorModel.isMac || tools.fingerDraws)
        holdStill.isEnabled = isActive && !hasSelection && (tools.tool == .laser || tools.tool == .lasso)
        holdStill.allowedTouchTypes = ([.pencil, .indirectPointer] + (tools.fingerDraws ? [.direct] : []) as [UITouch.TouchType]).map { $0.rawValue as NSNumber }
        if tools.tool != .eraser { eraserRing.isHidden = true }
        // White is for black paper. Here, black turns white by itself in dark mode.
        if tools.tool == .highlighter || tools.tool == .eraser, let tool = tools.pencilKitTool {
            canvas.tool = tool
        } else {
            let color = InkColor.adapted(tools.penColor, toDark: false) ?? tools.penColor
            canvas.tool = PKInkingTool(tools.penStyle.ink, color: UIColor(hex: color), width: tools.penWidth * tools.penStyle.widthFactor)
        }
        // A Pencil can always start drawing. A finger or a mouse has to choose the drawing first, as it might only be scrolling.
        canvas.drawingPolicy = draws ? .anyInput : .pencilOnly
        // PencilKit counts a mouse as a Pencil, so the click that chooses a drawing would leave a dot on it.
        let types: [UITouch.TouchType] = draws ? [.pencil, .direct, .indirectPointer] : [.pencil]
        canvas.drawingGestureRecognizer.allowedTouchTypes = types.map { $0.rawValue as NSNumber }
    }
    private var appliedTool: Tool?

    // MARK: Drawing

    @objc private func tapped() {
        guard message.isHidden else { return }
        if isActive { return tappedPage() }
        // Once the tap is over, or PencilKit takes the end of it for a dot.
        DispatchQueue.main.async { [self] in drawings.activate(block.id) }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        liftTask?.cancel()
        liftTask = nil
        isDrawing = true
        drawings.barFade.began()
        fitTask?.cancel()
        if drawings.tools.tool == .eraser { uncover() } else { canvas.alpha = 1 }
    }

    /// PencilKit says this a moment before it adds the stroke. Until it has, the ink on the canvas mustn't be touched, or the
    /// stroke would be lost from the screen.
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        // Not while a neat shape is still in hand: the lift brings the bars back.
        if !shapes.isHolding { drawings.barFade.ended() }
        liftTask = Task { [weak self] in
            // Nothing changes when the eraser meets no ink.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.finishStroke() }
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isShowing else { return }
        if let tool = canvas.tool as? PKInkingTool, let stroke = canvas.drawing.strokes.last, stroke.ink.color.hex == tool.color.hex { shapes.drew(stroke, with: tool) }
        if liftTask != nil { finishStroke() } else if !isDrawing || drawings.tools.tool != .eraser { record() }
        shapes.refreshDecor()
    }

    private func finishStroke() {
        liftTask?.cancel()
        liftTask = nil
        isDrawing = false
        if eraserPasses.isEmpty { record() } else {
            // Wait for a pause: the ink may need swapping, and PencilKit drops a touch that lands in the middle of that.
            eraserTask?.cancel()
            eraserTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { self?.finishErasing() }
            }
        }
        // Not before the stroke is done: the keyboard going away can move the page.
        if !isActive { drawings.activate(block.id) }
        if waits, eraserTask == nil { showInk() }
        setNeedsLayout()
    }

    /// Records what the eraser has done, without waiting for the pause.
    private func finishErasing() {
        guard !isDrawing, eraserTask != nil else { return }
        eraserTask?.cancel()
        eraserTask = nil
        let old = recorded.strokes, masked = canvas.drawing.strokes.count { $0.mask != nil }
        let strokes = NeatCut.repaired(canvas.drawing.strokes, before: old, eraser: eraserPasses, newID: shapes.newID)
        eraserPasses = []
        if strokes.count(where: { $0.mask != nil }) != masked { put(strokes) }
        grouped {
            record()
            // Words in a shape that has just been partly rubbed out become a text box in the same place.
            let freed = shapes.freedText(from: old, to: strokes)
            if !freed.isEmpty { edit(block.id) { $0.items += freed.map { Item(kind: .text, frame: $0.frame, text: $0.text, fontSize: $0.size) } } }
        }
        shapes.refreshDecor()
        if waits { showInk() }
    }

    private func put(_ strokes: [PKStroke]) {
        isShowing = true
        canvas.drawing = PKDrawing(strokes: strokes)
        isShowing = false
    }

    /// For shapes and the lasso. `saves` is false while they've only borrowed some.
    private func setInk(_ strokes: [PKStroke], saves: Bool) {
        put(strokes)
        lasso.inkChanged(strokes)
        shapes.refreshDecor()
        guard saves else { return }
        record()
        if waits, before == nil { showInk() }
    }

    private func record() {
        guard before == nil else { return inkMoved = true }
        let ink = canvas.drawing, strokes = InkChange.Strokes(ink.strokes)
        guard let change = InkChange(from: recorded, to: strokes) else { return }
        recorded = strokes
        drawings.drew(change, to: ink, in: block.id, missed: waits)
        recordedInk(change, ink)
    }

    private func recordedInk(_ change: InkChange, _ ink: PKDrawing) {
        if change.new.isEmpty || drawings.tools.tool == .eraser {
            // Not from inside PencilKit's own callback, which still has the stroke to finish.
            Task { [drawings] in drawings.tools.returnEraser() }
            return
        }
        makeRoom(below: ink.bounds.maxY)
    }

    /// Grows the drawing so there's always a little left below what's written.
    private func makeRoom(below y: Double) {
        var needed = (y + DrawingEmbed.room).rounded(.up)
        if isDrawing { needed = min(needed, (canvas.frame.height * DrawingEmbed.width / bounds.width).rounded(.down)) }
        if needed > DrawingEmbed.height(block) { editor?.change(block.id, undoable: false) { $0.props["height"] = .number(needed) } }
    }

    private func fingersTapped(_ count: Int) {
        guard isActive, !isTyping, count == 2 || count == 3 else { return }
        Task { [weak self] in
            // PencilKit may still be finishing the stroke that should be undone.
            for _ in 0..<8 where self?.isDrawing == true { try? await Task.sleep(for: .milliseconds(25)) }
            self?.finish()
            self?.editor?.run(count == 2 ? .undo : .redo)
        }
    }

    /// A finger or a mouse has to choose the drawing first, as it might only be scrolling.
    private func draws(_ touch: UITouch) -> Bool { touch.type == .pencil || (isActive && (touch.type != .direct || drawings.tools.fingerDraws)) }

    private func moved(_ touch: UITouch?, trail: [UITouch]) {
        let tools = drawings.tools, zoom = canvas.zoomScale
        guard zoom > 0 else { return }
        // PencilKit doesn't promise to say that a stroke it gave up on has ended, so the lift says so too.
        if touch.map(draws) != true { drawings.barFade.ended() }
        let touch = touch.flatMap { draws($0) ? $0 : nil }, points = trail.map { $0.preciseLocation(in: canvas) / zoom }
        // Under the pen as it goes, and not only once it's lifted.
        if isDrawing, tools.tool != .eraser, let touch { makeRoom(below: touch.location(in: self).y / zoom) }
        placeEraser(at: touch?.preciseLocation(in: self))
        if let touch, tools.tool == .eraser, !tools.erasesWholeStrokes {
            if touch.phase == .began || eraserPasses.isEmpty {
                // Left over from a touch that rubbed nothing out.
                if eraserTask == nil { eraserPasses = [] }
                eraserPasses.append(NeatCut.Pass(radius: tools.eraserWidth / 2 / zoom))
            }
            eraserPasses[eraserPasses.count - 1].points += points
        }
        if tools.tool == .laser {
            if touch != nil { laser.draw(through: points, color: UIColor(hex: tools.laserColor), zoom: zoom) } else { laser.lift(fadingAfter: tools.laserTime) }
        }
        if tools.tool == .lasso, !hasSelection { lasso.follow(touch, through: points) }
        shapes.follow(hasSelection ? nil : touch, through: points, tool: tools.neatShapes && [.pen, .highlighter].contains(tools.tool) ? canvas.tool as? PKInkingTool : nil)
    }

    /// With a mouse, or a Pencil that can be sensed above the screen, the ring shows before anything is touched.
    @objc private func hovered() {
        let isOver = isActive && (hover.state == .began || hover.state == .changed)
        placeEraser(at: isOver ? hover.location(in: self) : nil)
        if drawings.tools.tool == .laser {
            laser.point(at: isOver ? hover.location(in: canvas) / canvas.zoomScale : nil, color: UIColor(hex: drawings.tools.laserColor), zoom: canvas.zoomScale)
        }
    }

    private func placeEraser(at point: CGPoint?) {
        let tools = drawings.tools
        guard let point, tools.tool == .eraser, !hasSelection else { return eraserRing.isHidden = true }
        eraserRing.show(at: point, width: tools.erasesWholeStrokes ? EraserRing.wholeStrokeWidth : tools.eraserWidth)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) { perform(UIPencilInteraction.preferredTapAction) }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction) }
    }

    private func perform(_ action: UIPencilPreferredAction) {
        guard isActive, action != .ignore, action != .runSystemShortcut else { return }
        drawings.tools.pencilSwitched(toPrevious: action == .switchPrevious)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        [watcher, hover].contains { $0 === recognizer || $0 === other }
    }

    /// PencilKit answers a tap with a menu for selecting and making space, which would come up with the tap that chooses a drawing.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        recognizer === tap && other is UITapGestureRecognizer && other.view?.isDescendant(of: canvas) == true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Ink the lasso picked up handles its own touches, and so does anything else that's selected.
        if touch.view?.isDescendant(of: lasso.view) == true { return recognizer is TouchWatcher }
        guard let selected: UIView = itemEditor ?? shapes.editor, recognizer !== tap || touch.view?.isDescendant(of: selected) == true else { return true }
        return recognizer is TouchWatcher
    }

    // MARK: Shapes, the lasso, text and photos

    private func setUpTools() {
        under = PageView(page: page, width: DrawingEmbed.width, isFirst: true, isBoard: true, renderer: PageRenderer(pdf: nil)) { [weak editor] in editor?.image($0) ?? URL(filePath: "/dev/null") }
        underlay.addSubview(under)
        shapes = ShapeController(ShapeController.Host(
            canvas: canvas, pages: self,
            page: { [id = block.id] _ in id },
            setInk: { [unowned self] in setInk($0, saves: $1) },
            selectionChanged: { [unowned self] in shapesSelected($0) },
            decorChanged: { [unowned self] in under.show(shapes.decor, origin: .zero, typing: shapes.typingID) }
        ))
        lasso = LassoController(LassoController.Host(
            canvas: canvas,
            setInk: { [unowned self] in setInk($0, saves: $1) },
            records: { [unowned self] in content.shapes },
            adopt: { [unowned self] in shapes.adopt($0, records: $1) },
            grouped: { [unowned self] in grouped($0) },
            visibleCenter: { [unowned self] in visibleCenter },
            picked: { [unowned self] in
                endEditing()
                takeFocus()
            },
            holds: { [unowned self] holds in scrolls.forEach { $0.isEnabled = !holds } }
        ))
        canvas.addSubview(lasso.view)
        canvas.addGestureRecognizer(lasso.twist)
        canvas.addGestureRecognizer(lasso.squeeze)
        under.show(content)
        paper.show(page)
    }

    /// The document waits to see whether a drag is this before it scrolls.
    private func comesFirst(_ gesture: UIGestureRecognizer) { scrolls.forEach { $0.require(toFail: gesture) } }

    /// The middle of what's on screen, in the drawing's own measurements.
    private var visibleCenter: CGPoint {
        var shown = bounds
        if let window { shown = shown.intersection(convert(window.bounds, from: window)) }
        return (shown.isNull || shown.isEmpty ? bounds : shown).scaled(1 / canvas.zoomScale).center
    }

    var hasInkSelection: Bool { lasso.hasSelection }
    /// Something on it is selected, so touches belong to that and not to the tool.
    private var hasSelection: Bool { itemEditor != nil || shapes.editor != nil }
    private var isTyping: Bool { shapes.isTyping || itemEditor?.textView.isFirstResponder == true }

    var contents: [UUID: PageContent] { [block.id: content] }
    func isDark(_ page: UUID) -> Bool { traitCollection.userInterfaceStyle == .dark }

    func edit(_ page: UUID, _ change: (inout PageContent) -> Void) {
        let old = content
        change(&content)
        guard content != old else { return }
        under.show(content)
        if before == nil { drew(nil, (old, content)) }
    }

    func grouped(_ body: () -> Void) {
        guard before == nil else { return body() }
        before = (recorded, content)
        inkMoved = false
        body()
        guard let (ink, old) = before else { return }
        before = nil
        var change: InkChange?
        if inkMoved {
            recorded = InkChange.Strokes(canvas.drawing.strokes)
            change = InkChange(from: ink, to: recorded)
        }
        if change != nil || content != old { drew(change, content == old ? nil : (old, content)) }
        if waits { showInk() }
    }

    private func drew(_ change: InkChange?, _ things: (old: PageContent, new: PageContent)?) {
        let ink = canvas.drawing
        drawings.drew(change, to: ink, content: things, in: block.id, missed: waits)
        if let change { recordedInk(change, ink) }
        if let bottom = content.items.map(\.frame.maxY).max() { makeRoom(below: bottom - DrawingEmbed.room + 16) }
        shapes.refreshDecor()
    }

    private func shapesSelected(_ selection: ShapeSelection?) {
        drawings.selected(selection)
        if let pan = shapes?.editor?.pan, pan !== shapesPan {
            shapesPan = pan
            comesFirst(pan)
        }
        applyTool()
        takeFocus()
    }
    private weak var shapesPan: UIPanGestureRecognizer?

    /// Puts down whatever is in hand, and records it.
    func finish() {
        finishErasing()
        endEditing()
    }

    func endEditing() {
        // The keyboard goes with whatever has it, and mustn't end up in the words around this.
        if isTyping { _ = becomeFirstResponder() }
        shapes.deselect()
        guard let editor = itemEditor else { return }
        itemEditor = nil
        if editor.item.kind == .text {
            commit(editor.item)
            editor.onCommit = nil
        }
        editor.removeFromSuperview()
        under.liftedItem = nil
        drawings.editing(nil)
        applyTool()
        takeFocus()
    }

    private func tappedPage() {
        takeFocus()
        let tools = drawings.tools, point = tap.location(in: canvas) / canvas.zoomScale
        guard tools.pencilKitTool == nil || !(EditorModel.isMac || tools.fingerDraws) || hasSelection, tools.tool != .laser else { return }
        let hadSelection = hasSelection, hadInk = lasso.hasSelection
        endEditing()
        lasso.deselect()
        // A tap on another shape goes straight to it; anywhere else just puts down what was held.
        if tools.tool != .text, let shape = shapes.hit(point, inside: tools.tool == .lasso) { return shapes.select(shape) }
        if tools.tool == .lasso, !hadSelection, !hadInk { lasso.tappedPaper(at: tap.location(in: lasso.view)) }
        guard !hadSelection, tools.tool != .lasso else { return }
        let slack = 4 / canvas.zoomScale
        if let item = content.items.last(where: { $0.frame.insetBy(dx: -slack, dy: -slack).contains(point) }) { return edit(item) }
        guard tools.tool == .text else { return }
        if let shape = shapes.writable(at: point) { return shapes.write(in: shape) }
        let size = 17.0, page = page
        let frame = CGRect(x: min(point.x, page.width - 60), y: max(point.y - size * 0.7, 0), width: max(140, page.width - 24 - point.x), height: size * 1.6)
        edit(Item(kind: .text, frame: frame, fontSize: size))
    }

    func insertPhoto(named name: String, size: CGSize) {
        let page = page, scale = min(page.width * 0.5 / size.width, 360 / size.height, 1), fitted = size * scale, center = visibleCenter
        let frame = CGRect(x: center.x - fitted.width / 2, y: max(center.y - fitted.height / 2, 8), width: fitted.width, height: fitted.height)
        let item = Item(kind: .photo, frame: frame, photo: name)
        edit(block.id) { $0.items.append(item) }
        edit(item)
    }

    private func edit(_ item: Item) {
        endEditing()
        // Growing gives a box somewhere to be moved to.
        var page = page
        page.height = max(page.height, canvas.bounds.height / canvas.zoomScale)
        let editor = ItemEditor(undo: UndoManager(), item: item, page: page, zoom: canvas.zoomScale) { [weak self] in self?.editor?.image($0) ?? URL(filePath: "/dev/null") }
        editor.onMove = { [weak self] in self?.placeEditor() }
        editor.onCommit = { [weak self] in self?.commit($0) }
        canvas.addSubview(editor)
        [editor.movePan, editor.resizePan].forEach(comesFirst)
        itemEditor = editor
        drawings.editing(item)
        under.liftedItem = item.id
        placeEditor()
        applyTool()
        if item.kind == .text { editor.textView.becomeFirstResponder() }
    }

    private func placeEditor() {
        guard let itemEditor else { return }
        itemEditor.zoom = canvas.zoomScale
        itemEditor.frame = itemEditor.item.frame.scaled(canvas.zoomScale)
        itemEditor.setNeedsLayout()
    }

    private func commit(_ item: Item) {
        let isEmpty = item.kind == .text && item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        edit(block.id) { content in
            if let index = content.items.firstIndex(where: { $0.id == item.id }) {
                if isEmpty { content.items.remove(at: index) } else { content.items[index] = item }
            } else if !isEmpty {
                content.items.append(item)
            }
        }
    }

    func deleteEditedItem() {
        guard let editor = itemEditor else { return }
        if isTyping { _ = becomeFirstResponder() }
        editor.onCommit = nil
        itemEditor = nil
        editor.removeFromSuperview()
        under.liftedItem = nil
        drawings.editing(nil)
        edit(block.id) { $0.items.removeAll { $0.id == editor.item.id } }
        applyTool()
        takeFocus()
    }

    func changeFontSize(by step: CGFloat) {
        guard let itemEditor else { return }
        itemEditor.setFontSize(min(max(itemEditor.item.fontSize + step, 8), 96))
    }

    /// The document keeps its own caret clear of the keyboard, but knows nothing of what's typed in here.
    @objc private func keyboardShown() {
        guard isTyping, let scroll = scrolls.last?.view as? UIScrollView else { return }
        guard let typed = itemEditor?.frame ?? shapes.typingFrame(within: bounds.height) else { return }
        scroll.scrollRectToVisible(canvas.convert(typed, to: scroll).insetBy(dx: 0, dy: -24), animated: true)
    }

    // MARK: Keyboard

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(cut(_:)), #selector(copy(_:)), #selector(delete(_:)), #selector(duplicate(_:)): lasso.hasSelection
        case #selector(paste(_:)): isActive && drawings.tools.tool == .lasso && itemEditor == nil && lasso.canPaste
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    override func cut(_ sender: Any?) { lasso.cutInk() }
    override func copy(_ sender: Any?) { lasso.copyInk() }
    override func paste(_ sender: Any?) { lasso.pasteInk() }
    override func delete(_ sender: Any?) { lasso.deleteInk() }
    override func duplicate(_ sender: Any?) { lasso.duplicateInk() }

    override var keyCommands: [UIKeyCommand]? {
        guard isActive else { return nil }
        var commands = [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
        guard !isTyping else { return commands }
        if shapes.editor != nil || itemEditor != nil || lasso.hasSelection { commands.append(UIKeyCommand(title: "Delete", action: #selector(deleteSelected), input: UIKeyCommand.inputDelete)) }
        if lasso.hasSelection { commands.append(UIKeyCommand(title: "Duplicate", action: #selector(duplicate(_:)), input: "d", modifierFlags: .command)) }
        guard !hasSelection else { return commands }
        for action in AppAction.all(in: .tools) {
            guard let shortcut = action.shortcut, shortcut.isPlain else { continue }
            commands.append(UIKeyCommand(title: action.title(in: .shared), action: #selector(runAction), input: shortcut.input, modifierFlags: shortcut.modifiers, propertyList: action.rawValue))
        }
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func runAction(_ sender: UICommand) { if let action = MenuBar.action(of: sender) { AppState.shared.perform(action) } }

    @objc private func deleteSelected() {
        if shapes.editor != nil { shapes.delete() } else if itemEditor != nil { deleteEditedItem() } else { lasso.deleteInk() }
    }

    /// Puts down what's selected, and after that the drawing itself.
    @objc private func escape() {
        if hasSelection { endEditing() } else if lasso.hasSelection { lasso.deselect() } else { drawings.activate(nil) }
    }

    // MARK: Resizing

    @objc private func resized(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { heightBefore = DrawingEmbed.height(block) }
        guard pan.state == .began || pan.state == .changed else { return }
        let scale = bounds.width / DrawingEmbed.width, ink = max(canvas.drawing.strokes.isEmpty ? 0 : canvas.drawing.bounds.maxY + 8, content.items.map(\.frame.maxY).max() ?? 0)
        let height = max(heightBefore + pan.translation(in: window).y / scale, ink, DrawingEmbed.shortest).rounded()
        editor?.change(block.id, name: "Resize", joining: "resize") { $0.props["height"] = .number(height) }
    }
}

/// The lines, boxes or dots of a drawing's paper. The paper itself is the document's.
private final class DrawingPaperView: UIView {
    private var page = Page.blank(.plain)

    init() {
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ page: Page) {
        isHidden = page.paper == .plain
        guard page != self.page else { return }
        self.page = page
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        let scale = bounds.width / page.width
        context.scaleBy(x: scale, y: scale)
        PageRenderer.drawLines(page, clip: rect.scaled(1 / scale), in: context)
    }
}
