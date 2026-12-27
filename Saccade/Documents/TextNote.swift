import Forme
import Observation
import UIKit

/// An open document: the editor's words, written back as they change.
@MainActor @Observable
final class TextNote {
    private(set) var note: Note
    var errorMessage: String?
    @ObservationIgnored let editor: BlockEditor
    @ObservationIgnored let disk: LibraryDisk
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var textDirty = false
    @ObservationIgnored private var noteDirty = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    static func open(_ note: Note, in library: Library) async throws -> TextNote {
        let disk = library.disk
        return TextNote(note, try await disk.document(note.id) ?? BlockDocument(), library)
    }

    private init(_ note: Note, _ document: BlockDocument, _ library: Library) {
        self.note = note
        self.library = library
        disk = library.disk
        var theme = BlockTheme()
        theme.accent = Theme.uiAccent
        editor = BlockEditor(document, device: library.device, theme: theme)
        let disk = disk, id = note.id
        // Only ever a file of this note's own, whatever a pasted block says.
        editor.image = { disk.photoURL(id, ($0 as NSString).lastPathComponent) }
        editor.onChange = { [weak self] in self?.touch(text: true) }
        editor.onImageData = { [weak self] data in Task { await self?.addPhoto(data) } }
        editor.onImageFile = { [weak self] source, data in Task { await self?.keep(data, as: source) } }
        library.onExternalChange = { [weak self] in Task { await self?.reloadFromDisk() } }
    }

    func rename(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != note.title else { return }
        note.title = title
        touch(text: false)
    }

    // MARK: Photos

    func addPhoto(_ data: Data) async {
        do {
            let photo = try await disk.addPhoto(data, note: note.id)
            editor.insertImage(photo.name, size: photo.size)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A photo that came with blocks pasted from another document.
    private func keep(_ data: Data, as name: String) async {
        guard name == (name as NSString).lastPathComponent, !name.hasPrefix("."), data.count <= PhotoLimit.bytes, PhotoInfo(data) != nil else { return }
        do { try await disk.writePhoto(data, name: name, note: note.id) } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Saving

    private func touch(text: Bool) {
        if text { textDirty = true }
        noteDirty = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await flush()
        }
    }

    func flush() async {
        saveTask?.cancel()
        guard noteDirty else { return }
        let savesText = textDirty, document = editor.document
        (textDirty, noteDirty) = (false, false)
        note.modifiedAt = Date()
        note.editedAt = note.modifiedAt
        if savesText {
            do {
                // Before the note, whose new date tells other devices to look here.
                editor.merge(try await disk.save(document, for: note.id))
            } catch {
                (textDirty, noteDirty) = (true, true)
                errorMessage = "Your latest changes aren’t saved yet. \(error.localizedDescription)"
                return
            }
        }
        library.save(note)
        library.setWords(document.plainText, for: note)
    }

    func close() async {
        library.onExternalChange = nil
        editor.endEditing()
        await flush()
    }

    /// Saves without closing, when the app goes to the background.
    func suspend() {
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await flush()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Merging needs no care about what's unsaved here: each block says which changes it has seen.
    func reloadFromDisk() async {
        if let document = try? await disk.document(note.id) { editor.merge(document) }
        if !noteDirty, let latest = await disk.note(note.id), latest.modifiedAt > note.modifiedAt { note = latest }
    }

    // MARK: Exporting

    /// The document with its title on top, unless it already starts with it.
    var printed: BlockDocument {
        let blocks = editor.document.blocks
        guard note.title != Note.untitledDocument, blocks.first?.text.plain.trimmingCharacters(in: .whitespaces) != note.title else { return BlockDocument(blocks) }
        return BlockDocument([Block(.heading1, RichText(note.title))] + blocks)
    }

    func exportPDF() throws -> URL {
        let url = Exporter.file(note.title, "pdf"), page = BlockRenderer.a4
        try BlockRenderer(printed, width: page.width - 112, image: editor.image).pdf(title: note.title, page: page).write(to: url)
        return url
    }

    /// One file, or a zipped folder when there are photos to go with it.
    func exportMarkdown() async throws -> URL {
        let blocks = printed.blocks, sources = Set(blocks.compactMap(\.source))
        let photos = sources.map(editor.image).compactMap(\.self).filter { FileManager.default.fileExists(atPath: $0.path) }
        let text = Markdown.write(blocks) { "photos/\(($0 as NSString).lastPathComponent)" }
        let file = Exporter.file(note.title, "md")
        guard !photos.isEmpty else {
            try Data(text.utf8).write(to: file)
            return file
        }
        return try await Task.detached {
            let files = FileManager.default
            let holder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let folder = holder.appending(path: file.deletingPathExtension().lastPathComponent, directoryHint: .isDirectory)
            defer { try? files.removeItem(at: holder) }
            try files.createDirectory(at: folder.appending(path: "photos"), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appending(path: file.lastPathComponent))
            for photo in photos { try LibraryDisk.read(photo).write(to: folder.appending(path: "photos/\(photo.lastPathComponent)")) }
            let zip = file.deletingPathExtension().appendingPathExtension("zip")
            var result: Result<Void, Error> = .failure(CocoaError(.fileWriteUnknown)), failure: NSError?
            // The system zips a folder that's read for uploading.
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { zipped in
                result = Result {
                    try? files.removeItem(at: zip)
                    try files.copyItem(at: zipped, to: zip)
                }
            }
            if let failure { throw failure }
            try result.get()
            return zip
        }.value
    }
}
