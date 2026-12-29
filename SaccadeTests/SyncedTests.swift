import Forme
import PencilKit
import SwiftUI
import Testing
import UIKit
@testable import Saccade

@MainActor struct SyncedTests {
    private func library(_ root: URL? = nil) -> Library {
        Library(localRoot: root ?? .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func photo() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
    }

    private func draw(_ y: Double, on block: UUID, in note: TextNote) throws {
        let points = (0..<20).map { PKStrokePoint(location: CGPoint(x: 20 + Double($0) * 8, y: y), timeOffset: Double($0) / 60, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSinceNow: .random(in: -1e6...0))))
        let file = try #require(Drawings.file(note.editor.block(block)?.source)), old = try #require(note.drawings.drawing(file))
        note.drawings.drew(InkChange(start: old.strokes.count, old: [], new: [stroke]), to: PKDrawing(strokes: old.strokes + [stroke]), in: block, missed: false)
    }

    /// The caret only goes where there's something to put it in.
    private func onScreen(_ note: TextNote) async throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: BlockEditorView(note.editor))
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        return window
    }

    private func words(_ note: TextNote) -> [String] { note.editor.document.blocks.map(\.text.plain) }
    private func place(in note: TextNote) throws -> Block { try #require(BlockTree.nest(note.editor.document.blocks).first { $0.kind == .synced }) }
    private func block(_ words: String, in note: TextNote) throws -> UUID { try #require(note.editor.document.blocks.first { $0.text.plain == words }).id }

    /// A document with a synced block saying "Shared", and another that shows it too. Both are closed.
    private func two(_ library: Library) async throws -> (first: Note, second: Note, synced: UUID) {
        let first = try await library.createDocument(titled: "First", [Block(.paragraph, "Above"), Block(.paragraph, "Shared")], in: nil)
        let second = try await library.createDocument(titled: "Second", [Block(.paragraph, "Other")], in: nil)
        let here = try await TextNote.open(first, in: library), there = try await TextNote.open(second, in: library)
        here.editor.reveal(try block("Shared", in: here))
        here.editor.run(.sync)
        let place = try place(in: here)
        there.editor.insert(BlockTree.flatten([place]))
        await here.flush()
        await there.flush()
        #expect(here.errorMessage == nil && there.errorMessage == nil)
        return (first, second, try #require(place.syncedID))
    }

    @Test func inTwoDocuments() async throws {
        let library = library(), (first, second, id) = try await two(library)
        #expect(FileManager.default.fileExists(atPath: library.disk.root.appending(path: "synced/\(id.uuidString).json").path) && library.synced.unsaved.isEmpty)
        #expect(library.showing(synced: id, besides: first.id).map(\.id) == [second.id])
        let there = try await TextNote.open(second, in: library), inner = try block("Shared", in: there)
        there.editor.change(inner) { $0.text = RichText([.init("Changed "), .init("link", link: NoteLink(note: first.id).address)]) }
        await there.close()
        // The first hasn't been opened since, and its own file has the old words.
        #expect(try await library.disk.document(first.id)?.plainText.contains("Shared") == true)
        #expect(Set(library.search("changed").map(\.id)) == [first.id, second.id] && library.search("shared").isEmpty)
        let here = try await TextNote.open(first, in: library)
        #expect(words(here).contains("Changed link"))
        // On another device, starting from nothing.
        let mac = self.library(library.disk.root)
        await mac.reload()
        #expect(Set(mac.search("changed").map(\.id)) == [first.id, second.id] && mac.linking(to: first.id).map(\.id) == [second.id])
        // Deleting a note, or the last place, leaves it be.
        await library.deleteForever(second.id)
        here.editor.remove([try place(in: here).id], name: "Delete")
        await here.flush()
        #expect(await library.disk.synced([id])[id] != nil || library.synced.document(id) != nil)
        here.editor.run(.undo)
        #expect(words(here).contains("Changed link"))
    }

    @Test func picturesAndDrawingsAreSharedToo() async throws {
        let library = library(), (first, second, id) = try await two(library)
        let here = try await TextNote.open(first, in: library)
        let window = try await onScreen(here)
        defer { window.isHidden = true }
        here.editor.reveal(try block("Shared", in: here))
        here.drawings.insert()
        await here.addPhoto(photo())
        let ink = try #require(here.editor.document.blocks.first { $0.kind == Drawings.kind })
        #expect(here.editor.syncedID(holding: ink.id) == id)
        try draw(20, on: ink.id, in: here)
        await here.flush()
        let source = try #require(here.editor.block(ink.id)?.source), picture = try #require(here.editor.document.blocks.first { $0.kind == .image }?.source)
        #expect(here.errorMessage == nil && library.disk.isShared(source) && library.disk.isShared(picture) && source != ink.source)
        try draw(50, on: ink.id, in: here)
        await here.close()

        let there = try await TextNote.open(second, in: library)
        let same = try #require(there.editor.document.blocks.first { $0.kind == Drawings.kind }), file = try #require(Drawings.file(same.source))
        await there.drawings.reload()
        there.drawings.load(file)
        for _ in 0..<50 where there.drawings.drawing(file) == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(there.drawings.drawing(file)?.strokes.count == 2 && FileManager.default.fileExists(atPath: library.disk.blockURL(second.id, picture).path))
        // Shown twice in one document, it's still one drawing.
        there.editor.insert(BlockTree.flatten([try place(in: there).renewed()]))
        #expect(there.editor.document.syncedIDs == [id] && there.editor.count(ofSource: source) == 1)
        try draw(80, on: same.id, in: there)
        await there.flush()
        #expect(there.editor.block(same.id)?.source == source)
        // One that's taken out gets ink of its own once it's drawn on.
        there.editor.run(.undo); there.editor.run(.undo)
        await there.move([same.id], toNew: "Third")
        let third = try #require(library.notes.first { $0.title == "Third" }), alone = try #require(try await library.disk.document(third.id)?.blocks.first { $0.kind == Drawings.kind }?.source)
        #expect(!library.disk.isShared(alone) && alone != source)
        #expect(try await there.exportMarkdown().pathExtension == "zip")
        await library.deleteForever(first.id)
        #expect(await library.disk.ink(file, note: second.id) != nil && library.disk.isShared(picture))
    }

    @Test func movingAPlaceKeepsItSynced() async throws {
        let library = library(), (first, second, id) = try await two(library)
        let third = try await library.createDocument(titled: "Third", [Block(.paragraph, "Words")], in: nil)
        let here = try await TextNote.open(first, in: library)
        await here.move([try place(in: here).id], to: third)
        #expect(here.errorMessage == nil && !words(here).contains("Shared"))
        let there = try await TextNote.open(third, in: library)
        there.editor.change(try block("Shared", in: there)) { $0.text = "Moved" }
        #expect(try place(in: there).syncedID == id && Set(there.editor.document.blocks.map(\.id)).count == there.editor.document.blocks.count)
        await there.flush()
        #expect(words(try await TextNote.open(second, in: library)).contains("Moved"))
        // One block of it is an ordinary block somewhere else.
        await there.move([try block("Moved", in: there)], to: first)
        #expect(try await library.disk.document(first.id)?.blocks.contains { $0.text.plain == "Moved" && $0.place == nil } == true)
    }

    @Test func twoDevicesAndAFolder() async throws {
        let mac = library(), (first, second, id) = try await two(mac), pad = library()
        _ = try await pad.disk.absorb(mac.disk, included: [:])
        await pad.reload()
        let here = try await TextNote.open(first, in: mac), there = try await TextNote.open(second, in: pad)
        here.editor.change(try block("Shared", in: here)) { $0.text = "Shared by mac" }
        let window = try await onScreen(there)
        defer { window.isHidden = true }
        there.editor.reveal(try block("Shared", in: there))
        there.editor.insert([Block(.heading2, "From pad")])
        await here.flush(); await there.flush()
        for _ in 0..<2 {
            _ = try await pad.disk.absorb(mac.disk, included: [:])
            _ = try await mac.disk.absorb(pad.disk, included: [:])
            await mac.reload(); await pad.reload()
            await here.reloadFromDisk(); await there.reloadFromDisk()
            await here.flush(); await there.flush()
        }
        for note in [here, there] {
            #expect(words(note).contains("Shared by mac") && words(note).contains("From pad"), "\(words(note))")
        }
        #expect(mac.synced.document(id) == pad.synced.document(id))
        #expect(Set(pad.search("from pad").map(\.id)) == [first.id, second.id])
    }

    @Test func aFileThatIsMissingOrBroken() async throws {
        let library = library(), (first, second, id) = try await two(library), url = library.disk.root.appending(path: "synced/\(id.uuidString).json")
        try FileManager.default.removeItem(at: url)
        let again = self.library(library.disk.root)
        await again.reload()
        let here = try await TextNote.open(first, in: again)
        #expect(words(here).contains("Shared"), "the document's own copy")
        here.editor.change(try block("Shared", in: here)) { $0.text = "Back" }
        await here.flush()
        #expect(here.errorMessage == nil && FileManager.default.fileExists(atPath: url.path))
        #expect(words(try await TextNote.open(second, in: again)).contains("Back"))

        // Written by a newer version, say. It's left alone, and nothing written here is lost.
        try Data("{\"format\":99}".utf8).write(to: url)
        let last = self.library(library.disk.root)
        await last.reload()
        let there = try await TextNote.open(first, in: last)
        there.editor.change(try block("Back", in: there)) { $0.text = "Mine" }
        await there.flush()
        let left = try String(contentsOf: url, encoding: .utf8)
        #expect(there.errorMessage != nil && left.contains("99"))
        #expect(try await last.disk.document(first.id)?.plainText.contains("Mine") == true)
    }

    // MARK: Files

    /// Made up, but with a film's name and a picture for it.
    private func film(in note: TextNote, at words: String) async throws -> AttachedFile {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), url = folder.appending(path: "Estuary.mp4")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) }).write(to: url)
        note.editor.reveal(try block(words, in: note))
        await note.addFiles([url])
        let poster = try await note.disk.addPhoto(photo(), note: note.note.id).name, block = try #require(note.editor.document.blocks.first { $0.kind == .file })
        note.editor.change(block.id) { $0.file?.poster = poster }
        return try #require(note.editor.block(block.id)?.file)
    }

    private func isHere(_ name: String?, _ note: Note, _ library: Library) -> Bool { name.map { FileManager.default.fileExists(atPath: library.disk.blockURL(note.id, $0).path) } ?? false }

    @Test func aFilmOutlivesTheDocumentItWasAddedIn() async throws {
        let library = library(), (first, second, id) = try await two(library), here = try await TextNote.open(first, in: library), window = try await onScreen(here)
        defer { window.isHidden = true }
        let film = try await film(in: here, at: "Shared")
        var bookmark = Bookmark("https://example.com")
        bookmark.picture = try await library.disk.addPhoto(photo(), note: first.id).name
        let inTemplate = try await library.disk.addPhoto(photo(), note: first.id).name
        here.editor.change(try place(in: here).id) { $0.sharedBlocks += [.bookmark(bookmark), .template("Photo", [.image(inTemplate, width: 40, height: 20)])] }
        let names = [film.source, film.poster, bookmark.picture, inTemplate]
        #expect(here.editor.syncedID(holding: try #require(here.editor.document.blocks.first { $0.kind == .file }).id) == id)
        await here.close()
        #expect(here.errorMessage == nil && names.allSatisfy { $0.map(library.disk.isShared) == true })

        await library.deleteForever(first.id)
        #expect(!FileManager.default.fileExists(atPath: library.disk.folder(first.id).path))
        let there = try await TextNote.open(second, in: library)
        #expect(there.editor.document.blocks.compactMap(\.file) == [film] && names.allSatisfy { isHere($0, second, library) })
        #expect(there.editor.media.state(film.source) == .ready && library.disk.state(of: film.source, note: second.id) == .ready)
        #expect(try Data(contentsOf: library.disk.blockURL(second.id, film.source)).count == 200_000)
        #expect(try await there.exportMarkdown().pathExtension == "zip" && there.exported(there.printed.blocks).places[film.source] == "files/Estuary.mp4")
        // In another folder, and then moved to another document as an ordinary block.
        let other = self.library()
        _ = try await other.disk.absorb(library.disk, included: [:])
        #expect(names.allSatisfy { isHere($0, second, other) })
        let third = try await library.createDocument(titled: "Third", [Block(.paragraph, "Words")], in: nil), block = try #require(there.editor.document.blocks.first { $0.kind == .file })
        await there.move([block.id], to: third)
        let alone = try #require(try await library.disk.document(third.id)?.blocks.compactMap(\.file).first)
        #expect(alone.source != film.source && !library.disk.isShared(alone.source) && isHere(alone.source, third, library) && isHere(alone.poster, third, library))
    }

    /// The document is deleted before its file could be shared, as when that's still in iCloud.
    @Test func aFileThatHadNotArrivedIsKept() async throws {
        let library = library(), (first, second, _) = try await two(library), name = "\(UUID().uuidString).mp4", photos = library.disk.photoURL(first.id, name).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let standIn = photos.appending(path: ".\(name).icloud")
        try Data("stand-in".utf8).write(to: standIn)
        let here = try await TextNote.open(first, in: library)
        here.editor.change(try place(in: here).id) { $0.sharedBlocks += [.file(AttachedFile(name, name: "Film.mp4"))] }
        await here.close()
        #expect(here.errorMessage == nil && !library.disk.isShared(name), "saving doesn't wait for it")
        await library.deleteForever(first.id)
        #expect(library.disk.isShared(name))
        let there = try await TextNote.open(second, in: library)
        #expect(there.editor.document.blocks.compactMap(\.file).map(\.source) == [name] && LibraryDisk.isThere(library.disk.blockURL(second.id, name)))
    }

    /// Moved straight after it was added, before anything was saved.
    @Test func movingAPlaceWithAFilm() async throws {
        let library = library(), (first, second, id) = try await two(library), here = try await TextNote.open(first, in: library), window = try await onScreen(here)
        defer { window.isHidden = true }
        let film = try await film(in: here, at: "Shared"), third = try await library.createDocument(titled: "Third", [Block(.paragraph, "Words")], in: nil)
        await here.move([try place(in: here).id], to: third)
        #expect(here.errorMessage == nil && !here.editor.document.syncedIDs.contains(id))
        await here.close()
        await library.deleteForever(first.id)
        for note in [second, third] {
            let there = try await TextNote.open(note, in: library)
            #expect(there.editor.document.blocks.compactMap(\.file) == [film] && isHere(film.source, note, library) && isHere(film.poster, note, library))
        }
    }

    /// Tabs are the document's own, and so are the files in them.
    @Test func aFilmInATab() async throws {
        let library = library()
        var tabs = Block.tabs(["One", "Two"])
        tabs.setContents([Block(.toggle, "Films")], of: tabs.parts[1].id)
        let first = try await library.createDocument(titled: "First", BlockTree.flatten([tabs, Block(.paragraph, "After")]), in: nil), second = try await library.createDocument(titled: "Second", [Block(.paragraph, "Other")], in: nil)
        let here = try await TextNote.open(first, in: library), window = try await onScreen(here)
        defer { window.isHidden = true }
        let film = try await film(in: here, at: "Films"), added = try #require(here.editor.document.blocks.first { $0.kind == .file })
        #expect(added.place?.part == tabs.parts[1].id)
        await here.flush()
        #expect(here.exported(here.printed.blocks).places[film.source] == "files/Estuary.mp4")
        await here.move([tabs.id], to: second)
        #expect(here.errorMessage == nil)
        await here.close()
        await library.deleteForever(first.id)
        let there = try await TextNote.open(second, in: library), copy = try #require(there.editor.document.blocks.first { $0.kind == .file }), file = try #require(copy.file)
        #expect(file.source != film.source && isHere(file.source, second, library) && isHere(file.poster, second, library))
        #expect(BlockTree.nest(there.editor.document.blocks).first { $0.kind == .tabs }?.parts.map(\.name) == ["One", "Two"] && copy.place?.part == tabs.parts[1].id)
    }
}
