import Forme
import PencilKit

/// The ink in a document. Each drawing is a file beside the document, stored like the ink on a page, so two devices
/// drawing on the same one are merged stroke by stroke. The block only says which file, and how tall.
@MainActor @Observable
final class Drawings {
    static let kind = BlockKind("drawing")

    /// The block being drawn on, which has the toolbar.
    private(set) var active: UUID?
    @ObservationIgnored let tools = ToolState()
    @ObservationIgnored weak var editor: BlockEditor?
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var ink: [UUID: PKDrawing] = [:]
    /// What was last read or written, to know another device's changes from our own.
    @ObservationIgnored private var known: [UUID: Data] = [:]
    @ObservationIgnored private var dirty: Set<UUID> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var writing = 0
    @ObservationIgnored private let views = NSHashTable<DrawingView>.weakObjects()
    @ObservationIgnored private let disk: LibraryDisk
    @ObservationIgnored private let note: UUID

    init(_ disk: LibraryDisk, note: UUID) {
        self.disk = disk
        self.note = note
    }

    /// The file a drawing's block says it's in.
    nonisolated static func file(_ source: String?) -> UUID? {
        guard let source, source.hasSuffix(".ink") else { return nil }
        return UUID(uuidString: ((source as NSString).lastPathComponent as NSString).deletingPathExtension)
    }

    // MARK: Drawing

    /// Puts a new one in at the caret, ready to draw on.
    func insert() {
        guard let editor else { return }
        let file = UUID()
        let block = Block(Self.kind, props: ["source": .string("\(file.uuidString).ink"), "width": .number(DrawingEmbed.width), "height": .number(DrawingEmbed.newHeight)])
        // Saved even while blank, so other devices can tell a blank drawing from one still on its way.
        set(PKDrawing(), file: file)
        if tools.tool == .eraser { tools.tool = .pen }
        activate(block.id)
        editor.insert([block])
    }

    func activate(_ id: UUID?) {
        if id != nil, ![.pen, .highlighter, .eraser].contains(tools.tool) { tools.tool = .pen }
        guard active != id else { return }
        active = id
        for view in views.allObjects { view.activeChanged() }
    }

    /// A tool's settings are open. On Mac that takes the focus from the drawing, and it would fall to the words around it.
    func choosing(_ isChoosing: Bool) {
        editor?.keepsFocusAway = isChoosing
        if !isChoosing { for view in views.allObjects { view.takeFocus() } }
    }

    /// The one being drawn on may have been deleted, or its insertion undone.
    func documentChanged() { if let active, editor?.block(active) == nil { activate(nil) } }

    func register(_ view: DrawingView) { views.add(view) }

    func drawing(_ file: UUID) -> PKDrawing? { ink[file] }

    /// One step of drawing in a block, which can be undone.
    /// `missed` means other ink came while the pen was down, and isn't in `new`.
    func drew(_ change: InkChange, to new: PKDrawing, in block: UUID, missed: Bool) {
        separate(block)
        guard let file = file(of: block) else { return }
        // A synced block can be on screen twice.
        defer { show(file, except: block) }
        set(missed ? PKDrawing(strokes: change.reversed.undone(in: (ink[file] ?? PKDrawing()).strokes)) : new, file: file)
        editor?.recordUndo("Drawing", undo: { [weak self] in self?.apply(change, to: block) }, redo: { [weak self] in self?.apply(change.reversed, to: block) })
    }

    private func apply(_ change: InkChange, to block: UUID) {
        guard let file = file(of: block), let now = ink[file] else { return }
        set(PKDrawing(strokes: change.undone(in: now.strokes)), file: file)
        show(file)
    }

    private func file(of block: UUID) -> UUID? { Self.file(editor?.block(block)?.source) }

    /// A copied block starts out sharing its ink. Drawing on it gives it ink of its own.
    private func separate(_ block: UUID) {
        guard let editor, let source = editor.block(block)?.source else { return }
        // So does one that came out of a synced block, which still has it.
        guard editor.count(ofSource: source) > 1 || (disk.isShared(source) && editor.syncedID(holding: block) == nil) else { return }
        let file = UUID()
        ink[file] = Self.file(source).flatMap { ink[$0] }
        editor.change(block, undoable: false) { $0.props["source"] = .string("\(file.uuidString).ink") }
    }

    private func set(_ drawing: PKDrawing, file: UUID) {
        ink[file] = drawing
        dirty.insert(file)
        onChange()
    }

    private func show(_ file: UUID, except block: UUID? = nil) { for view in views.allObjects where view.file == file && view.id != block { view.showInk() } }

    /// A file was copied under another name, which its block will have from now on.
    func renamed(_ source: String, to name: String) {
        guard let old = Self.file(source), let new = Self.file(name), ink[new] == nil else { return }
        (ink[new], known[new]) = (ink[old], known[old])
        if dirty.contains(old) { dirty.insert(new) }
    }

    // MARK: Files

    func load(_ file: UUID) {
        guard ink[file] == nil else { return }
        Task { await read(file) }
    }

    /// Brings in what another device drew, unless there's something here it hasn't seen, which will be saved over it.
    func reload() async { for file in Set(ink.keys).union(views.allObjects.compactMap(\.file)) { await read(file) } }

    private func read(_ file: UUID) async {
        var data: Data?, before: Int
        repeat {
            while writing > 0 { try? await Task.sleep(for: .milliseconds(50)) }
            before = generation
            data = await disk.ink(file, note: note)
        } while before != generation
        guard let data, data != known[file], !dirty.contains(file), let drawing = try? PKDrawing(data: data) else { return }
        known[file] = data
        ink[file] = drawing
        show(file)
    }

    /// A drawing that came with blocks pasted from another document.
    func keep(_ data: Data, as file: UUID) {
        guard ink[file] == nil, let drawing = try? PKDrawing(data: data) else { return }
        set(drawing, file: file)
        show(file)
    }

    func save() async throws {
        writing += 1
        generation += 1
        defer {
            writing -= 1
            generation += 1
        }
        for file in dirty {
            guard let data = ink[file]?.dataRepresentation() else { continue }
            dirty.remove(file)
            let last = known[file]
            known[file] = data
            do {
                try await disk.writeInk(data, file, note: note)
            } catch {
                known[file] = last
                dirty.insert(file)
                throw error
            }
        }
    }
}

extension InkChange {
    var reversed: InkChange { InkChange(start: start, old: new, new: old) }
}

/// A space in a document to draw in. Everything is measured as if it were `width` across, and scaled to fit.
struct DrawingEmbed: BlockEmbed {
    static let width = 720.0, newHeight = 260.0, shortest = 80.0
    /// Kept clear below what's written.
    static let room = 72.0

    /// Not needed for printing.
    let drawings: Drawings?

    var isInteractive: Bool { true }

    static func height(_ block: Block) -> Double { max(block.props["height"]?.number ?? newHeight, shortest) }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { (Self.height(block) * width / Self.width).rounded() }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { drawings.map { DrawingView(block, $0, editor) } ?? UIView() }

    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? DrawingView)?.show(block) }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard let url = block.source.flatMap(image), let drawing = (try? Data(contentsOf: url)).flatMap({ try? PKDrawing(data: $0) }) else { return }
        let scale = rect.width / Self.width, area = drawing.bounds.intersection(CGRect(x: 0, y: 0, width: Self.width, height: Self.height(block)))
        guard !area.isNull, !area.isEmpty else { return }
        drawing.image(from: area, scale: 3).draw(in: CGRect(x: rect.minX + area.minX * scale, y: rect.minY + area.minY * scale, width: area.width * scale, height: area.height * scale))
    }

    /// For apps that can't read ink.
    static func png(_ block: Block, _ drawing: PKDrawing) -> Data? {
        let size = CGSize(width: width, height: height(block)), settings = UIGraphicsImageRendererFormat()
        settings.scale = 2
        settings.opaque = true
        return UIGraphicsImageRenderer(size: size, format: settings).pngData { output in
            UIColor.white.setFill()
            output.fill(CGRect(origin: .zero, size: size))
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent { drawing.image(from: CGRect(origin: .zero, size: size), scale: 2).draw(at: .zero) }
        }
    }
}

final class DrawingView: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    private let drawings: Drawings
    private weak var editor: BlockEditor?
    private var block: Block
    private let canvas = InkCanvas()
    private let tap = UITapGestureRecognizer()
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
        super.init(frame: .zero)
        layer.cornerRadius = 8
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
        addSubview(canvas)
        message.text = "Waiting for this drawing"
        message.font = .preferredFont(forTextStyle: .footnote)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        addSubview(message)
        addSubview(eraserRing)

        grip.isAccessibilityElement = true
        grip.accessibilityLabel = "Resize drawing"
        let bar = UIView(frame: CGRect(x: 32, y: 10, width: 36, height: 5))
        bar.backgroundColor = .tertiaryLabel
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
        watcher.onMove = { [weak self] touch, _ in self?.moved(touch) }
        canvas.addGestureRecognizer(watcher)
        canvas.addInteraction(UIPencilInteraction(delegate: self))

        drawings.register(self)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DrawingView, _) in
            view.matchAppearance()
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
        while let view = above {
            (view as? UIScrollView)?.panGestureRecognizer.require(toFail: canvas.drawingGestureRecognizer)
            above = view.superview
        }
        // Once whatever put it here has finished with the caret.
        if isActive { DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() } }
    }

    /// PencilKit turns black ink light in dark mode, but goes on as it was when it was made, which is before it's in a window.
    /// Without this, a pen would write in black on black.
    private func matchAppearance() {
        let style = traitCollection.userInterfaceStyle
        guard canvas.overrideUserInterfaceStyle != style else { return }
        canvas.overrideUserInterfaceStyle = style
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
        let moved = block.source != self.block.source
        self.block = block
        if moved { showInk() }
        setNeedsLayout()
    }

    func showInk() {
        // Swapping the ink while the pen is down would lose the stroke being drawn.
        waits = isDrawing
        guard !waits, let file else { return }
        let ink = drawings.drawing(file)
        if ink == nil { drawings.load(file) }
        message.isHidden = ink != nil
        canvas.drawingGestureRecognizer.isEnabled = ink != nil
        isShowing = true
        canvas.drawing = ink ?? PKDrawing()
        isShowing = false
        recorded = InkChange.Strokes(canvas.drawing.strokes)
    }

    func activeChanged() {
        let line = isActive ? Theme.uiAccent : UIColor.separator
        layer.borderColor = line.resolvedColor(with: traitCollection).cgColor
        grip.isHidden = !isActive
        if !isActive { eraserRing.isHidden = true }
        applyTool()
        takeFocus()
        // Giving up focus alone would hand it to the text around this, and bring the keyboard up.
        if !isActive, isFirstResponder { editor?.endEditing() }
    }

    func takeFocus() { if isActive, window != nil, !isFirstResponder { _ = becomeFirstResponder() } }

    private func observeTools() {
        withObservationTracking { applyTool() } onChange: { [weak self] in Task { @MainActor in self?.observeTools() } }
    }

    private func applyTool() {
        let tools = drawings.tools
        // White is for black paper. Here, black turns white by itself in dark mode.
        if tools.tool == .highlighter || tools.tool == .eraser, let tool = tools.pencilKitTool {
            canvas.tool = tool
        } else {
            let color = InkColor.adapted(tools.penColor, toDark: false) ?? tools.penColor
            canvas.tool = PKInkingTool(tools.penStyle.ink, color: UIColor(hex: color), width: tools.penWidth * tools.penStyle.widthFactor)
        }
        // A Pencil can always start drawing. A finger or a mouse has to choose the drawing first, as it might only be scrolling.
        canvas.drawingPolicy = isActive && (EditorModel.isMac || tools.fingerDraws) ? .anyInput : .pencilOnly
        if tools.tool != .eraser { eraserRing.isHidden = true }
    }

    // MARK: Drawing

    @objc private func tapped() {
        guard !isActive, message.isHidden else { return }
        // Once the tap is over, or PencilKit takes the end of it for a dot.
        DispatchQueue.main.async { [self] in drawings.activate(block.id) }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        liftTask?.cancel()
        liftTask = nil
        isDrawing = true
        fitTask?.cancel()
        if drawings.tools.tool == .eraser { uncover() } else { canvas.alpha = 1 }
    }

    /// PencilKit says this a moment before it adds the stroke. Until it has, the ink on the canvas mustn't be touched, or the
    /// stroke would be lost from the screen.
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        liftTask = Task { [weak self] in
            // Nothing changes when the eraser meets no ink.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.finishStroke() }
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isShowing else { return }
        if liftTask != nil { finishStroke() } else if !isDrawing || drawings.tools.tool != .eraser { record() }
    }

    private func finishStroke() {
        liftTask?.cancel()
        liftTask = nil
        isDrawing = false
        record()
        // Not before the stroke is done: the keyboard going away can move the page.
        if !isActive { drawings.activate(block.id) }
        if waits { showInk() }
        setNeedsLayout()
    }

    private func record() {
        let ink = canvas.drawing, strokes = InkChange.Strokes(ink.strokes)
        guard let change = InkChange(from: recorded, to: strokes) else { return }
        recorded = strokes
        drawings.drew(change, to: ink, in: block.id, missed: waits)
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
        guard isActive, count == 2 || count == 3 else { return }
        Task { [weak self] in
            // PencilKit may still be finishing the stroke that should be undone.
            for _ in 0..<8 where self?.isDrawing == true { try? await Task.sleep(for: .milliseconds(25)) }
            self?.editor?.run(count == 2 ? .undo : .redo)
        }
    }

    private func moved(_ touch: UITouch?) {
        let tools = drawings.tools
        // Under the pen as it goes, and not only once it's lifted.
        if isDrawing, tools.tool != .eraser, let touch, bounds.width > 0 { makeRoom(below: touch.location(in: self).y * DrawingEmbed.width / bounds.width) }
        guard let touch, tools.tool == .eraser, touch.type != .direct || (isActive && tools.fingerDraws) else { return eraserRing.isHidden = true }
        eraserRing.show(at: touch.preciseLocation(in: self), width: tools.erasesWholeStrokes ? EraserRing.wholeStrokeWidth : tools.eraserWidth)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) { perform(UIPencilInteraction.preferredTapAction) }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction) }
    }

    private func perform(_ action: UIPencilPreferredAction) {
        guard isActive, action != .ignore, action != .runSystemShortcut else { return }
        drawings.tools.pencilSwitched(toPrevious: action == .switchPrevious)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { recognizer === watcher || other === watcher }

    /// PencilKit answers a tap with a menu for selecting and making space, which would come up with the tap that chooses a drawing.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        recognizer === tap && other is UITapGestureRecognizer && other.view?.isDescendant(of: canvas) == true
    }

    // MARK: Resizing

    @objc private func resized(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { heightBefore = DrawingEmbed.height(block) }
        guard pan.state == .began || pan.state == .changed else { return }
        let scale = bounds.width / DrawingEmbed.width, ink = canvas.drawing.strokes.isEmpty ? 0 : canvas.drawing.bounds.maxY + 8
        let height = max(heightBefore + pan.translation(in: window).y / scale, ink, DrawingEmbed.shortest).rounded()
        editor?.change(block.id, name: "Resize", joining: "resize") { $0.props["height"] = .number(height) }
    }
}
