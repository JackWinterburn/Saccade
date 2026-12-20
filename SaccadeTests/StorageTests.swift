import PencilKit
import Testing
import UIKit
@testable import Saccade

@MainActor struct StorageTests {
    private func folder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }

    private func library() -> Library {
        Library(localRoot: URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    private func stroke(_ from: CGPoint, _ to: CGPoint, at time: TimeInterval = 0) -> PKStroke {
        let points = [from, to].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) * 0.1, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: time)))
    }

    private func photo(_ side: Int = 40) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side * 2), format: format).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: side, height: side * 2)) }
    }

    @Test func everythingOnAPageSurvivesReopening() async throws {
        let library = library()
        let note = try await library.createNotebook()
        let doc = try await NoteDocument.open(note, in: library), page = note.pages[0].id
        let saved = try await doc.addPhoto(photo())
        #expect(saved.size == CGSize(width: 40, height: 80))
        doc.edit(page) {
            $0.items.append(Item(kind: .text, frame: CGRect(x: 1, y: 2, width: 3, height: 4), text: "hello"))
            $0.items.append(Item(kind: .photo, frame: CGRect(x: 5, y: 6, width: 40, height: 80), photo: saved.name))
        }
        doc.setDrawing(PKDrawing(strokes: [stroke(.zero, CGPoint(x: 50, y: 50))]), page: page)
        doc.rename("Renamed")
        await doc.flush()

        let again = Library(localRoot: library.disk.root)
        await again.reload()
        let found = try #require(again.notes.first)
        #expect(found.title == "Renamed")
        let reopened = try await NoteDocument.open(found, in: again)
        #expect(reopened.content(page) == doc.content(page))
        #expect(reopened.drawings[page]?.strokes.count == 1)
    }

    @Test func refusesPhotosOverTheLimit() async throws {
        let library = library()
        let doc = try await NoteDocument.open(library.createNotebook(), in: library)
        await #expect(throws: LibraryError.self) { try await doc.addPhoto(Data(count: PhotoLimit.bytes + 1)) }
        await #expect(throws: LibraryError.self) { try await doc.addPhoto(Data("not a photo".utf8)) }
    }

    @Test func undoAndRedoContentEdits() async throws {
        let library = library()
        let doc = try await NoteDocument.open(library.createNotebook(), in: library), page = doc.note.pages[0].id
        doc.undoManager.groupsByEvent = false
        doc.undoManager.beginUndoGrouping()
        doc.edit(page) { $0.marks.append(Mark(rects: [], text: "a")) }
        doc.undoManager.endUndoGrouping()
        doc.undoManager.undo()
        #expect(doc.content(page).marks.isEmpty)
        doc.undoManager.redo()
        #expect(doc.content(page).marks.count == 1)
    }

    @Test func editsOnAnotherDeviceArriveWithoutLosingLocalOnes() async throws {
        let mine = library()
        let note = try await mine.createNotebook()
        let doc = try await NoteDocument.open(note, in: mine), first = note.pages[0].id
        doc.addPages(1)
        await doc.flush()
        let second = doc.note.pages[1].id

        let theirs = Library(localRoot: mine.disk.root)
        await theirs.reload()
        let other = try await NoteDocument.open(try #require(theirs.notes.first), in: theirs)
        other.edit(second) { $0.marks.append(Mark(rects: [], text: "theirs")) }
        await other.flush()

        doc.edit(first) { $0.marks.append(Mark(rects: [], text: "mine")) }
        await doc.reloadFromDisk()
        #expect(doc.content(first).marks.map(\.text) == ["mine"])
        #expect(doc.content(second).marks.map(\.text) == ["theirs"])
    }

    @Test func mergesBothSidesOfAConflict() throws {
        let shared = stroke(.zero, CGPoint(x: 9, y: 9), at: 1)
        let a = PKDrawing(strokes: [shared, stroke(.zero, CGPoint(x: 5, y: 0), at: 2)])
        let b = PKDrawing(strokes: [shared, stroke(.zero, CGPoint(x: 0, y: 5), at: 3)])
        let data = try #require(Merge.pageFile(a.dataRepresentation(), b.dataRepresentation(), kind: .ink))
        #expect(try PKDrawing(data: data).strokes.count == 3)

        let mark = Mark(rects: [], text: "both")
        let merged = Merge.content(PageContent(marks: [mark, Mark(rects: [], text: "a")]), PageContent(marks: [mark, Mark(rects: [], text: "b")]))
        #expect(merged.marks.map(\.text) == ["both", "a", "b"])
    }

    @Test func conflictingPageListsKeepEveryPage() {
        let shared = Page.blank(.plain), mine = Page.blank(.ruled), theirs = Page.blank(.dots)
        var a = Note(title: "Old", kind: .notebook, pages: [shared, mine]), b = a
        a.modifiedAt = Date(timeIntervalSince1970: 1)
        b.modifiedAt = Date(timeIntervalSince1970: 2)
        b.title = "New"
        b.pages = [shared, theirs]
        #expect(Merge.note(a, b) == Merge.note(b, a))
        #expect(Merge.note(a, b).title == "New")
        #expect(Set(Merge.note(a, b).pages.map(\.id)) == [shared.id, mine.id, theirs.id])
    }

    /// Joining a folder, leaving it and joining again, with edits made at every stage.
    @Test func switchingFoldersAlwaysKeepsTheLatestWork() async throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = folder(), cloud = folder()
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let library = Library(localRoot: local, defaults: defaults)
        let note = try await library.createNotebook(), page = note.pages[0].id

        func write(_ text: String, in library: Library) async throws {
            await library.reload()
            let doc = try await NoteDocument.open(try #require(library.notes.first), in: library)
            doc.edit(page) { $0.marks.append(Mark(rects: [], text: text)) }
            await doc.flush()
            // The note's own file is saved in the background.
            while await library.disk.note(note.id)?.modifiedAt != doc.note.modifiedAt { try await Task.sleep(for: .milliseconds(10)) }
        }
        func texts(_ library: Library) async throws -> [String] {
            await library.reload()
            return try await NoteDocument.open(try #require(library.notes.first), in: library).content(page).marks.map(\.text)
        }

        await library.useFolder(cloud)
        #expect(library.usesChosenFolder && library.disk.root.path == cloud.appending(path: "Saccade").path)
        try await write("while syncing", in: library)

        // A fresh launch goes back to the same folder.
        let relaunched = Library(localRoot: local, defaults: defaults)
        #expect(relaunched.usesChosenFolder)
        #expect(try await texts(relaunched) == ["while syncing"])

        await relaunched.useThisDevice()
        #expect(!relaunched.usesChosenFolder && relaunched.disk.root == local)
        #expect(try await texts(relaunched) == ["while syncing"])
        try await write("on its own", in: relaunched)

        // Meanwhile another device kept using the folder.
        try await write("elsewhere", in: Library(localRoot: cloud.appending(path: "Saccade"), defaults: try #require(UserDefaults(suiteName: suite + "-2"))))
        await relaunched.useFolder(cloud)
        #expect(Set(try await texts(relaunched)) == ["while syncing", "on its own", "elsewhere"])

        // Erasing something stays erased when only one side changed.
        let doc = try await NoteDocument.open(try #require(relaunched.notes.first), in: relaunched)
        doc.edit(page) { $0.marks.removeAll { $0.text == "elsewhere" } }
        await doc.flush()
        while await relaunched.disk.note(note.id)?.modifiedAt != doc.note.modifiedAt { try await Task.sleep(for: .milliseconds(10)) }
        await relaunched.useThisDevice()
        #expect(Set(try await texts(relaunched)) == ["while syncing", "on its own"])
        #expect(relaunched.errorMessage == nil)
    }

    @Test func refusesItsOwnFolderAsASyncFolder() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let parent = folder(), library = Library(localRoot: parent.appending(path: "Saccade"), defaults: defaults)
        _ = try await library.createNotebook()
        for picked in [parent, library.disk.root] {
            await library.useFolder(picked)
            #expect(!library.usesChosenFolder && library.errorMessage != nil)
        }
    }

    /// iCloud writes through its own file coordinator; an open note has to notice without being asked.
    @Test func openNoteUpdatesWhenTheFolderChanges() async throws {
        let library = library()
        let note = try await library.createNotebook(), page = note.pages[0].id
        let doc = try await NoteDocument.open(note, in: library)
        library.onExternalChange = { Task { await doc.reloadFromDisk() } }
        library.startWatching()
        defer { library.stopWatching() }
        try await Task.sleep(for: .seconds(1))

        let data = try LibraryDisk.encoder.encode(PageContent(marks: [Mark(rects: [], text: "from the iPad")]))
        let url = library.disk.folder(note.id).appending(path: "pages/\(page.uuidString).json")
        try await Task.detached {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { try? data.write(to: $0, options: .atomic) }
            if let error { throw error }
        }.value
        for _ in 0..<50 where doc.content(page).marks.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(doc.content(page).marks.map(\.text) == ["from the iPad"])
    }

    @Test func importsAndExportsPDFs() async throws {
        let library = library()
        let note = try await library.importPDF(fixture("Rotated"))
        #expect(note.title == "Rotated" && note.pages.count == 4)
        #expect(note.pages[0].size == CGSize(width: 380, height: 540) && note.pages[1].size == CGSize(width: 540, height: 380))
        let doc = try await NoteDocument.open(note, in: library)
        doc.setDrawing(PKDrawing(strokes: [stroke(CGPoint(x: 20, y: 20), CGPoint(x: 200, y: 200))]), page: note.pages[0].id)
        let url = try await Exporter.export(doc)
        let exported = try #require(CGPDFDocument(url as CFURL))
        #expect(exported.numberOfPages == 4)
        #expect(exported.page(at: 2)?.getBoxRect(.mediaBox).size == CGSize(width: 540, height: 380))
    }

    @Test func rejectsFilesThatAreNotPDFs() async throws {
        let library = library()
        let url = URL.temporaryDirectory.appending(path: "fake.pdf")
        try Data("nope".utf8).write(to: url)
        await #expect(throws: LibraryError.self) { try await library.importPDF(url) }
        #expect(await library.disk.noteIDs().isEmpty)
    }
}

private extension NoteDocument {
    func addPages(_ count: Int) { editPages { $0 += (0..<count).map { _ in Page.blank(.plain) } } }
}
