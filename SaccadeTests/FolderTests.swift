import Foundation
import Testing
@testable import Saccade

struct FolderTreeTests {
    private func folder(_ name: String, in parent: Folder? = nil) -> Folder { Folder(name: name, parent: parent?.id) }

    @Test func nestsToAnyDepthInNaturalOrder() {
        let university = folder("University"), physics = folder("Physics", in: university), labs = folder("Labs", in: physics)
        let week10 = folder("Week 10", in: labs), week2 = folder("Week 2", in: labs), art = folder("art")
        let tree = FolderTree([week10, labs, university, week2, art, physics])
        #expect(tree.rows().map(\.folder.name) == ["art", "University", "Physics", "Labs", "Week 2", "Week 10"])
        #expect(tree.rows().map(\.depth) == [0, 0, 1, 2, 3, 3])
        #expect(tree.path(to: week2.id).map(\.name) == ["University", "Physics", "Labs", "Week 2"])
        #expect(tree.family(of: physics.id) == [physics.id, labs.id, week2.id, week10.id])
    }

    /// One device moved A into B while another moved B into A.
    @Test func tanglesStayReachable() {
        var a = folder("A"), b = folder("B")
        a.parent = b.id
        b.parent = a.id
        let inside = folder("Inside", in: a), tree = FolderTree([a, b, inside])
        #expect(Set(tree.rows().map(\.id)) == [a.id, b.id, inside.id])
        #expect(tree.path(to: inside.id).map(\.name) == ["A", "Inside"])
    }

    @Test func foldersInsideADeletedOneComeToTheTop() {
        var gone = folder("Gone")
        gone.deletedAt = Date()
        let kept = folder("Kept", in: gone), tree = FolderTree([gone, kept])
        #expect(tree.rows().map(\.folder.name) == ["Kept"])
        #expect(tree[gone.id] == nil)
    }
}

@MainActor struct FolderTests {
    private func folder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }

    /// Saving happens in the background, so ask the disk until it agrees.
    private func settled(_ condition: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Never reached the disk")
    }

    @Test func foldersHoldEveryKindOfNoteAndSurviveRelaunching() async throws {
        let root = folder(), library = Library(localRoot: root)
        let work = library.createFolder("Work", color: .orange, in: nil), client = library.createFolder("Client", in: work.id)
        let notebook = try await library.createNotebook(in: client.id), board = try await library.createWhiteboard(in: client.id)
        let loose = try await library.createNotebook()
        try await settled { await library.disk.folders().count == 2 }

        let relaunched = Library(localRoot: root)
        await relaunched.reload()
        #expect(relaunched.tree.path(to: client.id).map(\.name) == ["Work", "Client"])
        #expect(relaunched.tree[work.id]?.color == .orange)
        #expect(Set(relaunched.notes(in: .folder(client.id)).map(\.id)) == [notebook.id, board.id])
        #expect(relaunched.notes(in: .unsorted).map(\.id) == [loose.id])
        #expect(relaunched.notes(in: .all).count == 3)
    }

    @Test func aFolderCannotGoInsideItself() {
        let library = Library(localRoot: folder())
        let outer = library.createFolder("Outer", in: nil), inner = library.createFolder("Inner", in: outer.id)
        library.moveFolder(outer.id, to: inner.id)
        library.moveFolder(outer.id, to: outer.id)
        #expect(library.tree[outer.id]?.parent == nil)
        library.moveFolder(inner.id, to: nil)
        #expect(library.tree.children(of: nil).count == 2)
    }

    @Test(arguments: [true, false]) func deletingAFolderKeepsOrBinsItsNotes(_ keeping: Bool) async throws {
        let library = Library(localRoot: folder())
        let outer = library.createFolder("Outer", in: nil), inner = library.createFolder("Inner", in: outer.id), deepest = library.createFolder("Deepest", in: inner.id)
        let note = try await library.createNotebook(in: deepest.id)
        library.deleteFolder(inner.id, keepingNotes: keeping)
        #expect(library.tree.rows().map(\.folder.name) == ["Outer"])
        #expect(library.notes(in: .folder(outer.id)).map(\.id) == (keeping ? [note.id] : []))
        #expect(library.notes(in: .trash).map(\.id) == (keeping ? [] : [note.id]))
        // Its folder has gone, so it comes back somewhere it can be found.
        library.restore(note.id)
        #expect(library.notes(in: keeping ? .folder(outer.id) : .unsorted).map(\.id) == [note.id])
    }

    @Test func onlyDropsThatWouldChangeSomethingAreTaken() async throws {
        let library = Library(localRoot: folder())
        let work = library.createFolder("Work", color: .orange, in: nil), client = library.createFolder("Client", in: work.id)
        let filed = try await library.createNotebook(in: work.id), loose = try await library.createNotebook()
        func canDrop(_ item: LibraryItem, _ target: DropTarget) -> Bool { library.canDrop(item, on: target) }

        #expect(canDrop(.note(loose.id), .place(.folder(client.id))))
        #expect(!canDrop(.note(filed.id), .place(.folder(work.id))))
        #expect(canDrop(.note(filed.id), .place(.unsorted)) && !canDrop(.note(loose.id), .place(.unsorted)))
        #expect(canDrop(.note(loose.id), .place(.favourites)) && canDrop(.note(loose.id), .place(.trash)))
        #expect(!canDrop(.note(loose.id), .place(.all)) && !canDrop(.note(loose.id), .top))

        #expect(!canDrop(.folder(work.id), .place(.folder(work.id))) && !canDrop(.folder(work.id), .place(.folder(client.id))))
        #expect(canDrop(.folder(client.id), .top) && !canDrop(.folder(client.id), .place(.folder(work.id))))
        #expect(!canDrop(.folder(work.id), .top) && !canDrop(.folder(work.id), .place(.favourites)))
        #expect(canDrop(.folder(work.id), .place(.trash)))
    }

    /// An open note holds a copy of its own, and saving that mustn't put it back where it was.
    @Test func anOpenNoteStaysWhereItWasMoved() async throws {
        let library = Library(localRoot: folder())
        let work = library.createFolder("Work", color: .orange, in: nil)
        let notebook = try await library.createNotebook(), document = try await NoteDocument.open(notebook, in: library)
        library.move([notebook.id], to: work.id)
        document.file(like: try #require(library.notes.first { $0.id == notebook.id }))
        document.rename("Written on since")
        await document.flush()
        let saved = try #require(library.notes.first { $0.id == notebook.id })
        #expect(saved.folder == work.id && saved.title == "Written on since")
    }

    @Test func filingKeepsANotesDate() async throws {
        let library = Library(localRoot: folder())
        let work = library.createFolder("Work", in: nil), note = try await library.createNotebook()
        library.move([note.id], to: work.id)
        let moved = try #require(library.notes.first)
        #expect(moved.folder == work.id && moved.lastEdited == note.modifiedAt && moved.modifiedAt > note.modifiedAt)
    }

    @Test func filingOnOneDeviceSurvivesWritingOnAnother() {
        var filed = Note(title: "Note", kind: .notebook, modifiedAt: Date(timeIntervalSince1970: 1), pages: []), written = filed
        filed.folder = UUID()
        filed.filedAt = Date(timeIntervalSince1970: 2)
        filed.modifiedAt = Date(timeIntervalSince1970: 2)
        written.title = "Written"
        written.modifiedAt = Date(timeIntervalSince1970: 3)
        #expect(Merge.note(filed, written) == Merge.note(written, filed))
        #expect(Merge.note(filed, written).title == "Written" && Merge.note(filed, written).folder == filed.folder)
    }

    /// Two devices that were apart: one renamed a folder, the other deleted one.
    @Test func devicesAgreeOnFolders() async throws {
        let here = LibraryDisk(root: folder()), there = LibraryDisk(root: folder())
        var kept = Folder(name: "Kept", modifiedAt: Date(timeIntervalSince1970: 1)), gone = Folder(name: "Gone", modifiedAt: Date(timeIntervalSince1970: 1))
        for disk in [here, there] { for folder in [kept, gone] { try await disk.save(folder) } }
        kept.name = "Renamed"
        kept.modifiedAt = Date(timeIntervalSince1970: 2)
        try await here.save(kept)
        gone.deletedAt = Date(timeIntervalSince1970: 3)
        gone.modifiedAt = Date(timeIntervalSince1970: 3)
        try await there.save(gone)
        _ = try await here.absorb(there, included: [:])
        _ = try await there.absorb(here, included: [:])
        for disk in [here, there] { #expect(FolderTree(await disk.folders()).rows().map(\.folder.name) == ["Renamed"]) }
    }

    /// Notes written before folders existed have no folder in their file.
    @Test func olderNotesOpenAsUnsorted() throws {
        let json = #"{"id":"6F9B1E0C-3C0B-4C55-9C43-0D6C3C5A8E11","title":"Old","kind":"notebook","createdAt":"2026-01-01T00:00:00Z","modifiedAt":"2026-01-01T00:00:00Z","favourite":false,"pages":[]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let note = try decoder.decode(Note.self, from: Data(json.utf8))
        #expect(note.folder == nil && note.lastEdited == note.modifiedAt)
    }
}

struct SentenceLayoutTests {
    private let widths: [CGFloat] = [50, 30, 80, 20, 60, 90, 40, 70, 30, 50]

    @Test(arguments: 0..<10) func theCurrentWordStaysPutAndTheRestReadInOrder(_ current: Int) {
        let reach = (left: widths[current] * 0.4, right: widths[current] * 0.6)
        let spots = SentenceLayout.arrange(widths: widths, current: current, reach: reach, space: 10, width: 220)
        #expect(spots.map(\.word) == Array(widths.indices))
        #expect(spots[current] == .init(word: current, x: -reach.left, line: 0))
        for (a, b) in zip(spots, spots.dropFirst()) {
            #expect(b.line == a.line ? abs(a.x + widths[a.word] + 10 - b.x) < 0.01 : b.line == a.line + 1)
        }
        for spot in spots { #expect(spot.x >= -110.01 && spot.x + widths[spot.word] <= 110.01) }
    }

    @Test func aWordWiderThanTheLineStillAppears() {
        let spots = SentenceLayout.arrange(widths: [20, 500, 20], current: 0, reach: (10, 10), space: 5, width: 100)
        #expect(spots.map(\.line) == [0, 1, 2])
    }
}

@MainActor struct ToolTests {
    @Test func anEraserPickedUpWithThePencilGoesBack() {
        let tools = ToolState()
        tools.tool = .highlighter
        tools.pencilSwitched(toPrevious: false)
        #expect(tools.tool == .eraser && tools.eraserIsBorrowed)
        tools.returnEraser()
        #expect(tools.tool == .highlighter && !tools.eraserIsBorrowed)
        // A second double-tap puts it back by hand.
        tools.pencilSwitched(toPrevious: false)
        tools.pencilSwitched(toPrevious: false)
        #expect(tools.tool == .highlighter)
    }

    @Test func anEraserChosenOnScreenStays() {
        let tools = ToolState()
        tools.tool = .pen
        tools.tool = .eraser
        tools.returnEraser()
        #expect(tools.tool == .eraser)
        tools.tool = .pen
        tools.pencilSwitched(toPrevious: false)
        tools.keepEraser()
        tools.returnEraser()
        #expect(tools.tool == .eraser)
    }
}
