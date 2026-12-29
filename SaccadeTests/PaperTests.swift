import PencilKit
import Testing
import UIKit
@testable import Saccade

@MainActor struct PaperTests {
    private func library() -> Library {
        Library(localRoot: URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func line(_ hex: String, width: CGFloat = 20) -> PKDrawing {
        let points = [CGPoint(x: 100, y: 300), CGPoint(x: 400, y: 300)].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) * 0.1, size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: UIColor(hex: hex)), path: PKStrokePath(controlPoints: points, creationDate: Date()))])
    }

    // MARK: Pages

    @Test func pagesLeaveNoGaps() {
        let pages = [Page.blank(.ruled), Page(width: 400, height: 500, pdfIndex: 0), Page.blank(.plain)]
        let layout = PageLayout(pages: pages, isBoard: false)
        #expect(layout.frames[0].minY == 0)
        for (above, below) in zip(layout.frames, layout.frames.dropFirst()) { #expect(above.maxY == below.minY) }
        #expect(layout.size == CGSize(width: 595, height: 842 + 500 + 842))
        #expect(layout.frames[1].midX == 297.5, "a narrow page sits in the middle")
        #expect(layout.index(atY: -50) == 0 && layout.index(atY: 842) == 1 && layout.index(atY: 99_999) == 2)
    }

    @Test func addingAPageAtTheEndKeepsUndo() async throws {
        let library = library()
        let doc = try await NoteDocument.open(library.createNotebook(), in: library), first = doc.note.pages[0].id
        doc.undoManager.groupsByEvent = false
        doc.undoManager.beginUndoGrouping()
        doc.edit(first) { $0.marks.append(Mark(rects: [], text: "a")) }
        doc.undoManager.endUndoGrouping()
        doc.append(.blank(.ruled, dark: true))
        #expect(doc.undoManager.canUndo)
        doc.undoManager.undo()
        #expect(doc.content(first).marks.isEmpty)
        await doc.flush()

        let again = Library(localRoot: library.disk.root)
        await again.reload()
        #expect(again.notes.first?.pages.map(\.isDark) == [doc.note.pages[0].isDark, true])
    }

    @Test func remembersWhatWasOnScreen() {
        let library = library(), note = UUID(), page = UUID()
        #expect(library.lastSeen(note) == nil)
        library.setLastSeen(page, down: 120, in: note)
        #expect(library.lastSeen(note)?.page == page && library.lastSeen(note)?.down == 120)
    }

    // MARK: Ruled lines

    @Test func newPagesHaveWiderLines() {
        #expect(Page.blank(.ruled).spacing == 32)
        #expect(Page.blank(.ruled, size: Page.board).spacing == 32)
        let small = Page.blank(.ruled, size: CGSize(width: 297.5, height: 421))
        #expect(small.spacing / small.width == 32 / Page.a4.width, "the same on screen, whatever the page size")
        #expect(Page.blank(.grid).spacing == 24 && Page.blank(.dots).spacing == 24)
    }

    @Test func linesStayPutUnderOldHandwriting() throws {
        let old = Data(#"{"id":"8A5D0129-861E-47D6-88FD-E266264239AC","width":595,"height":842,"paper":"ruled"}"#.utf8)
        var page = try JSONDecoder().decode(Page.self, from: old)
        #expect(page.spacing == 24)
        page.setPaper(.ruled)
        #expect(page.spacing == 24)
        page.setPaper(.plain)
        page.setPaper(.ruled)
        #expect(page.spacing == 32, "choosing ruled paper again takes the new lines")
    }

    // MARK: Dark paper

    @Test func pagesFromBeforeDarkPaperAreLight() throws {
        let old = Data(#"{"id":"8A5D0129-861E-47D6-88FD-E266264239AC","width":595,"height":842,"paper":"ruled"}"#.utf8)
        #expect(try JSONDecoder().decode(Page.self, from: old).isDark == false)
    }

    @Test func pdfPagesAreNeverDark() {
        #expect(Page(width: 10, height: 10, pdfIndex: 0, dark: true).isDark == false)
        #expect(Page(width: 10, height: 10, dark: true).isDark)
    }

    @Test func blackAndWhiteInkSwap() {
        #expect(InkColor.adapted(InkColor.black, toDark: true) == InkColor.white)
        #expect(InkColor.adapted(InkColor.white, toDark: false) == InkColor.black)
        #expect(InkColor.adapted(InkColor.white, toDark: true) == nil)
        #expect(InkColor.adapted(InkColor.black, toDark: false) == nil)
    }

    @Test func otherInkKeepsItsColourUnlessItWouldVanish() throws {
        for hex in ["D92D20", "FFD21F", "5FD38A"] {
            #expect(InkColor.adapted(hex, toDark: true) == nil && InkColor.adapted(hex, toDark: false) == nil, "\(hex)")
        }
        let navy = try #require(InkColor.adapted("00004D", toDark: true))
        #expect(navy.hasSuffix("FF") && navy != InkColor.white, "still blue, but bright: \(navy)")
    }

    @Test func switchingPaperChangesTheInk() throws {
        let drawing = line(InkColor.black), dark = drawing.adapted(toDark: true)
        #expect(dark.strokes[0].ink.color.hex == InkColor.white)
        #expect(dark.strokes[0].path.creationDate == drawing.strokes[0].path.creationDate, "shapes find their ink by its date")
        #expect(dark.adapted(toDark: false).strokes[0].ink.color.hex == InkColor.black)
    }

    @Test(arguments: [true, false]) func exportsLookLikeThePage(isDark: Bool) async throws {
        let library = library()
        library.paperTheme = isDark ? .dark : .light
        var note = try await library.createNotebook(paper: .plain)
        #expect(note.pages[0].isDark == isDark, "new notes use the paper chosen last")
        note.title = "Export \(isDark)"
        let doc = try await NoteDocument.open(note, in: library)
        doc.setDrawing(line(isDark ? InkColor.white : InkColor.black), page: note.pages[0].id)
        let pdf = try #require(CGPDFDocument(try await Exporter.export(doc) as CFURL)?.page(at: 1))
        let box = pdf.getBoxRect(.mediaBox)
        var pixels = [UInt8](repeating: 128, count: Int(box.width) * Int(box.height))
        let context = try #require(CGContext(data: &pixels, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: Int(box.width),
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.drawPDFPage(pdf)
        context.flush()
        let paper = pixels[10 * Int(box.width) + 10], ink = pixels[300 * Int(box.width) + 250]
        #expect(isDark ? paper < 20 && ink > 200 : paper > 235 && ink < 60, "paper \(paper), ink \(ink)")
    }

    // MARK: Reading modes

    @Test func eachReadingModeKeepsItsOwnSpeed() throws {
        let index = TextIndex(pdf: try Data(contentsOf: fixture("Reading with Saccade")))
        let player = RSVPPlayer(index: index) { [] }
        let before = ReadingMode.allCases.map { UserDefaults.standard.integer(forKey: $0.paceKey) }
        defer { for (mode, wpm) in zip(ReadingMode.allCases, before) { UserDefaults.standard.set(wpm, forKey: mode.paceKey) } }
        player.paceKey = ReadingMode.words.paceKey
        player.wpm = 410
        player.paceKey = ReadingMode.follow.paceKey
        player.wpm = 190
        player.paceKey = ReadingMode.words.paceKey
        #expect(player.wpm == 410)
        player.paceKey = ReadingMode.follow.paceKey
        #expect(player.wpm == 190)
    }
}
