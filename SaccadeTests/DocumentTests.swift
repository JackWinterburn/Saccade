import Forme
import PDFKit
import PencilKit
import SwiftUI
import Testing
import UIKit
@testable import Saccade

@MainActor struct DocumentTests {
    /// Each with settings of its own, so it's a different device.
    private func library(_ root: URL? = nil) -> Library {
        Library(localRoot: root ?? .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func photo() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
    }

    @Test func aDocumentSurvivesReopening() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(markdown: "# Plan\n\n- [x] Book **flights**")
        text.rename("Trip")
        await text.addPhoto(photo())
        await text.flush()
        #expect(text.errorMessage == nil)

        let again = self.library(library.disk.root)
        await again.reload()
        let found = try #require(again.notes.first)
        #expect(found.title == "Trip" && found.kind == .document)
        let blocks = try await TextNote.open(found, in: again).editor.document.blocks
        #expect(blocks.prefix(3).map(\.kind) == [.heading1, .todo, .image] && blocks[1].isDone && blocks[1].text.runs.last == .init("flights", [.bold]))
        #expect(FileManager.default.fileExists(atPath: again.disk.photoURL(found.id, try #require(blocks[2].source)).path))
    }

    @Test func aPhotoCanBeReplacedAndItsCaptionFound() async throws {
        let library = library(), note = try await library.createDocument()
        let text = try await TextNote.open(note, in: library)
        await text.addPhoto(photo())
        let image = try #require(text.editor.document.blocks.first { $0.kind == .image })
        text.editor.change(image.id) { $0.caption = "The heron"; $0.imageScale = 0.5 }
        // Nothing was asked for yet.
        await text.replacePhoto(photo())
        #expect(text.editor.block(image.id)?.source == image.source)
        text.editor.onReplaceImage?(image.id)
        #expect(text.replacementSource == .library && text.photoSource == nil)
        await text.replacePhoto(photo())
        let after = try #require(text.editor.block(image.id))
        #expect(after.source != image.source && after.caption == "The heron" && after.imageScale == 0.5 && text.errorMessage == nil)
        await text.flush()
        #expect(library.search("heron").map(\.id) == [note.id])
    }

    /// The document has the keyboard when a photo is opened, and would keep Esc for itself. One at a time, as there's only one
    /// keyboard to have.
    @Test(.serialized, arguments: [false, true]) func escClosesAPhotoSeenFullScreen(onceOpen: Bool) async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(), in: library)
        await text.addPhoto(photo())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), root = UIHostingController(rootView: BlockEditorView(text.editor))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        func wait(_ test: () -> Bool) async throws { for _ in 0..<150 where !test() { try await Task.sleep(for: .milliseconds(20)) } }
        func open() -> UIAccessibilityCustomAction? { all(root.view).compactMap { ($0 as? UIImageView)?.accessibilityCustomActions?.first { $0.name == "Full screen" } }.first }
        try await wait { open() != nil }
        text.editor.focus()
        #expect(text.editor.state.isEditing)
        let action = try #require(open())
        _ = action.actionHandler?(action)
        let viewer = try #require(root.presentedViewController)
        try await wait { viewer.isFirstResponder }
        // It has the keyboard before it has finished opening, so a quick Esc comes in the middle of that.
        if onceOpen { try await wait { !viewer.isBeingPresented } }
        #expect(viewer.isFirstResponder && !text.editor.state.isEditing && viewer.isBeingPresented != onceOpen)
        let escape = try #require(viewer.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
        // To whatever has the keyboard, as a real key goes.
        #expect(UIApplication.shared.sendAction(escape.action!, to: nil, from: escape, for: nil))
        try await wait { root.presentedViewController == nil }
        #expect(root.presentedViewController == nil && !text.editor.keepsFocusAway)
        try await wait { text.editor.state.isEditing }
        #expect(text.editor.state.isEditing, "the caret comes back")
    }

    @Test func searchLooksInsideDocuments() async throws {
        let library = library()
        let note = try await library.createDocument()
        let text = try await TextNote.open(note, in: library)
        text.editor.insert(markdown: "The heron stands still")
        await text.flush()
        #expect(library.search("HERON").map(\.id) == [note.id] && library.search("stork").isEmpty)
        let again = self.library(library.disk.root)
        await again.reload()
        #expect(again.search("heron").map(\.id) == [note.id])
    }

    @Test func twoDevicesWritingAtOnceKeepBoth() async throws {
        let ipad = library()
        let note = try await ipad.createDocument()
        let first = try await TextNote.open(note, in: ipad)
        first.editor.insert(markdown: "one\n\ntwo\n\nthree")
        await first.flush()
        let mac = library(ipad.disk.root)
        await mac.reload()
        let second = try await TextNote.open(try #require(mac.notes.first), in: mac)
        first.editor.insert(markdown: " from the iPad")
        second.editor.run(.delete)
        second.editor.insert(markdown: "Mac: ")
        await first.flush()
        await second.flush()
        await first.reloadFromDisk()
        let words = first.editor.document.blocks.map(\.text.plain)
        #expect(words == second.editor.document.blocks.map(\.text.plain))
        #expect(!words.contains("one") && words.contains("three from the iPad") && words.contains { $0.contains("Mac: ") }, "\(words)")
    }

    @Test func changingSyncFolderMergesDocuments() async throws {
        let here = library(), there = library()
        let note = try await here.createDocument()
        let mine = try await TextNote.open(note, in: here)
        mine.editor.insert(markdown: "shared")
        await mine.flush()
        await there.reload()
        _ = try await there.disk.absorb(here.disk, included: [:])
        await there.reload()
        let theirs = try await TextNote.open(try #require(there.notes.first), in: there)
        theirs.editor.insert(markdown: "\n\n# Theirs")
        mine.editor.insert(markdown: " words")
        await theirs.flush()
        await mine.flush()
        try await Task.sleep(for: .milliseconds(200))
        _ = try await there.disk.absorb(here.disk, included: [:])
        let merged = try #require(try await there.disk.document(note.id)).plainText
        #expect(merged.contains("Theirs") && merged.contains("words"), "\(merged)")
    }

    // MARK: Drawings

    private func stroke(y: CGFloat = 20) -> PKStroke {
        let points = (0..<20).map { PKStrokePoint(location: CGPoint(x: 20 + Double($0) * 8, y: y), timeOffset: Double($0) / 60, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSinceNow: .random(in: -1e6...0))))
    }

    /// As the view does when the pen lifts.
    private func draw(_ stroke: PKStroke, on block: Block, in note: TextNote) throws {
        let file = try #require(Drawings.file(note.editor.block(block.id)?.source)), old = try #require(note.drawings.drawing(file))
        note.drawings.drew(InkChange(start: old.strokes.count, old: [], new: [stroke]), to: PKDrawing(strokes: old.strokes + [stroke]), in: block.id, missed: false)
    }

    private func strokes(_ block: Block?, in note: TextNote) -> Int? {
        block.flatMap { note.editor.block($0.id) }.flatMap { Drawings.file($0.source) }.flatMap { note.drawings.drawing($0) }?.strokes.count
    }

    @Test func drawingsAreSavedUndoneAndPrinted() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(markdown: "Before")
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        #expect(text.drawings.active == block.id)
        try draw(stroke(), on: block, in: text)
        try draw(stroke(y: 90), on: block, in: text)
        text.editor.run(.undo)
        #expect(strokes(block, in: text) == 1)
        text.editor.run(.redo)
        #expect(strokes(block, in: text) == 2)

        let pdf = try #require(PDFDocument(url: try await text.exportPDF())?.page(at: 0)?.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox).cgImage)
        #expect(darkness(pdf) > 40, "the ink is in the PDF")
        let markdown = try await text.exportMarkdown()
        #expect(markdown.pathExtension == "zip")

        await text.flush()
        let again = self.library(library.disk.root)
        await again.reload()
        let reopened = try await TextNote.open(try #require(again.notes.first), in: again)
        let file = try #require(Drawings.file(reopened.editor.document.blocks.first { $0.kind == Drawings.kind }?.source))
        reopened.drawings.load(file)
        for _ in 0..<40 where reopened.drawings.drawing(file) == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(reopened.drawings.drawing(file)?.strokes.count == 2)

        // Undone all the way, the block goes and so does its toolbar.
        for _ in 0..<3 { text.editor.run(.undo) }
        #expect(text.editor.block(block.id) == nil && text.drawings.active == nil)
        text.editor.run(.redo); text.editor.run(.redo)
        #expect(strokes(block, in: text) == 1)
    }

    private func darkness(_ image: CGImage) -> Int {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        // Below the words, which are at the top.
        return ((image.height / 8)..<image.height).reduce(0) { sum, y in sum + (0..<image.width).count { bytes[y * image.width + $0] < 160 } }
    }

    @Test func aCopiedDrawingHasInkOfItsOwnOnceDrawnOn() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let first = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        try draw(stroke(), on: first, in: text)
        text.editor.insert([Block(Drawings.kind, props: first.props)])
        let second = try #require(text.editor.document.blocks.last { $0.kind == Drawings.kind })
        #expect(second.id != first.id && second.source == first.source)
        try draw(stroke(y: 60), on: second, in: text)
        #expect(strokes(first, in: text) == 1 && strokes(second, in: text) == 2)
        text.editor.run(.undo)
        #expect(strokes(first, in: text) == 1 && strokes(second, in: text) == 1)
    }

    @Test func drawingsAndPhotosWorkInColumns() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        var columns = Block.columns(2)
        columns.setContents([Block(.heading1, "Pears"), Block(.paragraph, "ripe")], of: columns.parts[0].id)
        columns.setContents([Block(.paragraph, "quinces")], of: columns.parts[1].id)
        text.editor.insert(BlockTree.flatten([columns]))
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.last { $0.kind == Drawings.kind && $0.source != nil })
        try draw(stroke(), on: block, in: text)
        #expect(strokes(block, in: text) == 1)

        // Into a column, with its ink, and back.
        let before = text.editor.document.blocks
        var moved = block
        moved.place = BlockPlace(container: columns.id, part: columns.parts[1].id)
        var document = text.editor.document
        document.update(to: before.map { $0.id == block.id ? moved : $0 }, by: "other")
        text.editor.merge(document)
        #expect(text.editor.document.blocks.first { $0.id == block.id }?.place?.part == columns.parts[1].id)
        try draw(stroke(y: 60), on: block, in: text)
        #expect(strokes(block, in: text) == 2)
        #expect(text.editor.headings.map(\.title) == ["Pears"])

        // A copy of the columns shares the file until one of them is drawn on.
        let whole = try #require(BlockTree.nest(text.editor.document.blocks).first { $0.kind == .columns })
        text.editor.insert(BlockTree.flatten([whole.renewed()]))
        let both = text.editor.document.blocks.filter { $0.kind == Drawings.kind && $0.source == block.source }
        let source = try #require(block.source)
        #expect(both.count == 2 && text.editor.count(ofSource: source) == 2)
        let copy = try #require(both.first { $0.id != block.id })
        try draw(stroke(y: 90), on: copy, in: text)
        #expect(strokes(block, in: text) == 2 && strokes(copy, in: text) == 3)

        #expect(try await text.exportMarkdown().pathExtension == "zip")
        #expect(try PDFDocument(url: await text.exportPDF())?.string?.contains("quinces") == true)
        await text.flush()
        #expect(await Thumbnails.shared.cover(text.note, in: library.disk) != nil)
        let again = self.library(library.disk.root)
        await again.reload()
        let reopened = try await TextNote.open(try #require(again.notes.first), in: again)
        #expect(reopened.editor.document.blocks.map(\.id) == text.editor.document.blocks.map(\.id))
    }

    @Test func theOpenTabIsRememberedHere() async throws {
        let library = library(), note = try await library.createDocument()
        let text = try await TextNote.open(note, in: library)
        defer { UserDefaults.standard.removeObject(forKey: "tabs.\(note.id.uuidString)") }
        var tabs = Block.tabs(["Here", "There"])
        tabs.setContents([Block(.heading1, "Hidden")], of: tabs.parts[1].id)
        text.editor.insert(BlockTree.flatten([tabs]))
        await text.flush()
        let saved = try await library.disk.document(note.id)
        text.editor.reveal(tabs.contents[1].id)
        #expect(text.editor.openTabs == [tabs.id: tabs.parts[1].id])
        await text.flush()
        #expect(try await library.disk.document(note.id) == saved, "it's no change to the document")
        #expect(library.search("Hidden").map(\.id) == [note.id] && library.search("There").map(\.id) == [note.id])
        let again = try await TextNote.open(note, in: library)
        #expect(again.editor.openTabs == [tabs.id: tabs.parts[1].id])
        #expect(try PDFDocument(url: await again.exportPDF())?.string?.contains("Hidden") == true)
    }

    @Test func inkFromAnotherDeviceArrives() async throws {
        let ipad = library()
        let note = try await ipad.createDocument(), here = try await TextNote.open(note, in: ipad)
        here.drawings.insert()
        let block = try #require(here.editor.document.blocks.first { $0.kind == Drawings.kind }), file = try #require(Drawings.file(block.source))
        await here.flush()
        let mac = library(ipad.disk.root)
        await mac.reload()
        let there = try await TextNote.open(try #require(mac.notes.first), in: mac)
        there.drawings.load(file)
        for _ in 0..<40 where there.drawings.drawing(file) == nil { try await Task.sleep(for: .milliseconds(25)) }
        try draw(stroke(), on: block, in: there)
        await there.flush()
        await here.reloadFromDisk()
        #expect(strokes(block, in: here) == 1)
    }

    @Test func inkThatCameWhileThePenWasDownIsKept() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind }), file = try #require(Drawings.file(block.source))
        try draw(stroke(), on: block, in: text)
        try draw(stroke(y: 60), on: block, in: text)
        // The canvas had only the first when this one was begun.
        let mine = stroke(y: 90), seen = try #require(text.drawings.drawing(file)).strokes[0]
        text.drawings.drew(InkChange(start: 1, old: [], new: [mine]), to: PKDrawing(strokes: [seen, mine]), in: block.id, missed: true)
        #expect(strokes(block, in: text) == 3)
        text.editor.run(.undo)
        #expect(strokes(block, in: text) == 2)
    }

    @Test func aStrokeStaysOnTheCanvasAndMakesRoom() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 720, height: 1000)), view = DrawingView(block, text.drawings, text.editor)
        view.frame = CGRect(x: 0, y: 0, width: 720, height: 260)
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        let canvas = try #require(view.subviews.compactMap { $0 as? PKCanvasView }.first)
        #expect(canvas.frame.height > view.bounds.height, "there's room to draw past the bottom before the box has grown")

        // PencilKit says that the pen has lifted before it adds the stroke.
        view.canvasViewDidBeginUsingTool(canvas)
        view.canvasViewDidEndUsingTool(canvas)
        view.showInk()
        canvas.drawing = PKDrawing(strokes: [stroke(y: 250)])
        for _ in 0..<40 where strokes(block, in: text) != 1 { try await Task.sleep(for: .milliseconds(25)) }
        #expect(strokes(block, in: text) == 1 && canvas.drawing.strokes.count == 1)
        let height = DrawingEmbed.height(try #require(text.editor.block(block.id)))
        #expect(height >= 250 + DrawingEmbed.room)

        // Neither growing nor another stroke straight afterwards takes any away.
        view.show(try #require(text.editor.block(block.id)))
        view.frame.size.height = height
        view.layoutIfNeeded()
        view.canvasViewDidBeginUsingTool(canvas)
        view.canvasViewDidEndUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes + [stroke(y: 120)])
        for _ in 0..<40 where strokes(block, in: text) != 2 { try await Task.sleep(for: .milliseconds(25)) }
        #expect(strokes(block, in: text) == 2 && canvas.drawing.strokes.count == 2)
    }

    // MARK: Everything else in a drawing

    /// Shown in a window, as things can only be selected there.
    private func shown(_ block: Block, in note: TextNote) -> (view: DrawingView, window: UIWindow) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 720, height: 1000)), view = DrawingView(block, note.drawings, note.editor)
        view.frame = CGRect(x: 0, y: 0, width: 720, height: 260)
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        return (view, window)
    }

    private func current(_ block: Block, in note: TextNote) throws -> Block { try #require(note.editor.block(block.id)) }

    @Test func shapesInADrawingCanBeChangedCopiedAndUndone() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        let square = ShapeGeometry(kind: .polygon, points: [CGPoint(x: 40, y: 40), CGPoint(x: 140, y: 40), CGPoint(x: 140, y: 140), CGPoint(x: 40, y: 140)])
        let record = Shape(id: 812_345_678_901, geometry: square), stroke = ShapeStyle(PKInkingTool(.pen, color: .black, width: 3)).stroke(square, id: record.id)
        text.drawings.drew(InkChange(start: 0, old: [], new: [stroke]), to: PKDrawing(strokes: [stroke]), content: (PageContent(), PageContent(shapes: [record])), in: block.id, missed: false)
        #expect(try current(block, in: text).drawn.shapes == [record])

        let (view, window) = shown(try current(block, in: text), in: text)
        defer { window.isHidden = true }
        view.shapes.select(record.id)
        #expect(text.drawings.shapes != nil && text.drawings.canvas === view)
        view.shapes.setFill(ShapeFill(hex: "FF0000"), all: true)
        view.shapes.settle()
        #expect(try current(block, in: text).drawn.shapes.contains { $0.fill?.hex == "FF0000" })
        view.shapes.duplicate()
        text.undo()
        #expect(text.drawings.shapes == nil && strokes(block, in: text) == 1, "a copy is one step, with its ink")
        text.redo()
        #expect(strokes(block, in: text) == 2)
        text.undo()
        text.undo()
        #expect(try current(block, in: text).drawn.shapes.allSatisfy { $0.fill == nil } && strokes(block, in: text) == 1)
        text.undo()
        #expect(try current(block, in: text).drawn == PageContent() && strokes(block, in: text) == 0, "ink and shape go together")
    }

    @Test func photosAndWordsInADrawingAreKeptAndPrinted() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        let (view, window) = shown(block, in: text)
        defer { window.isHidden = true }
        let count = text.editor.document.blocks.count
        await text.addPhoto(photo())
        #expect(text.editor.document.blocks.count == count, "it goes on the drawing being drawn on")
        #expect(text.drawings.editingItem?.kind == .photo)
        view.endEditing()
        let kept = try current(block, in: text), name = try #require(kept.drawn.items.first?.photo)
        #expect(kept.files.contains(name) && text.drawings.editingItem == nil)

        let label = Item(kind: .text, frame: CGRect(x: 40, y: 60, width: 200, height: 30), text: "a label", fontSize: 17)
        view.edit(block.id) { $0.items.append(label) }
        text.drawings.setPaper { $0.setPaper(.grid) }
        #expect(try current(block, in: text).drawingPage().paper == .grid)
        #expect(try PDFDocument(url: await text.exportPDF())?.string?.contains("a label") == true)

        await text.flush()
        #expect(await Thumbnails.shared.cover(text.note, in: library.disk) != nil)
        let again = self.library(library.disk.root)
        await again.reload()
        let reopened = try await TextNote.open(try #require(again.notes.first), in: again)
        #expect(try current(block, in: reopened).drawn.items == current(block, in: text).drawn.items)
        for _ in 0..<2 { text.undo() }
        #expect(try current(block, in: text).drawn.items.map(\.kind) == [.photo] && current(block, in: text).drawingPage().paper == .plain)
    }

    @Test func everyToolWorksInADrawing() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let first = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        text.drawings.tools.tool = .laser
        text.editor.insert([Block(Drawings.kind, props: ["source": .string("other.ink")])])
        let other = try #require(text.editor.document.blocks.last { $0.kind == Drawings.kind })
        text.drawings.activate(other.id)
        #expect(text.drawings.tools.tool == .laser, "it's kept from one drawing to the next")
        text.drawings.activate(nil)
        #expect(text.drawings.tools.tool == .pen, "or a Pencil would do nothing on one that hasn't been chosen")
        text.drawings.activate(first.id)
        #expect(text.drawings.active == first.id)
    }

    /// Narrow, wide and narrow again, as when the sidebar comes and goes.
    @Test func allOfADrawingShowsAtAnyWidth() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.drawings.insert()
        let block = try #require(text.editor.document.blocks.first { $0.kind == Drawings.kind })
        let points = (0..<20).map { PKStrokePoint(location: CGPoint(x: 660, y: 40 + Double($0) * 8), timeOffset: Double($0) / 60, size: CGSize(width: 12, height: 12), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        try draw(PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now)), on: block, in: text)
        text.drawings.activate(nil)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first), window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.backgroundColor = .white
        window.isHidden = false
        defer { window.isHidden = true }
        let view = DrawingView(block, text.drawings, text.editor)
        window.addSubview(view)
        // Never past the edge of the screen, where PencilKit draws nothing.
        for width in [0.45, 0.95, 0.65].map({ ($0 * scene.screen.bounds.width).rounded() }) {
            view.frame = CGRect(x: 0, y: 0, width: width, height: 260 * width / 720)
            view.layoutIfNeeded()
            var dark = 0
            // After the picture that covers a change of size has gone.
            for _ in 0..<12 {
                try await Task.sleep(for: .milliseconds(150))
                let settings = UIGraphicsImageRendererFormat()
                settings.scale = 1
                let part = CGRect(x: width * 0.88, y: 8, width: width * 0.08, height: 260 * width / 720 - 40)
                let image = UIGraphicsImageRenderer(bounds: part, format: settings).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                dark = try darkness(#require(image.cgImage))
                if dark > 20, view.subviews.first(where: { $0 is PKCanvasView })?.alpha == 1 { break }
            }
            #expect(dark > 20, "the right-hand side shows at \(width) across")
        }
    }

    @Test func penSwatchesShowTheInkAsItLooks() {
        var white: CGFloat = 0
        UIColor(hex: InkColor.converted("#000000", from: .light, to: .dark)).getWhite(&white, alpha: nil)
        #expect(white > 0.8, "black ink is white on black")
        #expect(InkColor.converted("#000000", from: .light, to: .light) == "#000000")
    }

    @Test func aDocumentFromANewerVersionIsLeftAlone() async throws {
        let library = library()
        let note = try await library.createDocument()
        let url = library.disk.folder(note.id).appending(path: "document.json"), data = Data(#"{"format":99,"blocks":[],"order":{},"deleted":{}}"#.utf8)
        try data.write(to: url)
        await #expect(throws: LibraryError.self) { try await TextNote.open(note, in: library) }
        await #expect(throws: LibraryError.self) { try await library.disk.save(BlockDocument([Block(.paragraph, "x")]), for: note.id) }
        #expect(try Data(contentsOf: url) == data)
    }

    @Test func exportsWithItsTitleAndPhotos() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(markdown: "Some words")
        text.rename("Trip / notes")
        #expect(try String(contentsOf: await text.exportMarkdown(), encoding: .utf8).hasPrefix("# Trip / notes\n\nSome words"))
        await text.addPhoto(photo())
        let pdf = try #require(PDFDocument(url: try await text.exportPDF()))
        #expect(pdf.string?.contains("Trip / notes") == true && pdf.string?.contains("Some words") == true)
        #expect(try await text.exportMarkdown().pathExtension == "zip")
        await text.flush()
        #expect(await Thumbnails.shared.cover(text.note, in: library.disk) != nil)
    }
}

@MainActor struct LinkTests {
    private func library() -> Library {
        Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func addressesComeBackTheSame() {
        for link in [NoteLink(note: UUID()), NoteLink(note: UUID(), page: UUID()), NoteLink(note: UUID(), page: UUID(), mark: UUID())] {
            #expect(NoteLink(link.address) == link)
        }
        for address in ["https://note/\(UUID())", "saccade://folder/\(UUID())", "saccade://note/nonsense", "saccade:", ""] { #expect(NoteLink(address) == nil) }
    }

    @Test func notesKnowWhatLinksToThem() async throws {
        let library = library()
        let target = try await library.createWhiteboard()
        let text = try await TextNote.open(library.createDocument(titled: "Index", in: nil), in: library)
        text.editor.insert([Block(.paragraph, "See ")])
        text.link(to: target)
        #expect(text.editor.document.blocks[0].text.runs.last == .init("Untitled whiteboard", link: NoteLink(note: target.id).address))
        await text.flush()
        #expect(library.linking(to: target.id).map(\.title) == ["Index"] && library.linking(to: text.note.id).isEmpty)
        // Read afresh, and in a table too.
        let again = Library(localRoot: library.disk.root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await again.reload()
        #expect(again.linking(to: target.id).count == 1)
        _ = try await again.createDocument(titled: "Table", [.table(BlockTable([[RichText([.init("x", link: NoteLink(note: target.id).address)])]]))], in: nil)
        #expect(again.linking(to: target.id).map(\.title) == ["Index", "Table"])
    }

    @Test func highlightsAreAddedOnce() async throws {
        let library = library()
        let source = Note(title: "Paper", kind: .pdf, pages: [.blank(.plain)]), page = source.pages[0].id
        var highlights = [Highlight(page: page, number: 1, mark: Mark(rects: [], text: "broken\nacross  lines", note: "Why?")), Highlight(page: page, number: 1, mark: Mark(rects: [], text: "second"))]
        let target = try await library.createDocument(titled: "Notes on Paper", in: nil)
        #expect(try await library.add(highlights, from: source, to: target) == 2)
        let blocks = try #require(try await library.disk.document(target.id)).blocks
        #expect(blocks.map(\.kind) == [.quote, .paragraph, .quote] && blocks[0].text.plain == "broken across lines\nPage 1" && blocks[1].text.plain == "Why?")
        #expect(blocks[0].text.runs.last?.link.flatMap(NoteLink.init) == NoteLink(note: source.id, page: page, mark: highlights[0].mark.id))
        #expect(try await library.add(highlights, from: source, to: target) == 0)
        highlights.append(Highlight(page: page, number: 1, mark: Mark(rects: [], text: "third")))
        #expect(try await library.add(highlights, from: source, to: target) == 1)
        #expect(library.linking(to: source.id).map(\.id) == [target.id] && library.search("third").map(\.id) == [target.id])
        // Among other things, they get a heading.
        let other = try await library.createDocument(titled: "Mixed", [Block(.paragraph, "Mine")], in: nil)
        #expect(try await library.add(highlights, from: source, to: other) == 3)
        #expect(try await library.disk.document(other.id)?.blocks.map(\.kind) == [.paragraph, .heading2, .quote, .paragraph, .quote, .quote])
        // An empty column at the end is left as it is.
        var columns = Block.columns(2)
        columns.setContents([Block(.paragraph, "Left")], of: columns.parts[0].id)
        let last = try await library.createDocument(titled: "Columns", BlockTree.flatten([columns]), in: nil)
        #expect(try await library.add(highlights, from: source, to: last) == 3)
        let tree = BlockTree.nest(try #require(try await library.disk.document(last.id)).blocks)
        #expect(tree.map(\.kind) == [.columns, .heading2, .quote, .paragraph, .quote, .quote] && tree[0].parts.count == 2 && tree[0].contents.count == 2)
    }

    @Test func importsMarkdown() async throws {
        let library = library(), folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ text: String) throws -> URL {
            let url = folder.appending(path: name)
            try Data(text.utf8).write(to: url)
            return url
        }
        let note = try await library.importFile(try file("notes.md", "# My trip\r\n\r\nWords\r\n\r\n| a | b |\r\n| - | - |\r\n| 1 | 2 |\r\n\r\n![A map](map.png)\r\n\r\n![](https://a.com/b.png)\r\n"))
        let blocks = try #require(try await library.disk.document(note.id)).blocks
        #expect(note.title == "My trip" && note.kind == .document && blocks.map(\.kind) == [.paragraph, .table, .paragraph, .paragraph], "\(blocks)")
        #expect(blocks[2].text.plain == "A map" && blocks[3].text.runs.first?.link == "https://a.com/b.png")
        #expect(library.search("words").map(\.id) == [note.id])
        #expect(try await library.importFile(try file("Shopping.txt", "milk\n\neggs")).title == "Shopping")
        #expect(try await library.importFile(try file("facts.md", "---\ntitle: \"Facts\"\ntags: x\n---\n# Heading\ntext")).title == "Facts")
        let ruled = try await library.importFile(try file("ruled.md", "---\n\nafter a line\n\n---\n"))
        #expect(ruled.title == "ruled" && library.search("after a line").map(\.id) == [ruled.id])
        let bad = folder.appending(path: "bad.txt")
        try Data([1, 0, 2, 0]).write(to: bad)
        await #expect(throws: LibraryError.self) { try await library.importFile(bad) }

        // What's exported comes back.
        let text = try await TextNote.open(note, in: library)
        let again = try await library.importFile(try await text.exportMarkdown())
        let same = try #require(try await library.disk.document(again.id)).blocks
        #expect(again.title == "My trip" && same.count == blocks.count && zip(same, blocks).allSatisfy { $0.hasSameContent(as: $1) })
    }
}

@MainActor struct LibraryReadingTests {
    private func library(_ root: URL = .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)) -> Library {
        Library(localRoot: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func changesMadeElsewhereAreNoticed() async throws {
        let here = library(), note = try await here.createDocument()
        await here.reload()
        await here.reload()
        #expect(here.notes.count == 1)
        // Another device renames it, then puts another beside it, then takes the first away.
        let there = LibraryDisk(root: here.disk.root)
        var renamed = note
        renamed.title = "Renamed"
        renamed.modifiedAt = Date(timeIntervalSinceNow: 5)
        try await there.save(renamed)
        await here.reload()
        #expect(here.notes.map(\.title) == ["Renamed"])
        let other = library(here.disk.root)
        _ = try await other.createNotebook()
        await here.reload()
        #expect(here.notes.count == 2)
        try await there.delete(note.id)
        await here.reload()
        #expect(here.notes.count == 1 && here.notes.first?.id != note.id)
    }

    @Test func aFileThatIsNotThereIsNotAnError() async throws {
        for disk in [LibraryDisk(root: library().disk.root), LibraryDisk(root: library().disk.root, isPrivate: true)] {
            let id = UUID()
            #expect(try await disk.document(id) == nil)
            #expect(await disk.reading(id) == nil)
            #expect(await disk.ink(UUID(), note: id) == nil)
        }
    }

    @Test func placesFollowEveryChange() async throws {
        let library = library()
        let first = try await library.createDocument()
        _ = try await library.createNotebook()
        #expect(library.active.count == 2 && library.notes(in: .unsorted).count == 2)
        library.trash(first.id)
        #expect(library.active.count == 1 && library.notes(in: .unsorted).count == 1 && library.notes(in: .trash).count == 1)
    }
}
