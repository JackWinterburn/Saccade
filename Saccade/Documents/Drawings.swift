import Forme
import PencilKit

/// The ink in a document. Each drawing is a file beside the document, stored like the ink on a page, so two devices
/// drawing on the same one are merged stroke by stroke. The block only says which file, and how tall.
@MainActor @Observable
final class Drawings {
    static let kind = BlockKind("drawing")

    /// The block being drawn on, which has the toolbar.
    private(set) var active: UUID?
    /// What's selected in it, for the bar at the bottom.
    private(set) var shapes: ShapeSelection?
    private(set) var editingItem: Item?
    /// Choosing the paper of the one being drawn on.
    var choosesPaper = false
    @ObservationIgnored let tools = ToolState()
    let barFade = BarFade()
    @ObservationIgnored weak var editor: BlockEditor?
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var ink: [UUID: PKDrawing] = [:]
    /// What was last read or written, to know another device's changes from our own.
    @ObservationIgnored private var known: [UUID: Data] = [:]
    @ObservationIgnored private var dirty: Set<UUID> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var writing = 0
    @ObservationIgnored private var isReplaying = false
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
        guard active != id else { return }
        // A Pencil can draw on one that hasn't been chosen, so what's in hand then has to be something to draw with. Between one
        // drawing and the next it's kept.
        if active == nil || id == nil, ![.pen, .highlighter, .eraser].contains(tools.tool) { tools.tool = .pen }
        finish()
        active = id
        for view in views.allObjects { view.activeChanged() }
    }

    /// The one being drawn on, while it's on screen.
    var canvas: DrawingView? { views.allObjects.first { $0.id == active && $0.window != nil } }

    /// Puts down whatever is in hand, so the next step to undo is the last thing that was done.
    func finish() { canvas?.finish() }

    func selected(_ selection: ShapeSelection?) { if shapes != selection { shapes = selection } }
    func editing(_ item: Item?) { if editingItem != item { editingItem = item } }

    /// The paper of the one being drawn on.
    var paper: Page? { active.flatMap { editor?.block($0) }?.drawingPage() }

    func setPaper(_ change: (inout Page) -> Void) {
        guard let active, var page = paper else { return }
        change(&page)
        editor?.change(active, name: "Paper", joining: "paper") { $0.setDrawingPaper(page) }
    }

    /// A tool's settings are open. On Mac that takes the focus from the drawing, and it would fall to the words around it.
    func choosing(_ isChoosing: Bool) {
        editor?.keepsFocusAway = isChoosing
        if !isChoosing { for view in views.allObjects { view.takeFocus() } }
    }

    /// The one being drawn on may have been deleted, or its insertion undone.
    func documentChanged() {
        guard let active, editor?.block(active) == nil else { return }
        (shapes, editingItem) = (nil, nil)
        activate(nil)
    }

    func register(_ view: DrawingView) { views.add(view) }

    func drawing(_ file: UUID) -> PKDrawing? { ink[file] }

    /// One step of drawing in a block, which can be undone: to the ink, to what else is there, or both.
    /// `missed` means other ink came while the pen was down, and isn't in `new`.
    func drew(_ change: InkChange?, to new: PKDrawing, content: (old: PageContent, new: PageContent)? = nil, in block: UUID, missed: Bool) {
        // Putting something down because of an undo isn't a step of its own.
        guard !isReplaying else { return }
        separate(block)
        guard let file = file(of: block) else { return }
        if let change { set(missed ? PKDrawing(strokes: change.reversed.undone(in: (ink[file] ?? PKDrawing()).strokes)) : new, file: file) }
        if let content { put(content.new, in: block) }
        // A synced block can be on screen twice.
        if change != nil { show(file, except: block) }
        func replay(_ change: InkChange?, _ content: PageContent?) -> () -> Void { { [weak self] in self?.apply(change, content, to: block) } }
        editor?.recordUndo("Drawing", undo: replay(change, content?.old), redo: replay(change?.reversed, content?.new))
    }

    private func apply(_ change: InkChange?, _ content: PageContent?, to block: UUID) {
        isReplaying = true
        defer { isReplaying = false }
        for view in views.allObjects where view.id == block { view.endEditing() }
        if let content { put(content, in: block) }
        for view in views.allObjects where view.id == block { view.reread() }
        guard let file = file(of: block), let now = ink[file] else { return }
        if let change { set(PKDrawing(strokes: change.undone(in: now.strokes)), file: file) }
        show(file)
    }

    private func put(_ content: PageContent, in block: UUID) { editor?.change(block, undoable: false) { $0.drawn = content } }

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

extension Block {
    /// What's in a drawing besides ink, measured like the ink: text boxes, photos, and which strokes are shapes. Kept with the
    /// block, so it goes wherever that goes. If two devices add to it at once, `BlockDocument.merge` keeps both.
    var drawn: PageContent {
        get { PageContent(items: Self.read(props["items"]), shapes: Self.read(props["shapes"])) }
        set {
            props["items"] = Self.written(newValue.items)
            props["shapes"] = Self.written(newValue.shapes)
            let photos = Set(newValue.items.compactMap(\.photo)).sorted()
            props["files"] = photos.isEmpty ? nil : .array(photos.map(JSONValue.string))
        }
    }

    private static func read<Thing: Decodable>(_ value: JSONValue?) -> [Thing] {
        // One at a time, so something from a newer version doesn't hide the rest.
        (value?.array ?? []).compactMap { thing in (try? LibraryDisk.encoder.encode(thing)).flatMap { try? LibraryDisk.decoder.decode(Thing.self, from: $0) } }
    }

    private static func written(_ things: [some Encodable]) -> JSONValue? {
        guard !things.isEmpty, let data = try? LibraryDisk.encoder.encode(things) else { return nil }
        return try? LibraryDisk.decoder.decode(JSONValue.self, from: data)
    }

    /// A drawing as a page, which is what draws paper and everything on it.
    func drawingPage(isDark: Bool = false) -> Page {
        let paper = props["paper"]?.string.flatMap(Paper.init) ?? .plain
        var page = Page.blank(paper, size: CGSize(width: DrawingEmbed.width, height: DrawingEmbed.height(self)), dark: isDark, spacing: props["spacing"]?.number.map { CGFloat($0) })
        page.id = id
        return page
    }

    mutating func setDrawingPaper(_ page: Page) {
        props["paper"] = page.paper == .plain ? nil : .string(page.paper.rawValue)
        props["spacing"] = page.paper == .plain ? nil : .number(page.a4Spacing)
    }
}

/// A space in a document to draw in. Everything is measured as if it were `width` across, and scaled to fit.
struct DrawingEmbed: BlockEmbed {
    nonisolated static let width = 720.0, newHeight = 260.0, shortest = 80.0
    /// Kept clear below what's written.
    static let room = 72.0

    /// Not needed for printing.
    let drawings: Drawings?

    var isInteractive: Bool { true }

    nonisolated static func height(_ block: Block) -> Double { max(block.props["height"]?.number ?? newHeight, shortest) }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { (Self.height(block) * width / Self.width).rounded() }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { drawings.map { DrawingView(block, $0, editor) } ?? UIView() }

    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? DrawingView)?.show(block) }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let ink = block.source.flatMap(image).flatMap { try? Data(contentsOf: $0) }.flatMap { try? PKDrawing(data: $0) }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / Self.width, y: rect.width / Self.width)
        Self.draw(block, ink, isDark: theme.isDark, in: context) { image($0) ?? URL(filePath: "/dev/null") }
        context.restoreGState()
    }

    /// In its own measurements. Whatever is on it but has been left outside by making it shorter doesn't show.
    private static func draw(_ block: Block, _ ink: PKDrawing?, isDark: Bool = false, in context: CGContext, photo: (String) -> URL) {
        // What's printed is on white, whatever the screen is. A dark cover has the paper and ink the document shows.
        let page = block.drawingPage(isDark: isDark), area = CGRect(origin: .zero, size: page.size)
        context.clip(to: area)
        PageRenderer.drawLines(page, clip: area, in: context)
        PageRenderer.drawContent(block.drawn, isDark ? nil : ink, on: page, clip: area, inkScale: 3, photo: photo, in: context)
        // PencilKit turns ink for the dark itself, as it does on the document's canvas, over the document's own paper.
        if isDark, let ink, !ink.strokes.isEmpty {
            UITraitCollection(userInterfaceStyle: .dark).performAsCurrent { ink.image(from: area, scale: 3).draw(in: area) }
        }
    }

    /// For apps that can't read ink.
    static func png(_ block: Block, _ drawing: PKDrawing, photo: (String) -> URL) -> Data? {
        let size = CGSize(width: width, height: height(block)), settings = UIGraphicsImageRendererFormat()
        settings.scale = 2
        settings.opaque = true
        return UIGraphicsImageRenderer(size: size, format: settings).pngData { output in
            UIColor.white.setFill()
            output.fill(CGRect(origin: .zero, size: size))
            draw(block, drawing, in: output.cgContext, photo: photo)
        }
    }
}
