import FormeModel
import Foundation
import Observation
import PDFKit

enum LibraryError: LocalizedError {
    case notAPDF, lockedPDF, photoTooLarge(Int), notAPhoto, notText, textTooLarge(Int), missingNote, missingFile, notAFile, noRoom(Int), trashedNote(String), folderUnavailable, ownFolder, unreadableDocument, unreadableDatabase, missingDatabase

    var errorDescription: String? {
        switch self {
        case .notAPDF: "That file isn’t a PDF Saccade can read."
        case .lockedPDF: "That PDF is password-protected. Remove the password in Preview or Files, then import it again."
        case .photoTooLarge(let bytes):
            "That photo is \(bytes.formatted(.byteCount(style: .file))). Photos need to be under \(PhotoLimit.bytes.formatted(.byteCount(style: .file)))."
        case .notText: "That file isn’t text Saccade can read."
        case .textTooLarge(let bytes): "That file is \(bytes.formatted(.byteCount(style: .file))). Text files need to be under \(MarkdownImport.bytes.formatted(.byteCount(style: .file)))."
        case .missingNote: "That note isn’t in this library. It may have been deleted, or still be on its way from another device."
        case .missingFile: "A picture, drawing or file in it isn’t on this device yet. Try again once it has arrived."
        case .notAFile: "Folders can’t be added. Compress it first, and add the file that makes."
        case .noRoom(let bytes): "It’s \(bytes.formatted(.byteCount(style: .file))), and there isn’t enough room on this device for a copy."
        case .trashedNote(let title): "“\(title)” is in Recently deleted. Put it back to open it."
        case .notAPhoto: "That file isn’t a photo Saccade can read."
        case .folderUnavailable: "Saccade can’t open that folder. Choose it again, or pick a different one."
        case .missingDatabase: "This database isn’t in your library. It may have been deleted, or still be on its way from another device."
        case .unreadableDatabase: "This database can’t be changed. It may have been changed by a newer version of Saccade, or still be downloading. Nothing in it has been lost."
        case .unreadableDocument: "This document can’t be opened. It may have been changed by a newer version of Saccade, or still be downloading. Nothing in it has been lost."
        case .ownFolder: "That folder is only on this device, so it can’t sync. Choose iCloud Drive in the folder list instead."
        }
    }
}

enum PhotoLimit {
    /// Largest photo that can be added to a page.
    static let bytes = 10_000_000
}

@MainActor @Observable
final class Library {
    private(set) var notes: [Note] = [] { didSet { shelve() } }
    private var shelves = Shelves()
    private(set) var readings: [UUID: ReadingState] = [:]
    /// Where PDFs were last open at, on any device.
    private(set) var places: [UUID: LastSeen] = [:]
    /// What each note says, as far as it's typed.
    private(set) var words: [UUID: String] = [:]
    @ObservationIgnored private var searchable: [UUID: SearchText] = [:]
    @ObservationIgnored private var pageTask: Task<Void, Never>?
    /// The emoji of each document that has been read, or that it has none.
    private var icons: [UUID: String?] = [:]
    /// The notes and databases each document's words link to, and why.
    private var links: [UUID: [UUID: Set<LinkReason>]] = [:]
    /// Links made in the graph. Includes removed ones.
    private var handLinks: [Ends: HandLink] = [:]
    /// Every document has been read once, or tried, so what's linked is known.
    private(set) var hasReadLinks = false
    /// What was last on screen on this device, read from the defaults once.
    @ObservationIgnored private var seenHere: [UUID: LastSeen?] = [:]
    @ObservationIgnored private var wordsAsOf: [UUID: Date] = [:]
    /// The synced blocks in documents that have been read, and which each has.
    @ObservationIgnored private(set) var synced: SyncedBlocks
    private var syncedIn: [UUID: Set<UUID>] = [:]
    private(set) var databases: Databases
    /// The databases each document shows.
    private var databasesIn: [UUID: Set<UUID>] = [:]
    /// Includes deleted folders; `tree` has only the ones to show.
    private var folders: [UUID: Folder] = [:] {
        didSet {
            guard folders != oldValue else { return }
            tree = FolderTree(Array(folders.values))
            shelve()
        }
    }
    private(set) var tree = FolderTree()
    private(set) var loaded = false
    private(set) var disk: LibraryDisk
    private(set) var usesChosenFolder = false
    var errorMessage: String?

    /// Set by the open editor so folder changes reach it.
    @ObservationIgnored var onExternalChange: (() -> Void)?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var watching = false

    /// Where notes live until a sync folder is chosen.
    @ObservationIgnored private let localRoot: URL
    @ObservationIgnored private let defaults: UserDefaults
    /// Tells this device's changes to a document from another's.
    @ObservationIgnored let device: String
    var paper: PaperDefaults { didSet { defaults.set(try? JSONEncoder().encode(paper), forKey: "paperDefaults") } }
    /// The colour of paper that new notebooks and whiteboards start with. Those there already keep their own.
    var paperTheme: NoteTheme { didSet { defaults.set(paperTheme.rawValue, forKey: "paperTheme") } }
    /// The font and so on that new documents start with. It's written into each one, so changing this later leaves them be.
    var pageStyle: PageStyle { didSet { defaults.set(try? JSONEncoder().encode(pageStyle.values), forKey: "pageStyle") } }
    @ObservationIgnored var appIsDark: () -> Bool = { false }
    private static let bookmarkKey = "libraryFolderBookmark"
    private static let includedKey = "includedVersions"

    init(localRoot: URL = .documentsDirectory.appending(path: "Saccade", directoryHint: .isDirectory), defaults: UserDefaults = .standard) {
        self.localRoot = localRoot
        self.defaults = defaults
        device = defaults.string(forKey: "deviceID") ?? String(UUID().uuidString.prefix(8))
        defaults.set(device, forKey: "deviceID")
        synced = SyncedBlocks(device: device)
        paper = defaults.data(forKey: "paperDefaults").flatMap { try? JSONDecoder().decode(PaperDefaults.self, from: $0) } ?? PaperDefaults()
        // Serif until something else has been chosen. Choosing the standard one saves that there's nothing set.
        var style = PageStyle()
        style.font = .serif
        pageStyle = defaults.data(forKey: "pageStyle").flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) }.map { PageStyle($0) } ?? style
        // Before there was a setting, it was whichever had been used last.
        paperTheme = defaults.string(forKey: "paperTheme").flatMap(NoteTheme.init) ?? (defaults.bool(forKey: "darkPaper") ? .dark : .light)
        let chosen = Self.resolveBookmark(in: defaults), disk = chosen.map { LibraryDisk(root: $0.folder) } ?? LibraryDisk(root: localRoot, isPrivate: true)
        self.disk = disk
        databases = Databases(disk)
        if let chosen {
            scopedURL = chosen.scope
            usesChosenFolder = true
        } else if defaults.data(forKey: Self.bookmarkKey) != nil {
            errorMessage = "Saccade can’t reach your sync folder, so it’s showing the notes stored on this device. Choose the folder again in Settings, under Sync."
        }
        reportDatabaseErrors()
    }

    /// The notes in each place, worked out once for each change and not each time a screen asks.
    private struct Shelves {
        var active: [Note] = [], trashed: [Note] = [], favourites: [Note] = [], unsorted: [Note] = []
        var folders: [UUID: [Note]] = [:]
    }

    private func shelve() {
        var new = Shelves()
        for note in notes where note.database == nil {
            guard note.deletedAt == nil else {
                new.trashed.append(note)
                continue
            }
            new.active.append(note)
            if note.favourite { new.favourites.append(note) }
            if let folder = tree[note.folder] { new.folders[folder.id, default: []].append(note) } else { new.unsorted.append(note) }
        }
        shelves = new
    }

    var active: [Note] { shelves.active }
    var trashed: [Note] { shelves.trashed }

    func notes(in place: Place) -> [Note] {
        switch place {
        case .all: active
        case .favourites: shelves.favourites
        case .unsorted: shelves.unsorted
        case .trash: trashed
        case .folder(let id): shelves.folders[id] ?? []
        case .database, .graph: []
        }
    }

    // MARK: Loading

    func startWatching() {
        guard !watching else { return }
        watching = true
        disk.presenter.onChange = { [weak self] in
            Task { @MainActor in self?.scheduleReload() }
        }
        NSFileCoordinator.addFilePresenter(disk.presenter)
        scheduleReload(after: .zero)
    }

    /// File presenters must not outlive the foreground on iOS, or they can block other apps.
    func stopWatching() {
        guard watching else { return }
        watching = false
        NSFileCoordinator.removeFilePresenter(disk.presenter)
    }

    private func scheduleReload(after delay: Duration = .milliseconds(600)) {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await reload()
            onExternalChange?()
        }
    }

    func reload() async {
        let disk = disk
        let before = Set(notes.map(\.id)), latest = await disk.folders()
        guard disk === self.disk, !Task.isCancelled else { return }
        var folders = folders
        for folder in latest where folder.modifiedAt >= folders[folder.id]?.modifiedAt ?? .distantPast { folders[folder.id] = folder }
        self.folders = folders
        let changed = await disk.links()
        // These aren't handed over a second time, so they're taken even if this has been cancelled.
        guard disk === self.disk else { return }
        for link in changed { take(link) }
        guard !Task.isCancelled else { return }
        let ids = await disk.noteIDs()
        var rest = ids[...]
        while !rest.isEmpty {
            // A batch at a time: all at once would wait for the slowest to arrive from iCloud, and one by one would redraw for each.
            let (batch, count) = await disk.read(rest)
            guard disk === self.disk, !Task.isCancelled else { return }
            rest = rest.dropFirst(count)
            take(batch)
        }
        // Any made here since the list was read aren't on it.
        let gone = before.subtracting(ids)
        if notes.contains(where: { gone.contains($0.id) }) { notes.removeAll { gone.contains($0.id) } }
        // Before the words, which only searching needs.
        loaded = true
        await databases.reload()
        guard disk === self.disk, !Task.isCancelled else { return }
        await readSynced(Set(synced.documents.keys))
        await readWords(from: disk)
        guard disk === self.disk, !Task.isCancelled else { return }
        if !hasReadLinks { hasReadLinks = true }
        // On its own, as a shelf of new textbooks takes a while and nothing else should wait for it.
        pageTask?.cancel()
        pageTask = Task { await readPages() }
    }

    /// Reads the words on the pages of notes that have changed since they were last read.
    func readPages() async {
        let disk = disk
        for note in notes where !note.kind.isText && wordsAsOf[note.id] != note.modifiedAt {
            let hasPDF = note.pages.contains { $0.pdfIndex != nil }, typed = await disk.typed(on: note)
            let work = Task.detached(priority: .utility) { () -> (String, SearchText)? in
                guard let printed = hasPDF ? disk.pdfText(note.id) : "" else { return nil }
                let text = [printed, typed].filter { !$0.isEmpty }.joined(separator: LibraryDisk.pageBreak)
                return (text, SearchText(text))
            }
            let read = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard disk === self.disk, !Task.isCancelled else { return }
            // One that has yet to arrive is tried again next time.
            guard let (text, ready) = read, notes.contains(where: { $0.id == note.id }) else { continue }
            if words[note.id] != text { (words[note.id], searchable[note.id]) = (text, ready) }
            wordsAsOf[note.id] = note.modifiedAt
        }
    }

    private func take(_ batch: [LibraryDisk.Stored]) {
        var notes = notes, readings = readings, places = places
        var positions = Dictionary(notes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        for stored in batch {
            let note = stored.note
            if let place = stored.place, place.date > places[note.id]?.date ?? .distantPast { places[note.id] = place }
            if let position = positions[note.id] {
                // A local edit may not have reached the disk yet; never step back to an older version.
                if notes[position].modifiedAt > note.modifiedAt { continue }
                notes[position] = note
            } else {
                positions[note.id] = notes.count
                notes.append(note)
            }
            if let reading = stored.reading { readings[note.id] = reading }
        }
        // Setting them, even to the same, redraws everything that shows them.
        if notes != self.notes { self.notes = notes }
        if readings != self.readings { self.readings = readings }
        if places != self.places { self.places = places }
    }

    /// Reads only the documents that have changed since they were last read.
    private func readWords(from disk: LibraryDisk) async {
        for note in notes where note.kind.isText && wordsAsOf[note.id] != note.modifiedAt {
            // One that has yet to arrive is tried again next time.
            guard let document = try? await disk.document(note.id) else { continue }
            guard disk === self.disk, !Task.isCancelled else { return }
            await readSynced(document.syncedIDs.filter { synced.document($0) == nil })
            guard disk === self.disk, !Task.isCancelled else { return }
            index(document, for: note)
        }
    }

    // MARK: Synced blocks

    /// Reads synced blocks that are new or have changed. Every document that shows one is then up to date.
    func readSynced(_ ids: Set<UUID>) async {
        guard !ids.isEmpty else { return }
        let disk = disk, synced = synced
        var changed: Set<UUID> = []
        for (id, file) in await disk.synced(ids) {
            let before = synced.document(id)
            if let file { synced.merge(id, file) } else { synced.isMissing(id) }
            if synced.document(id)?.blocks != before?.blocks { changed.insert(id) }
        }
        if disk === self.disk { await indexAgain(changed) }
    }

    /// Writes down those that have changed. The caller has the store and the disk that go together, as the library may have moved.
    func save(_ synced: SyncedBlocks, to disk: LibraryDisk) async throws {
        let ids = synced.unsaved
        for id in ids {
            guard let document = synced.document(id) else { continue }
            synced.saved(id, try await disk.save(document, synced: id))
        }
        if synced === self.synced { await indexAgain(ids) }
    }

    /// Documents that aren't open have their words from their own files, where a synced block's are only as new as the last save.
    private func indexAgain(_ ids: Set<UUID>) async {
        guard !ids.isEmpty else { return }
        let disk = disk
        for note in notes where syncedIn[note.id]?.isDisjoint(with: ids) == false {
            guard let document = try? await disk.document(note.id), disk === self.disk else { continue }
            index(document, for: note)
        }
    }

    /// The other notes a synced block is in, by name.
    func showing(synced id: UUID, besides note: UUID) -> [Note] {
        active.filter { $0.id != note && syncedIn[$0.id]?.contains(id) == true }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The notes that show a database, by name.
    func showing(database id: UUID) -> [Note] {
        active.filter { databasesIn[$0.id]?.contains(id) == true }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Whether a note's cover can change without the note changing, as it has a database on it.
    func showsDatabases(_ note: Note) -> Bool { databasesIn[note.id]?.isEmpty == false }

    /// The page of a database's item, if anything has been written on it.
    func page(of item: UUID) -> Note? { notes.first { $0.id == item && $0.database != nil } }

    private func reportDatabaseErrors() { databases.onError = { [weak self] in self?.errorMessage = $0 } }

    /// Notes what a document says and links to.
    func index(_ document: BlockDocument, for note: Note) {
        var document = document
        document.show { synced.document($0) }
        // The graph is drawn again when any of these are set, even to the same.
        if syncedIn[note.id] != document.syncedIDs { syncedIn[note.id] = document.syncedIDs }
        words[note.id] = document.plainText
        searchable[note.id] = SearchText(document.plainText)
        var found: [UUID: Set<LinkReason>] = [:]
        for link in document.noteLinks { found[link.note, default: []].insert(link.mark == nil ? .mention : .highlight) }
        for link in document.databaseLinks { found[link.database, default: []].insert(.mention) }
        if links[note.id] != found { links[note.id] = found }
        let shown = document.databaseIDs
        if databasesIn[note.id] ?? [] != shown { databasesIn[note.id] = shown }
        wordsAsOf[note.id] = note.modifiedAt
        // Setting it, even to the same, redraws every list of notes.
        if icons[note.id] != .some(document.settings.icon) { icons[note.id] = .some(document.settings.icon) }
    }

    /// A document's own emoji. What it says itself goes before what its note says, which an older version of the app forgets.
    func icon(of note: Note) -> String? {
        if let known = icons[note.id] { return known }
        return note.kind.isText ? note.icon : nil
    }

    /// The notes with a link to this one, by name.
    func linking(to id: UUID) -> [Note] {
        active.filter { $0.id != id && (links[$0.id]?[id] != nil || handLinks[Ends($0.id, id)].map { $0.isThere && $0.to == id } == true) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: The graph

    /// Everything that can be linked, and what is. It's worked out each time it's asked for.
    var graph: NoteGraph {
        let nodes = active.map { NoteGraph.Node(id: $0.id, title: $0.title, kind: .init($0.kind), folder: tree[$0.folder]?.id) }
            + databases.active.map { NoteGraph.Node(id: $0.id, title: $0.title, kind: .database) }
        var found: [NoteGraph.Link] = [], showing: [UUID: [UUID]] = [:]
        for note in notes where note.deletedAt == nil {
            // What's written on the page of a database's item counts as the database's.
            let from = note.database ?? note.id
            if let database = note.database, databases.item(note.id, in: database)?.isDeleted != false { continue }
            for (to, reasons) in links[note.id] ?? [:] { found += reasons.map { .init(from: from, to: to, reason: $0) } }
            found += (databasesIn[note.id] ?? []).map { .init(from: from, to: $0, reason: .shown) }
            for block in syncedIn[note.id] ?? [] { showing[block, default: []].append(from) }
        }
        for places in showing.values {
            for (index, one) in places.enumerated() { found += places[(index + 1)...].map { .init(from: one, to: $0, reason: .synced) } }
        }
        for database in databases.active {
            let fields = database.shown.filter { $0.kind == .note }.map(\.id)
            guard !fields.isEmpty else { continue }
            for item in databases.items(in: database.id).values where !item.isDeleted {
                found += fields.compactMap { item[$0]?.string.flatMap(UUID.init(uuidString:)) }.map { .init(from: database.id, to: $0, reason: .field) }
            }
        }
        found += handLinks.values.filter(\.isThere).map { .init(from: $0.from, to: $0.to, reason: .hand) }
        return NoteGraph(nodes, found)
    }

    /// Links two notes, or a note and a database, without changing what either says.
    func link(_ from: UUID, to: UUID) { if from != to { change(HandLink(from: from, to: to)) } }

    /// Takes back a link made by hand. Any in the words of a note are changed there.
    func unlink(_ a: UUID, _ b: UUID) {
        guard var link = handLinks[Ends(a, b)], link.isThere else { return }
        link.removed = true
        change(link)
    }

    private func change(_ new: HandLink) {
        var link = new
        // Another device's clock may be ahead, and what's done last has to win.
        link.modifiedAt = max(Date(), handLinks[link.ends]?.modifiedAt.addingTimeInterval(0.001) ?? .distantPast)
        handLinks[link.ends] = link
        let disk = disk
        Task {
            do {
                let latest = try await disk.save(link)
                if disk === self.disk { take(latest) }
            } catch { errorMessage = "Couldn’t save that link. \(error.localizedDescription)" }
        }
    }

    private func take(_ link: HandLink) {
        let latest = handLinks[link.ends].map { HandLink.later($0, link) } ?? link
        if handLinks[link.ends] != latest { handLinks[link.ends] = latest }
    }

    /// Notes with something in their title, or typed in them, that matches.
    func search(_ query: String) -> [Note] {
        let wanted = SearchText(query)
        return active.filter { $0.title.localizedStandardContains(query) || says($0.id, wanted) }
    }

    func says(_ note: UUID, _ wanted: SearchText) -> Bool {
        // Asked for so that lists of what's found are drawn again when it changes.
        words[note] != nil && searchable[note]?.contains(wanted) == true
    }

    private func store(_ note: Note) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            if notes[index] != note { notes[index] = note }
        } else {
            notes.append(note)
        }
    }

    // MARK: Creating

    /// Whether new notes start on black paper.
    var usesDarkPaper: Bool { paperTheme.isDark(appIsDark: appIsDark()) }

    func createNotebook(paper: Paper? = nil, in folder: UUID? = nil) async throws -> Note {
        let kind = paper ?? self.paper.notebook
        return try await add(Note(title: "Untitled notebook", kind: .notebook, folder: folder,
                                  pages: [.blank(kind, dark: usesDarkPaper, spacing: self.paper.spacing(kind))]))
    }

    func createDocument(in folder: UUID? = nil) async throws -> Note {
        try await createDocument(titled: Note.untitledDocument, in: folder)
    }

    func createDocument(titled title: String, _ blocks: [Block] = [], in folder: UUID?) async throws -> Note {
        let note = Note(title: title, kind: .document, folder: folder, pages: [])
        var document = BlockDocument()
        document.set(pageStyle, by: device)
        if !blocks.isEmpty { document.update(to: blocks, by: device) }
        if !blocks.isEmpty || !document.settings.isEmpty {
            // First, so there's never a note without what's in it.
            try await disk.save(document, for: note.id)
            index(document, for: note)
        }
        return try await add(note)
    }

    func createWhiteboard(in folder: UUID? = nil) async throws -> Note {
        try await add(Note(title: "Untitled whiteboard", kind: .whiteboard, folder: folder,
                           pages: [.blank(paper.whiteboard, size: Page.board, dark: usesDarkPaper, spacing: paper.spacing(paper.whiteboard))]))
    }

    func importPDF(_ url: URL, in folder: UUID? = nil) async throws -> Note {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        try await disk.importPDF(from: url, note: id)
        let pdfURL = disk.pdfURL(id)
        let pages = Result { try Self.pages(ofPDFAt: pdfURL) }
        guard case .success(let pages) = pages else {
            try? await disk.delete(id)
            _ = try pages.get()
            throw LibraryError.notAPDF
        }
        let title = url.deletingPathExtension().lastPathComponent
        return try await add(Note(id: id, title: title, kind: .pdf, folder: folder, pages: pages))
    }

    nonisolated static func pages(ofPDFAt url: URL) throws -> [Page] {
        guard let pdf = PDFDocument(url: url) else { throw LibraryError.notAPDF }
        guard !pdf.isLocked else { throw LibraryError.lockedPDF }
        guard pdf.pageCount > 0 else { throw LibraryError.notAPDF }
        return (0..<pdf.pageCount).compactMap { index in
            guard let page = pdf.page(at: index) else { return nil }
            let size = page.displaySize
            return Page(width: size.width, height: size.height, pdfIndex: index)
        }
    }

    private func add(_ note: Note) async throws -> Note {
        try await disk.save(note)
        store(note)
        return note
    }

    // MARK: Changing

    /// Shows it at once. The task is done when it's on disk, which matters when the app is about to be suspended.
    @discardableResult
    func save(_ note: Note) -> Task<Void, Never> {
        store(note)
        return Task {
            do { try await disk.save(note) } catch { errorMessage = "Couldn’t save “\(note.title)”. \(error.localizedDescription)" }
        }
    }

    /// Saves a document that isn't on screen.
    func write(_ document: BlockDocument, to note: Note) async throws {
        var note = notes.first { $0.id == note.id } ?? note
        // Before the note, whose new date tells other devices to look here.
        let saved = try await disk.save(document, for: note.id)
        note.modifiedAt = Date()
        (note.editedAt, note.icon) = (note.modifiedAt, saved.settings.icon)
        index(saved, for: note)
        await save(note).value
        // It may have been opened in the meantime.
        onExternalChange?()
    }

    /// What was last on screen in a note. For a PDF that may have been on another device.
    func lastSeen(_ id: UUID) -> LastSeen? {
        if seenHere[id] == nil { seenHere[id] = .some(defaults.data(forKey: "lastSeen.\(id.uuidString)").flatMap { try? JSONDecoder().decode(LastSeen.self, from: $0) }) }
        let here = seenHere[id] ?? nil
        return [here, places[id]].compactMap(\.self).max { $0.date < $1.date }
    }

    /// Only PDFs share theirs, for their progress. A notebook's isn't worth a sync.
    func setLastSeen(_ page: UUID, down: CGFloat, reading: UUID? = nil, in id: UUID) {
        let place = LastSeen(page: page, down: down, date: Date(), reading: reading)
        defaults.set(try? JSONEncoder().encode(place), forKey: "lastSeen.\(id.uuidString)")
        seenHere[id] = place
        guard notes.first(where: { $0.id == id })?.kind == .pdf else { return }
        places[id] = place
        Task { try? await disk.save(place, for: id) }
    }

    /// How far through a PDF its reader is, by the page last on screen, however they were reading it.
    func progress(through note: Note) -> Double? {
        guard note.kind == .pdf, note.pages.count > 1 else { return nil }
        let seen = lastSeen(note.id), paced = readings[note.id]
        // Paced reading is only ahead when another device has an older version of the app, which doesn't say what it saw.
        let page = paced?.updatedAt ?? .distantPast > seen?.date ?? .distantPast ? paced?.pageID : seen?.reading ?? seen?.page
        guard let page, let index = note.pages.firstIndex(where: { $0.id == page }) else { return nil }
        return Double(index + 1) / Double(note.pages.count)
    }

    func setReading(_ reading: ReadingState, for id: UUID) {
        readings[id] = reading
        Task { try? await disk.save(reading, for: id) }
    }

    private func change(_ id: UUID, _ edit: (inout Note) -> Void) {
        guard var note = notes.first(where: { $0.id == id }) else { return }
        note.editedAt = note.lastEdited
        edit(&note)
        note.modifiedAt = Date()
        save(note)
    }

    func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(id) { $0.title = title }
    }

    func toggleFavourite(_ id: UUID) { change(id) { $0.favourite.toggle() } }
    /// Keeps the name of an item's page the same as the item's.
    func nameLike(_ item: DatabaseItem) {
        guard let page = page(of: item.id), page.title != item.title else { return }
        change(page.id) { $0.title = item.title }
    }

    /// Removes a database, or some of its items, for good, and the items' pages.
    func erase(database id: UUID, items: [UUID]? = nil) async {
        let gone = items ?? Array(databases.items(in: id).keys)
        databases.change(id, "Delete") { if let items { $0.erase(items) } else { $0.erase() } }
        for page in gone.compactMap(page) { await deleteForever(page.id) }
        if items == nil { forgetLinks(of: id) }
    }

    private func forgetLinks(of id: UUID) { for link in Array(handLinks.values) where link.ends.has(id) { unlink(link.from, link.to) } }

    func trash(_ id: UUID) { change(id) { $0.deletedAt = Date() } }
    func restore(_ id: UUID) { change(id) { $0.deletedAt = nil } }

    func move(_ ids: Set<UUID>, to folder: UUID?) {
        for note in notes where ids.contains(note.id) && note.folder != folder {
            change(note.id) {
                $0.folder = folder
                $0.filedAt = Date()
            }
        }
    }

    func deleteForever(_ id: UUID) async {
        do {
            try await disk.delete(id)
            notes.removeAll { $0.id == id }
            forgetLinks(of: id)
        } catch {
            errorMessage = "Couldn’t delete that note. \(error.localizedDescription)"
        }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(_ name: String, color: FolderColor = .blue, in parent: UUID?) -> Folder {
        let folder = Folder(name: name, color: color, parent: parent)
        save(folder)
        return folder
    }

    func changeFolder(_ id: UUID, _ edit: (inout Folder) -> Void) {
        guard let before = folders[id] else { return }
        var folder = before
        edit(&folder)
        guard folder != before else { return }
        folder.modifiedAt = Date()
        save(folder)
    }

    /// A folder can go anywhere except inside itself.
    func canMove(folder id: UUID, to parent: UUID?) -> Bool { parent.map { !tree.family(of: id).contains($0) } ?? true }

    func moveFolder(_ id: UUID, to parent: UUID?) {
        if canMove(folder: id, to: parent) { changeFolder(id) { $0.parent = parent } }
    }

    /// Deletes a folder and the folders in it. The notes inside either go to Recently deleted or move up a level.
    func deleteFolder(_ id: UUID, keepingNotes: Bool) {
        let family = tree.family(of: id), parent = tree.path(to: id).dropLast().last?.id
        let inside = notes.filter { $0.folder.map(family.contains) == true }
        if keepingNotes {
            move(Set(inside.map(\.id)), to: parent)
        } else {
            for note in inside where note.deletedAt == nil { trash(note.id) }
        }
        for id in family { changeFolder(id) { $0.deletedAt = Date() } }
    }

    private func save(_ folder: Folder) {
        folders[folder.id] = folder
        Task {
            do { try await disk.save(folder) } catch { errorMessage = "Couldn’t save the folder “\(folder.name)”. \(error.localizedDescription)" }
        }
    }

    // MARK: Sync folder

    /// Every device that picks the same place ends up in the same `Saccade` folder, wherever in it the user tapped.
    nonisolated static func libraryFolder(in picked: URL) -> URL {
        picked.lastPathComponent == "Saccade" ? picked : picked.appending(path: "Saccade", directoryHint: .isDirectory)
    }

    /// The folder as people know it, such as “iCloud Drive › Saccade”, without the system path around it.
    var folderName: String {
        let parts = disk.root.pathComponents
        let iCloud = parts.firstIndex(of: "com~apple~CloudDocs").map { ["iCloud Drive"] + parts[($0 + 1)...] }
        return (iCloud ?? Array(parts.suffix(2))).joined(separator: " › ")
    }

    /// Moves the library to a folder the user picked and copies this device's notes into it.
    func useFolder(_ picked: URL) async {
        // The system picker opens here, one tap away from a "sync folder" that never leaves the device.
        let own = localRoot.resolvingSymlinksInPath().path, chosen = Self.libraryFolder(in: picked).resolvingSymlinksInPath().path
        guard chosen != own, !chosen.hasPrefix(own + "/") else {
            errorMessage = LibraryError.ownFolder.localizedDescription
            return
        }
        let scoped = picked.startAccessingSecurityScopedResource()
        do {
            let bookmark = try picked.bookmarkData(options: Self.bookmarkCreation)
            let next = LibraryDisk(root: Self.libraryFolder(in: picked))
            try FileManager.default.createDirectory(at: next.root, withIntermediateDirectories: true)
            await databases.flush()
            try await carryNotes(to: next)
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            switchTo(next, scope: scoped ? picked : nil, chosen: true)
        } catch {
            if scoped { picked.stopAccessingSecurityScopedResource() }
            errorMessage = LibraryError.folderUnavailable.localizedDescription
        }
    }

    func useThisDevice() async {
        let local = LibraryDisk(root: localRoot, isPrivate: true)
        do {
            try FileManager.default.createDirectory(at: local.root, withIntermediateDirectories: true)
            await databases.flush()
            try await carryNotes(to: local)
            defaults.removeObject(forKey: Self.bookmarkKey)
            switchTo(local, scope: nil, chosen: false)
        } catch {
            errorMessage = "Couldn’t copy your notes to this device. \(error.localizedDescription)"
        }
    }

    private func carryNotes(to next: LibraryDisk) async throws {
        let known = defaults.data(forKey: Self.includedKey).flatMap { try? LibraryDisk.decoder.decode(IncludedVersions.self, from: $0) }
        let result = try await next.absorb(disk, included: known ?? [:])
        defaults.set(try LibraryDisk.encoder.encode(result.included), forKey: Self.includedKey)
        if result.unreadable > 0 {
            errorMessage = "\(result.unreadable) of your notes couldn’t be read, so they weren’t copied. They’re still in the old location. If they’re in iCloud, check your connection."
        }
    }

    private func switchTo(_ next: LibraryDisk, scope: URL?, chosen: Bool) {
        stopWatching()
        if scopedURL != scope { scopedURL?.stopAccessingSecurityScopedResource() }
        scopedURL = scope
        disk = next
        usesChosenFolder = chosen
        notes = []
        folders = [:]
        readings = [:]
        places = [:]
        pageTask?.cancel()
        (words, searchable, links, wordsAsOf, syncedIn, icons) = ([:], [:], [:], [:], [:], [:])
        (databasesIn, handLinks, hasReadLinks) = ([:], [:], false)
        synced = SyncedBlocks(device: device)
        databases = Databases(next)
        reportDatabaseErrors()
        loaded = false
        startWatching()
    }

    #if targetEnvironment(macCatalyst)
    private static let bookmarkCreation: URL.BookmarkCreationOptions = .withSecurityScope
    private static let bookmarkResolution: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
    private static let bookmarkCreation: URL.BookmarkCreationOptions = []
    private static let bookmarkResolution: URL.BookmarkResolutionOptions = []
    #endif

    private static func resolveBookmark(in defaults: UserDefaults) -> (folder: URL, scope: URL?)? {
        guard let data = defaults.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: bookmarkResolution, bookmarkDataIsStale: &stale)
        else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? url.bookmarkData(options: bookmarkCreation) {
            defaults.set(fresh, forKey: bookmarkKey)
        }
        return (libraryFolder(in: url), scoped ? url : nil)
    }
}
