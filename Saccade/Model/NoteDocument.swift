import Observation
import PDFKit
import PencilKit
import UIKit

/// An open note: everything on its pages, held in memory and written back as it changes.
@MainActor @Observable
final class NoteDocument: InkPages {
    private(set) var note: Note
    private(set) var contents: [UUID: PageContent] = [:]
    @ObservationIgnored private(set) var drawings: [UUID: PKDrawing] = [:]

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored let renderer: PageRenderer
    @ObservationIgnored let text: TextIndex
    @ObservationIgnored let outline: [OutlineEntry]
    @ObservationIgnored let disk: LibraryDisk
    @ObservationIgnored private let library: Library

    /// Tells the canvas which pages to redraw; `nil` means the page list itself changed.
    @ObservationIgnored var onContentChange: ((UUID?) -> Void)?
    @ObservationIgnored var onPaperChange: (() -> Void)?
    @ObservationIgnored var onInkReplaced: (() -> Void)?

    @ObservationIgnored private var dirty: Set<PageFile> = []
    @ObservationIgnored private var noteDirty = false
    @ObservationIgnored private var known: [PageFile: Data] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Counts writes starting and finishing, so a reload can tell that what it read is already out of date.
    @ObservationIgnored private var writeGeneration = 0
    @ObservationIgnored private var writesInFlight = 0

    static func open(_ note: Note, in library: Library) async throws -> NoteDocument {
        let disk = library.disk
        let url = disk.pdfURL(note.id)
        let needsPDF = note.pages.contains { $0.pdfIndex != nil }
        let files = await disk.pageFiles(note.id)
        // Off the disk actor: a large PDF may still be downloading from iCloud, and other notes must keep saving.
        let (pdf, outline) = try await Task.detached { () -> (Data?, [OutlineEntry]) in
            guard needsPDF else { return (nil, []) }
            let data = try LibraryDisk.read(url)
            return (data, OutlineEntry.entries(of: PDFDocument(data: data)))
        }.value
        return NoteDocument(note: note, library: library, files: files, pdf: pdf, outline: outline)
    }

    private init(note: Note, library: Library, files: [PageFile: Data], pdf: Data?, outline: [OutlineEntry]) {
        self.note = note
        self.library = library
        self.outline = outline
        disk = library.disk
        renderer = PageRenderer(pdf: pdf)
        text = TextIndex(pdf: pdf)
        for (file, data) in files { apply(file, data) }
        forgetErasedShapes()
    }

    /// Records outlive their strokes while a note is open, so undo can bring a shape back whole. A day's grace covers
    /// ink that is still on its way from another device. Nothing is written until the page next changes.
    private func forgetErasedShapes() {
        for (page, content) in contents where !content.shapes.isEmpty {
            let drawn = Set((drawings[page]?.strokes ?? []).map(\.shapeID))
            contents[page]?.shapes.removeAll { !drawn.contains($0.id) && $0.drawnAt.timeIntervalSinceNow < -86400 }
        }
    }

    func content(_ page: UUID) -> PageContent { contents[page] ?? PageContent() }
    func photoURL(_ name: String) -> URL { disk.photoURL(note.id, name) }
    func isDark(_ page: UUID) -> Bool { note.pages.first { $0.id == page }?.isDark == true }

    // MARK: Editing

    /// Changes the photos, text and highlights on a page as one undoable step.
    func edit(_ page: UUID, _ change: (inout PageContent) -> Void) {
        let before = content(page)
        var after = before
        change(&after)
        guard after != before else { return }
        contents[page] = after
        undoManager.registerUndo(withTarget: self) { doc in
            MainActor.assumeIsolated { doc.edit(page) { $0 = before } }
        }
        touch(PageFile(page: page, kind: .content))
        onContentChange?(page)
    }

    func grouped(_ body: () -> Void) {
        undoManager.beginUndoGrouping()
        body()
        undoManager.endUndoGrouping()
    }

    func setDrawing(_ drawing: PKDrawing, page: UUID) {
        drawings[page] = drawing
        touch(PageFile(page: page, kind: .ink))
        followShapes(to: page)
    }

    /// The lasso can carry a shape to another page. Its record goes along.
    private func followShapes(to page: UUID) {
        let here = Set((drawings[page]?.strokes ?? []).map(\.shapeID)).subtracting(content(page).shapes.map(\.id))
        guard !here.isEmpty else { return }
        for (other, content) in contents where other != page {
            let moved = content.shapes.filter { here.contains($0.id) }
            guard !moved.isEmpty else { continue }
            contents[other]?.shapes.removeAll { here.contains($0.id) }
            contents[page, default: PageContent()].shapes += moved
            touch(PageFile(page: other, kind: .content))
            touch(PageFile(page: page, kind: .content))
        }
    }

    func editPages(_ change: (inout [Page]) -> Void) {
        change(&note.pages)
        // Ink undo steps refer to positions on the old page layout, so they can't be replayed after this.
        undoManager.removeAllActions()
        noteDirty = true
        scheduleSave()
        onContentChange?(nil)
    }

    /// Changes how every sheet of paper looks but not where anything is, so earlier steps can still be undone.
    func editPaper(_ change: (inout Page) -> Void) {
        for index in note.pages.indices where note.pages[index].pdfIndex == nil { change(&note.pages[index]) }
        noteDirty = true
        scheduleSave()
        onPaperChange?()
    }

    /// Adds a page at the end. Nothing else moves, so earlier steps can still be undone.
    func append(_ page: Page) {
        note.pages.append(page)
        noteDirty = true
        scheduleSave()
    }

    func rename(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != note.title else { return }
        note.title = title
        noteDirty = true
        scheduleSave()
    }

    /// The library moved or starred it. This has a copy of its own, which would put it back when it's next saved.
    func file(like other: Note) {
        note.file(like: other)
        library.save(note)
    }

    func addPhoto(_ data: Data) async throws -> (name: String, size: CGSize) {
        try await disk.addPhoto(data, note: note.id)
    }

    // MARK: Saving

    private func touch(_ file: PageFile) {
        dirty.insert(file)
        noteDirty = true
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await flush()
        }
    }

    func flush() async {
        saveTask?.cancel()
        guard noteDirty || !dirty.isEmpty else { return }
        let files = dirty
        dirty = []
        noteDirty = false
        note.modifiedAt = Date()
        note.editedAt = note.modifiedAt
        let saving = library.save(note)
        writesInFlight += 1
        writeGeneration += 1
        defer {
            writesInFlight -= 1
            writeGeneration += 1
        }
        for file in files {
            let data: Data?
            switch file.kind {
            case .content: data = try? LibraryDisk.encoder.encode(content(file.page))
            case .ink: data = (drawings[file.page] ?? PKDrawing()).dataRepresentation()
            }
            guard let data else { continue }
            known[file] = data
            do {
                try await disk.write(data, page: file, note: note.id)
            } catch {
                dirty.insert(file)
                library.errorMessage = "Your latest changes aren’t saved yet. \(error.localizedDescription)"
            }
        }
        await saving.value
    }

    // MARK: Changes from other devices

    func reloadFromDisk() async {
        var files: [PageFile: Data]
        var generation: Int
        repeat {
            while writesInFlight > 0 { try? await Task.sleep(for: .milliseconds(100)) }
            generation = writeGeneration
            files = await disk.pageFiles(note.id)
        } while generation != writeGeneration
        var inkChanged = false
        for (file, data) in files where known[file] != data && !dirty.contains(file) {
            apply(file, data)
            if file.kind == .ink { inkChanged = true } else { onContentChange?(file.page) }
        }
        if !noteDirty, let latest = await disk.note(note.id), latest.modifiedAt > note.modifiedAt {
            let pagesChanged = latest.pages != note.pages
            note = latest
            if pagesChanged { onContentChange?(nil) }
        }
        if inkChanged { onInkReplaced?() }
    }

    private func apply(_ file: PageFile, _ data: Data) {
        known[file] = data
        switch file.kind {
        case .content:
            if let value = try? LibraryDisk.decoder.decode(PageContent.self, from: data) { contents[file.page] = value }
        case .ink:
            if let value = try? PKDrawing(data: data) { drawings[file.page] = value }
        }
    }
}

struct OutlineEntry: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let depth: Int
    let pdfIndex: Int

    nonisolated static func entries(of pdf: PDFDocument?) -> [OutlineEntry] {
        guard let pdf, let root = pdf.outlineRoot else { return [] }
        var result: [OutlineEntry] = []
        func walk(_ node: PDFOutline, _ depth: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                if let title = child.label, let page = child.destination?.page {
                    result.append(OutlineEntry(id: result.count, title: title, depth: depth, pdfIndex: pdf.index(for: page)))
                }
                if depth < 3 { walk(child, depth + 1) }
            }
        }
        walk(root, 0)
        return result
    }
}
