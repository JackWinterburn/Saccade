import PencilKit
import Testing
import UIKit
@testable import Saccade

/// Two fingers tapping to undo, told apart from a resting hand.
struct FingerTapTests {
    private final class Touch { var id: ObjectIdentifier { ObjectIdentifier(self) } }
    private let a = Touch(), b = Touch(), c = Touch(), palm = Touch()
    private let here = CGPoint(x: 100, y: 100)

    @Test func twoAndThreeFingersCount() {
        var taps = FingerTaps()
        taps.landed(a.id, at: here, radius: 20, time: 0)
        taps.landed(b.id, at: here, radius: 20, time: 0.05)
        #expect(taps.lifted(a.id, time: 0.12) == nil)
        #expect(taps.lifted(b.id, time: 0.14) == 2)
        for (index, touch) in [a, b, c].enumerated() { taps.landed(touch.id, at: here, radius: 20, time: 0.3 + Double(index) * 0.03) }
        #expect(taps.lifted(a.id, time: 0.42) == nil && taps.lifted(b.id, time: 0.43) == nil)
        #expect(taps.lifted(c.id, time: 0.44) == 3)
    }

    /// The bug this replaced: taps were ignored for a while after writing, and while a palm was down.
    @Test func worksTheMomentThePencilLifts() {
        var taps = FingerTaps()
        taps.landed(palm.id, at: here, radius: 45, time: 0)
        taps.pencilLanded()
        taps.pencilLifted()
        taps.landed(a.id, at: here, radius: 20, time: 2)
        taps.landed(b.id, at: here, radius: 20, time: 2.02)
        #expect(taps.lifted(a.id, time: 2.1) == nil)
        #expect(taps.lifted(b.id, time: 2.12) == 2, "the palm is still down")
    }

    @Test func aPalmThatLandsWithTheTapOnlyDelaysIt() {
        var taps = FingerTaps()
        taps.landed(palm.id, at: here, radius: 40, time: 0)
        taps.landed(a.id, at: here, radius: 20, time: 0.01)
        taps.landed(b.id, at: here, radius: 20, time: 0.02)
        #expect(taps.lifted(a.id, time: 0.1) == nil && taps.lifted(b.id, time: 0.1) == nil)
        #expect(taps.isUndecided)
        #expect(taps.result(time: 0.75) == 2)
        #expect(!taps.isUndecided)
    }

    @Test func touchesWhileWritingDoNotCount() {
        var taps = FingerTaps()
        taps.pencilLanded()
        taps.landed(a.id, at: here, radius: 20, time: 0)
        taps.landed(b.id, at: here, radius: 20, time: 0)
        taps.pencilLifted()
        #expect(taps.lifted(a.id, time: 0.1) != 2 && taps.lifted(b.id, time: 0.1) != 2)
    }

    @Test func scrollingPinchingAndHoldingAreNotTaps() {
        var taps = FingerTaps()
        taps.landed(a.id, at: here, radius: 20, time: 0)
        taps.landed(b.id, at: here, radius: 20, time: 0)
        taps.moved(a.id, to: CGPoint(x: 100, y: 140), radius: 20, time: 0.1)
        #expect(taps.lifted(a.id, time: 0.2) == nil && taps.lifted(b.id, time: 0.2) == nil)

        taps.landed(a.id, at: here, radius: 20, time: 1)
        taps.landed(b.id, at: here, radius: 20, time: 1)
        #expect(taps.lifted(a.id, time: 2) == nil)
        #expect((taps.lifted(b.id, time: 2) ?? 0) < 2)

        taps.landed(a.id, at: here, radius: 20, time: 3)
        taps.landed(b.id, at: here, radius: 20, time: 3)
        #expect(taps.lifted(a.id, time: 3.1) == nil)
        #expect(taps.lifted(b.id, time: 3.1) == 2, "an earlier scroll doesn't spoil a later tap")
    }
}

@MainActor struct PaperSpacingTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }
    private func root() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }

    @Test func eachKindOfPaperHasItsOwnDefault() async throws {
        let defaults = defaults(), root = root(), library = Library(localRoot: root, defaults: defaults)
        #expect(library.paper.spacing(.ruled) == 32 && library.paper.spacing(.grid) == 24 && library.paper.spacing(.dots) == 24)
        library.paper.setSpacing(40, for: .ruled)
        library.paper.setSpacing(15, for: .grid)
        #expect(try await library.createNotebook().pages[0].spacing == 40)
        #expect(try await library.createNotebook(paper: .grid).pages[0].spacing == 15)
        #expect(try await library.createNotebook(paper: .dots).pages[0].spacing == 24)

        let again = Library(localRoot: root, defaults: defaults)
        #expect(again.paper == library.paper, "kept for next time")
        again.paper.notebook = .dots
        #expect(try await again.createNotebook().pages[0].paper == .dots)
    }

    @Test func changingPaperSurvivesReopeningAndKeepsUndo() async throws {
        let root = root(), library = Library(localRoot: root, defaults: defaults())
        let doc = try await NoteDocument.open(library.createNotebook(), in: library), first = doc.note.pages[0].id
        doc.undoManager.groupsByEvent = false
        doc.undoManager.beginUndoGrouping()
        doc.edit(first) { $0.marks.append(Mark(rects: [], text: "a")) }
        doc.undoManager.endUndoGrouping()
        doc.editPaper { $0.setPaper(.grid, spacing: 18) }
        #expect(doc.undoManager.canUndo)
        await doc.flush()
        let again = Library(localRoot: root, defaults: defaults())
        await again.reload()
        let page = try #require(again.notes.first?.pages.first)
        #expect(page.paper == .grid && page.spacing == 18)
        #expect(page.blankCopy(size: Page.a4).spacing == 18 && page.blankCopy(size: Page.a4).id != page.id)
    }

    @Test func spacingGoesByPageWidth() {
        var page = Page.blank(.dots, size: CGSize(width: 1190, height: 842))
        page.a4Spacing = 20
        #expect(abs(page.spacing - 40) < 0.001 && abs(page.a4Spacing - 20) < 0.001)
        #expect(abs(page.blankCopy(size: Page.a4).spacing - 20) < 0.001)
    }
}

@MainActor struct ProgressTests {
    private func pdf(_ count: Int) -> Note { Note(title: "Book", kind: .pdf, pages: (0..<count).map { Page(width: 595, height: 842, pdfIndex: $0) }) }

    @Test func followsThePageOnScreen() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let library = Library(localRoot: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let note = try await library.importPDF(fixture("Reading with Saccade"))
        #expect(library.progress(through: note) == nil, "not opened yet")
        library.setLastSeen(note.pages[0].id, down: 800, reading: note.pages[1].id, in: note.id)
        let count = Double(note.pages.count)
        #expect(library.progress(through: note) == 2 / count, "the page being read, not the one just leaving the top")
        library.setLastSeen(note.pages[0].id, down: 0, in: note.id)
        #expect(library.progress(through: note) == 1 / count, "and back again")

        // Another device, with the same files but none of the same settings.
        library.setLastSeen(note.pages[2].id, down: 0, reading: note.pages[2].id, in: note.id)
        for _ in 0..<50 where await library.disk.place(note.id)?.page != note.pages[2].id { try await Task.sleep(for: .milliseconds(20)) }
        let other = Library(localRoot: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await other.reload()
        #expect(other.progress(through: note) == 1)
    }

    @Test func notebooksHaveNone() async throws {
        let library = Library(localRoot: URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let note = try await library.createNotebook()
        library.setLastSeen(note.pages[0].id, down: 0, in: note.id)
        #expect(library.progress(through: note) == nil)
    }
}

@MainActor struct ShapeDecorTests {
    private let square = ShapeGeometry(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 100), CGPoint(x: 0, y: 100)])
    private let circle = ShapeGeometry(kind: .ellipse, points: [CGPoint(x: 50, y: 50), CGPoint(x: 90, y: 50), CGPoint(x: 50, y: 90)])

    @Test func fillAndWordsAreSaved() throws {
        var shape = Shape(id: 7, geometry: square)
        shape.fill = ShapeFill(hex: "FFD21F", strength: 0.7)
        (shape.text, shape.textSize) = ("Hello", 20)
        #expect(try JSONDecoder().decode(Shape.self, from: JSONEncoder().encode(shape)) == shape)
    }

    @Test func wordsStayInsideTheLine() {
        for geometry in [square, circle] {
            let area = geometry.textArea(lineWidth: 10), path = CGMutablePath()
            path.addLines(between: geometry.outline(lineWidth: 1))
            for corner in [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.maxY)] {
                #expect(path.contains(corner) && geometry.distance(to: corner) > 4)
            }
            let long = ShapeText.fitted("Rather a lot of words for a shape of this size, going on for some time", size: 30, in: area)
            #expect(long.size < 30)
            #expect(long.frame.height <= area.height + long.size)
        }
        #expect(ShapeText.fitted("Hi", size: 14, in: square.textArea(lineWidth: 2)).size == 14, "not shrunk for nothing")
    }

    @Test func wordsCanBeReadOnAnyFill() {
        #expect(ShapeFill.textColor(on: ShapeFill(hex: "FFD21F", strength: 1), isDark: true).hex == InkColor.black)
        #expect(ShapeFill.textColor(on: ShapeFill(hex: "00004D", strength: 1), isDark: false).hex == InkColor.white)
        #expect(ShapeFill.textColor(on: nil, isDark: true).hex == InkColor.white)
        #expect(ShapeFill.textColor(on: nil, isDark: false).hex == InkColor.black)
    }

    /// PencilKit draws a pen at about twice its stated width, less four, so a thin line could have vanished.
    @Test(arguments: [PKInkingTool.InkType.pen, .monoline, .pencil]) func linesAreAsThickAsAsked(type: PKInkingTool.InkType) throws {
        var style = ShapeStyle(PKInkingTool(type, color: .black, width: 5))
        for width in [1.0, 4, 12] as [CGFloat] {
            style.drawnWidth = width
            #expect(abs(style.drawnWidth - width) < 0.01)
            let stroke = style.stroke(ShapeGeometry(kind: .line, points: [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 100)]), id: 5)
            let image = try #require(PKDrawing(strokes: [stroke]).image(from: CGRect(x: 240, y: 80, width: 10, height: 40), scale: 4).cgImage)
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let column = (0..<image.height).map { row in pixels[(row * image.width + image.width / 2) * 4 + 3] }, most = column.max() ?? 0
            let drawn = CGFloat(column.filter { $0 > most / 2 && $0 > 8 }.count) / 4
            #expect(abs(drawn - width) < max(1.5, width * 0.4), "\(type.rawValue) asked for \(width), drew \(drawn)")
        }
    }

    @Test func recolouringKeepsAHighlighterSeeThrough() {
        var style = ShapeStyle(PKInkingTool(.marker, color: UIColor.yellow.withAlphaComponent(0.6), width: 14))
        style.setColor("D92D20")
        #expect(style.hex == "D92D20" && abs(style.ink.color.cgColor.alpha - 0.6) < 0.01)
    }
}
