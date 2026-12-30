import Forme
import Observation
import PencilKit
import SwiftUI

/// An open document: the editor's words, written back as they change.
@MainActor @Observable
final class TextNote {
    private(set) var note: Note
    var errorMessage: String?
    @ObservationIgnored let editor: BlockEditor
    @ObservationIgnored let drawings: Drawings
    @ObservationIgnored let disk: LibraryDisk
    @ObservationIgnored let library: Library
    @ObservationIgnored private let synced: SyncedBlocks
    /// The names that files got when their blocks went into a synced block, in case undo brings the old ones back.
    @ObservationIgnored private var shared: [String: String] = [:]
    /// Choosing a note to link to.
    var isLinking = false
    /// The blocks to move, while choosing a document to move them to.
    var moving: [UUID]?
    var showsOutline = false
    /// Choosing a database to put in.
    var addsDatabase = false
    /// The item this is the page of, if it's one.
    @ObservationIgnored private(set) var item: DatabasePlace?
    @ObservationIgnored private var fields: UIViewController?
    @ObservationIgnored let databases: DocumentDatabases
    var photoSource: PhotoSource?
    /// Choosing a photo to go in another's place. Apart from the one above, so that giving up on it leaves nothing behind for the next photo added.
    var replacementSource: PhotoSource?
    @ObservationIgnored private var replaced: UUID?
    /// What's being copied into the document, if it's taking a while.
    var adding: String?
    /// Looks pages up for bookmarks.
    @ObservationIgnored var fetcher: any LinkFetching = WebLinkFetcher()
    /// Asks whether a very large file should be added.
    @ObservationIgnored var confirmsLarge: (_ name: String, _ bytes: Int) async -> Bool = { _, _ in false }
    /// Choosing a picture for the cover.
    var coverSource: PhotoSource?
    /// The template button being changed, and choosing a photo to go in it.
    var template: TemplateDraft?
    var templatePhotoSource: PhotoSource?
    private(set) var isExporting = false
    /// While changes are being written, for the header to say so.
    private(set) var isSaving = false
    /// What the document has to ask, on its screen.
    @ObservationIgnored let prompts = DocumentPrompts()
    @ObservationIgnored private var textDirty = false
    @ObservationIgnored private var noteDirty = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    static func open(_ note: Note, in library: Library) async throws -> TextNote {
        let disk = library.disk, document = try await disk.document(note.id) ?? BlockDocument()
        await library.readSynced(document.syncedIDs)
        return TextNote(note, document, library)
    }

    private init(_ note: Note, _ document: BlockDocument, _ library: Library) {
        self.note = note
        self.library = library
        disk = library.disk
        synced = library.synced
        var theme = BlockTheme.app
        theme.size = AppState.shared.preferences.documentSize.rawValue
        let disk = disk, id = note.id, drawings = Drawings(disk, note: id)
        self.drawings = drawings
        databases = DocumentDatabases(library)
        editor = BlockEditor(document, device: library.device, theme: theme, embeds: [Drawings.kind: DrawingEmbed(drawings: drawings), .database: DatabaseEmbed(databases: databases)], synced: synced)
        databases.editor = editor
        // One that was pasted, and isn't in any document that has been read.
        synced.onNeeds = { [weak library] id in Task { await library?.readSynced([id]) } }
        editor.syncedActions = { [weak library] synced in
            library?.showing(synced: synced, besides: id).map { note in
                UIAction(title: note.title, image: UIImage.kit(note.kind.symbol)) { _ in AppState.shared.actions.follow(NoteLink(note: note.id)) }
            } ?? []
        }
        drawings.editor = editor
        editor.floatsContents = AppState.shared.preferences.floatingContents
        drawings.onChange = { [weak self] in self?.touch(text: false) }
        editor.image = { disk.blockURL(id, $0) }
        editor.linkSchemes.insert(NoteLink.scheme)
        editor.onOpenLink = { url in
            if let link = NoteLink(url.absoluteString) { AppState.shared.actions.follow(link) } else { UIApplication.shared.open(url) }
        }
        // Which sections are folded is a matter of this screen, and not worth a sync.
        let foldedKey = "folded.\(id.uuidString)"
        editor.folded = Set((UserDefaults.standard.stringArray(forKey: foldedKey) ?? []).compactMap(UUID.init(uuidString:)))
        editor.onFold = { [weak editor] in
            let folded = editor?.folded.map(\.uuidString) ?? []
            if folded.isEmpty { UserDefaults.standard.removeObject(forKey: foldedKey) } else { UserDefaults.standard.set(folded, forKey: foldedKey) }
        }
        // Nor is which tab is open.
        let tabsKey = "tabs.\(id.uuidString)"
        for (tabs, open) in UserDefaults.standard.dictionary(forKey: tabsKey) as? [String: String] ?? [:] { if let tabs = UUID(uuidString: tabs) { editor.openTabs[tabs] = open } }
        editor.onOpenTab = { [weak editor, weak drawings] in
            drawings?.activate(nil)
            guard let editor else { return }
            let open = editor.openTabs.filter { editor.block($0.key) != nil }.map { ($0.key.uuidString, $0.value) }
            if open.isEmpty { UserDefaults.standard.removeObject(forKey: tabsKey) } else { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: open), forKey: tabsKey) }
        }
        let link = BlockInsert("Link to note", symbol: "link", aliases: ["page", "reference", "backlink"], typed: "[[") { [weak self] _ in self?.isLinking = true }
        editor.inserts = [link, BlockInsert("Drawing", symbol: "scribble", aliases: ["handwriting", "ink", "sketch", "pencil", "whiteboard"]) { [weak drawings] _ in drawings?.insert() },
                          BlockInsert("Database", symbol: "cylinder.split.1x2", aliases: ["table", "board", "kanban", "list", "calendar", "tracker", "tasks"]) { [weak self] _ in self?.addsDatabase = true }]
        editor.blockActions = blockActions
        editor.onChange = { [weak self] in
            self?.touch(text: true)
            self?.drawings.documentChanged()
        }
        editor.onReplaceImage = { [weak self] id in
            self?.replaced = id
            self?.replacementSource = .library
        }
        editor.onImageData = { [weak self] data in Task { await self?.addPhoto(data) } }
        editor.onImageFile = { [weak self] source, data in Task { await self?.keep(data, as: source) } }
        setUpMedia()
        confirmsLarge = { [weak prompts = self.prompts] name, bytes in await prompts?.askAboutLarge(name, bytes) ?? false }
        offerHeader()
        if let database = note.database { showFields(of: database) }
    }

    /// Takes in changes from other devices, until it's closed.
    func listen() { library.onExternalChange = { [weak self] in Task { await self?.reloadFromDisk() } } }

    func rename(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != note.title else { return }
        note.title = title
        if let item, let field = item.database?[Field.name] { return item.set(.string(title), field, of: note.id) }
        touch(text: false)
    }

    /// The library moved or starred it. This has a copy of its own, which would put it back when it's next saved.
    func file(like other: Note) {
        note.file(like: other)
        library.save(note)
    }

    func undo() {
        drawings.finish()
        editor.run(.undo)
    }

    func redo() {
        drawings.finish()
        editor.run(.redo)
    }

    // MARK: Databases

    func add(database id: UUID) {
        editor.insert([.database(id, shown: nil)])
    }

    /// Makes the database as well as putting it in, and stays here.
    func add(newDatabase name: String) {
        let id = UUID()
        library.databases.create(name, id: id)
        add(database: id)
    }

    /// The item's own fields above the words, as this is its page.
    private func showFields(of database: UUID) {
        let id = note.id, place = DatabasePlace(database, in: library, isInline: true)
        item = place
        place.recordUndo = { [weak self] name, undo, redo in self?.editor.recordUndo(name, undo: undo, redo: redo) }
        let host = UIHostingController(rootView: FieldRows(place: place, id: id).modifier(DatabaseSheets(place: place)).tint(Theme.ink))
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        fields = host
        editor.headerView = (HeldView(host), { width in host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up) })
        library.databases.watch(id) { [weak self] changed in
            guard changed == database else { return }
            // Its name is the page's too, wherever it was changed.
            DispatchQueue.main.async { self?.follow(place) }
        }
    }

    private func follow(_ place: DatabasePlace) {
        editor.headerViewChanged()
        guard let item = place.item(note.id), item.title != note.title else { return }
        note.title = item.title
    }

    private func stopFollowingItem() { if item != nil { library.databases.stopWatching(note.id) } }

    // MARK: Links

    func link(to note: Note) { editor.insertLink(NoteLink(note: note.id).address, title: note.title) }

    /// Makes the document as well as the link, and stays here.
    func link(toNew title: String) {
        Task {
            do { link(to: try await library.createDocument(titled: title, in: note.folder)) } catch { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Photos

    func addPhoto(_ data: Data) async {
        do {
            let photo = try await disk.addPhoto(data, note: note.id)
            // Onto the drawing, if there's one being drawn on.
            if let canvas = drawings.canvas { canvas.insertPhoto(named: photo.name, size: photo.size) } else { editor.insertImage(photo.name, size: photo.size) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The old photo's file stays, in case this is undone.
    func replacePhoto(_ data: Data) async {
        guard let id = replaced else { return }
        do {
            let photo = try await disk.addPhoto(data, note: note.id)
            editor.replaceImage(id, with: photo.name, size: photo.size)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A photo, drawing or other file that came with blocks pasted from another document.
    private func keep(_ data: Data, as name: String) async {
        if let file = Drawings.file(name) { return drawings.keep(data, as: file) }
        guard name == (name as NSString).lastPathComponent, !name.hasPrefix("."), data.count <= PhotoLimit.bytes, PhotoInfo(data) != nil || Self.isStoredName(name),
              !LibraryDisk.isThere(disk.blockURL(note.id, name)) else { return }
        do {
            try await disk.writePhoto(data, name: name, note: note.id)
            editor.media.filesChanged()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Takes on what something other than this screen has done to the document.
    func take(_ document: BlockDocument) {
        editor.merge(document)
        touch(text: true)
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
        guard noteDirty else {
            // One whose file had gone, or that an older version of the app changed. The document has the words too, so it can wait.
            if !synced.unsaved.isEmpty { try? await library.save(synced, to: disk) }
            return
        }
        await shareFiles()
        // Saved already, while the files were being copied.
        guard noteDirty else { return }
        isSaving = true
        defer { isSaving = false }
        let savesText = textDirty, document = editor.document
        (textDirty, noteDirty) = (false, false)
        note.modifiedAt = Date()
        note.editedAt = note.modifiedAt
        note.icon = document.settings.icon
        do {
            try await drawings.save()
        } catch {
            (textDirty, noteDirty) = (savesText || textDirty, true)
            errorMessage = "Your latest changes aren’t saved yet. \(error.localizedDescription)"
            return
        }
        var failure: Error?
        // First, but the document has a copy of what's in them, so it's worth saving either way.
        do { try await library.save(synced, to: disk) } catch { failure = error }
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
        library.index(document, for: note)
        await library.save(note).value
        if let failure {
            (textDirty, noteDirty) = (true, true)
            errorMessage = "Your latest changes to a synced block aren’t saved yet. \(failure.localizedDescription)"
        }
    }

    /// Files in synced blocks are kept with those, for the other documents that show them. One that hasn't arrived here is left
    /// as it is, as waiting for it would hold up saving the words, and tried again next time.
    func shareFiles() async {
        let inside = editor.document.blocks.filter { !$0.files.isEmpty && editor.syncedID(holding: $0.id) != nil }
        guard !inside.isEmpty else { return }
        do { try await drawings.save() } catch { return }
        for block in inside {
            for file in Set(block.files) where shared[file] == nil {
                switch disk.state(of: file, note: note.id) {
                case .ready:
                    guard let name = try? await disk.share(file, from: note.id) else { continue }
                    (shared[file], shared[name]) = (name, name)
                    drawings.renamed(file, to: name)
                case .away: disk.download(file, note: note.id)
                default: continue
                }
            }
            // Only ink gets another name. A template button can have some too.
            let names = shared.filter { $0.key != $0.value }
            guard let now = editor.block(block.id), now.files.contains(where: { names[$0] != nil }) else { continue }
            editor.change(block.id, undoable: false) { $0.props = $0.props.mapValues { $0.renaming(names) } }
        }
    }

    func close() async {
        library.onExternalChange = nil
        databases.stop()
        stopFollowingItem()
        editor.media.stop()
        editor.endEditing()
        await flush()
        await library.databases.flush()
    }

    /// Saves without closing, when the app goes to the background.
    func suspend() {
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await flush()
            await library.databases.flush()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Merging needs no care about what's unsaved here: each block says which changes it has seen.
    func reloadFromDisk() async {
        let document = try? await disk.document(note.id)
        await library.readSynced(editor.document.syncedIDs.union(document?.syncedIDs ?? []))
        if let document { editor.merge(document) }
        editor.media.filesChanged()
        await drawings.reload()
        if !noteDirty, let latest = await disk.note(note.id), latest.modifiedAt > note.modifiedAt { note = latest }
    }

    // MARK: Exporting

    func share(_ make: @escaping (TextNote) async throws -> URL) {
        editor.endEditing()
        isExporting = true
        Task {
            do { Exporter.present(try await make(self)) } catch { errorMessage = "The document couldn’t be exported. \(error.localizedDescription)" }
            isExporting = false
        }
    }

    /// The document with its title on top, unless it already starts with it.
    var printed: BlockDocument {
        let document = editor.document, blocks = document.blocks
        guard note.title != Note.untitledDocument, blocks.first?.text.plain.trimmingCharacters(in: .whitespaces) != note.title else { return BlockDocument(blocks, settings: document.settings) }
        var title = Block(.heading1, RichText(note.title))
        title.isTitle = true
        return BlockDocument([title] + blocks, settings: document.settings)
    }

    func exportPDF() async throws -> URL {
        // Drawings are read from their files.
        try await drawings.save()
        let url = Exporter.file(note.title, "pdf"), page = BlockRenderer.a4
        try BlockRenderer(printed, width: page.width - 112, theme: .printed, embeds: [Drawings.kind: DrawingEmbed(drawings: nil), .database: PrintedDatabase(library: library)], image: editor.image).pdf(title: note.title, page: page).write(to: url)
        return url
    }

    /// One file, or a zipped folder when there are photos or other files to go with it.
    func exportMarkdown() async throws -> URL {
        try await drawings.save()
        // Nothing else reads ink, so drawings go as pictures.
        var pictures: [String: Data] = [:]
        let (whole, places) = exported(printed.blocks)
        let blocks = whole.flatMap { $0.kind == .database ? PrintedDatabase(library: library).blocks($0) : [$0] }.map { block in
            guard block.kind == Drawings.kind, let source = block.source, let file = Drawings.file(source), let data = try? Data(contentsOf: disk.blockURL(note.id, source)),
                  let ink = try? PKDrawing(data: data), let picture = DrawingEmbed.png(block, ink, photo: { disk.blockURL(note.id, $0) }) else { return block }
            let name = "\(file.uuidString).png"
            pictures[name] = picture
            var image = Block.image(name, width: DrawingEmbed.width, height: DrawingEmbed.height(block))
            // In the same column.
            image.place = block.place
            return image
        }
        let sources = Set(blocks.filter { $0.kind == .image }.compactMap(\.source))
        let photos = sources.map(editor.image).compactMap(\.self).filter { FileManager.default.fileExists(atPath: $0.path) }
        let attached = places.map { (from: disk.blockURL(note.id, $0.key), to: $0.value) }
        let text = Markdown.write(blocks) { places[$0] ?? "photos/\(($0 as NSString).lastPathComponent)" }
        let file = Exporter.file(note.title, "md")
        guard !photos.isEmpty || !pictures.isEmpty || !attached.isEmpty else {
            try Data(text.utf8).write(to: file)
            return file
        }
        return try await Task.detached { [pictures] in
            let files = FileManager.default
            let holder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let folder = holder.appending(path: file.deletingPathExtension().lastPathComponent, directoryHint: .isDirectory)
            defer { try? files.removeItem(at: holder) }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if !photos.isEmpty || !pictures.isEmpty { try files.createDirectory(at: folder.appending(path: "photos"), withIntermediateDirectories: true) }
            try Data(text.utf8).write(to: folder.appending(path: file.lastPathComponent))
            for photo in photos { try LibraryDisk.read(photo).write(to: folder.appending(path: "photos/\(photo.lastPathComponent)")) }
            for (from, to) in attached { try LibraryDisk.copy(from, to: folder.appending(path: to)) }
            for (name, picture) in pictures { try picture.write(to: folder.appending(path: "photos/\(name)")) }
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
