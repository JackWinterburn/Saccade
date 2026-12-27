import Forme
import PDFKit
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
        let pdf = try #require(PDFDocument(url: try text.exportPDF()))
        #expect(pdf.string?.contains("Trip / notes") == true && pdf.string?.contains("Some words") == true)
        #expect(try await text.exportMarkdown().pathExtension == "zip")
        await text.flush()
        #expect(await Thumbnails.shared.cover(text.note, in: library.disk) != nil)
    }
}
