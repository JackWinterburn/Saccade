import FormeModel
import Foundation
import PencilKit

/// Reads and writes a library folder.
///
/// Layout, one folder per note:
///
///     <note id>/note.json            title, kind, page list
///     <note id>/document.json        what a document says, block by block
///     <note id>/source.pdf           the imported PDF, never modified
///     <note id>/reading.json         where paced reading stopped
///     <note id>/place.json           the page last on screen, for PDFs
///     <note id>/pages/<page id>.json photos, text boxes, highlights
///     <note id>/ink/<page id>.ink    PencilKit drawing, on a page or in a document
///     <note id>/photos/<file>        photos, and any other file in a document
///     folders/<folder id>.json       name, colour and parent of one folder
///     synced/<id>.json               a synced block, which any number of documents show
///     synced/ink/<id>.ink            a drawing in one
///     synced/photos/<file>           a picture or any other file in one
///     links/<id>_<id>.json           a link between two notes that was made in the graph
///     databases/<id>/database.json   a database: its name, its fields and how it's shown
///     databases/<id>/items/<id>.json one of its items. What's written on the item's page is a note with the same id
///
/// Notes don't move on disk when they change folder; `note.json` says which one they're in. Each page and each folder is its own file, so edits to different ones on different devices never collide. All access is
/// coordinated, which is what makes the folder safe inside iCloud Drive.
actor LibraryDisk {
    nonisolated let root: URL
    nonisolated let presenter: LibraryPresenter
    private let queue = DispatchSerialQueue(label: "saccade.library-disk")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var known: [UUID: (stamp: Stamp, stored: Stored)] = [:]
    private var syncedAsOf: [UUID: Stamp] = [:]
    /// The files of databases, and of links made by hand, by path.
    var databasesAsOf: [String: Stamp] = [:]

    /// Whether only this app ever touches the folder. Then nothing has to be waited for before reading, as it does with iCloud.
    let isPrivate: Bool

    init(root: URL, isPrivate: Bool = false) {
        self.root = root
        self.isPrivate = isPrivate
        presenter = LibraryPresenter(root: root)
    }

    nonisolated func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    nonisolated func pdfURL(_ id: UUID) -> URL { folder(id).appending(path: "source.pdf") }
    nonisolated func photoURL(_ id: UUID, _ name: String) -> URL { folder(id).appending(path: "photos/\(name)") }
    nonisolated func inkURL(_ id: UUID, _ page: UUID) -> URL { folder(id).appending(path: "ink/\(PageFile(page: page, kind: .ink).name)") }
    /// The file for a picture or a drawing in a document. Only ever one of the note's own, whatever a pasted block says.
    nonisolated func blockURL(_ id: UUID, _ source: String) -> URL {
        let shared = sharedURL(source)
        return Self.isThere(shared) ? shared : Drawings.file(source).map { inkURL(id, $0) } ?? photoURL(id, (source as NSString).lastPathComponent)
    }

    // MARK: Notes

    func noteIDs() -> [UUID] {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap(UUID.init(uuidString:))
    }

    /// What the library shows of a note.
    struct Stored: Sendable {
        var note: Note
        var reading: ReadingState?
        var place: LastSeen?
    }

    /// Tells whether files have changed without opening them.
    struct Stamp: Equatable {
        var dates: [Date?] = [], sizes: [Int?] = []
    }

    /// Reads notes from the front of a list until a moment has passed, and says how many it got through.
    func read(_ ids: ArraySlice<UUID>, for moment: Duration = .milliseconds(120)) -> (notes: [Stored], count: Int) {
        let start = ContinuousClock.now
        var result: [Stored] = [], count = 0
        for id in ids {
            count += 1
            if let stored = stored(id) { result.append(stored) }
            if ContinuousClock.now - start > moment { break }
        }
        return (result, count)
    }

    private func stored(_ id: UUID) -> Stored? {
        let stamp = stamp(id)
        if let stamp, let known = known[id], known.stamp == stamp { return known.stored }
        known[id] = nil
        guard let note = note(id) else { return nil }
        let stored = Stored(note: note, reading: reading(id), place: place(id))
        // Taken before reading, so a change that came meanwhile is noticed next time.
        if let stamp { known[id] = (stamp, stored) }
        return stored
    }

    /// Nil if there are two versions to bring together, which has to be done by reading them.
    private func stamp(_ id: UUID) -> Stamp? {
        var stamp = Stamp()
        for name in ["note.json", "reading.json", "place.json"] {
            let values = try? folder(id).appending(path: name).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemHasUnresolvedConflictsKey])
            if values?.ubiquitousItemHasUnresolvedConflicts == true { return nil }
            stamp.dates.append(values?.contentModificationDate)
            stamp.sizes.append(values?.fileSize)
        }
        return stamp
    }

    func note(_ id: UUID) -> Note? {
        let url = folder(id).appending(path: "note.json")
        resolveConflicts(at: url, merge: Merge.noteFile)
        return decode(Note.self, at: url)
    }

    func reading(_ id: UUID) -> ReadingState? {
        decode(ReadingState.self, at: folder(id).appending(path: "reading.json"))
    }

    func place(_ id: UUID) -> LastSeen? {
        decode(LastSeen.self, at: folder(id).appending(path: "place.json"))
    }

    func save(_ note: Note) throws {
        try write(Self.encoder.encode(note), to: folder(note.id).appending(path: "note.json"))
    }

    func save(_ reading: ReadingState, for id: UUID) throws {
        try write(Self.encoder.encode(reading), to: folder(id).appending(path: "reading.json"))
    }

    func save(_ place: LastSeen, for id: UUID) throws {
        try write(Self.encoder.encode(place), to: folder(id).appending(path: "place.json"))
    }

    func delete(_ id: UUID) throws {
        try keepShared(from: id)
        try? FileManager.default.removeItem(at: Self.keptWords(id))
        var failure: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: presenter)
            .coordinate(writingItemAt: folder(id), options: .forDeleting, error: &coordinationError) { url in
                do { try FileManager.default.removeItem(at: url) } catch { failure = error }
            }
        if let error = coordinationError ?? failure { throw error }
    }

    // MARK: Folders

    nonisolated private var foldersURL: URL { root.appending(path: "folders", directoryHint: .isDirectory) }
    nonisolated private func folderURL(_ id: UUID) -> URL { foldersURL.appending(path: "\(id.uuidString).json") }

    func folders() -> [Folder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: foldersURL.path)) ?? []
        return names.compactMap { UUID(uuidString: ($0 as NSString).deletingPathExtension) }.compactMap { id in
            resolveConflicts(at: folderURL(id), merge: Merge.folderFile)
            return decode(Folder.self, at: folderURL(id))
        }
    }

    func save(_ folder: Folder) throws {
        try write(Self.encoder.encode(folder), to: folderURL(folder.id))
    }

    // MARK: Page files

    func pageFiles(_ id: UUID) -> [PageFile: Data] {
        var result: [PageFile: Data] = [:]
        for kind in PageFile.Kind.allCases {
            let dir = folder(id).appending(path: kind.folder)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
                guard let page = UUID(uuidString: (name as NSString).deletingPathExtension) else { continue }
                let file = PageFile(page: page, kind: kind)
                let url = dir.appending(path: file.name)
                resolveConflicts(at: url) { Merge.pageFile($0, $1, kind: kind) }
                if let data = try? read(url) { result[file] = data }
            }
        }
        return result
    }

    /// One drawing, or nil if it hasn't arrived.
    func ink(_ page: UUID, note id: UUID) -> Data? {
        let url = blockURL(id, PageFile(page: page, kind: .ink).name)
        resolveConflicts(at: url) { Merge.pageFile($0, $1, kind: .ink) }
        return try? read(url)
    }

    func write(_ data: Data, page file: PageFile, note id: UUID) throws {
        try write(data, to: folder(id).appending(path: file.kind.folder).appending(path: file.name))
    }

    // MARK: Documents

    nonisolated private func documentURL(_ id: UUID) -> URL { folder(id).appending(path: "document.json") }

    /// Nil if there's nothing yet, which can be because it's still on its way from another device.
    func document(_ id: UUID) throws -> BlockDocument? {
        try blocks(at: documentURL(id))
    }

    private func blocks(at url: URL) throws -> BlockDocument? {
        resolveConflicts(at: url, merge: Merge.documentFile)
        guard let data = try? read(url) else {
            // Something is there, so it mustn't be mistaken for an empty document and written over.
            if FileManager.default.fileExists(atPath: url.path) { throw LibraryError.unreadableDocument }
            return nil
        }
        guard let document = try? Self.decoder.decode(BlockDocument.self, from: data), document.format <= BlockDocument.format else { throw LibraryError.unreadableDocument }
        return document
    }

    /// Takes in whatever another device has put there since, and returns the two together.
    @discardableResult
    func save(_ document: BlockDocument, for id: UUID) throws -> BlockDocument {
        let merged = try self.document(id).map { BlockDocument.merge(document, $0) } ?? document
        try write(Self.encoder.encode(merged), to: documentURL(id))
        return merged
    }

    /// Ink in a document, or in one of the synced blocks it shows.
    func writeInk(_ data: Data, _ file: UUID, note id: UUID) throws { try write(data, to: blockURL(id, PageFile(page: file, kind: .ink).name)) }

    // MARK: Synced blocks

    nonisolated private var syncedURL: URL { root.appending(path: "synced", directoryHint: .isDirectory) }
    nonisolated private func syncedURL(_ id: UUID) -> URL { syncedURL.appending(path: "\(id.uuidString).json") }
    /// Where a synced block's picture or drawing is. No single note has it, so none can take it along when it's deleted.
    nonisolated private func sharedURL(_ source: String) -> URL {
        syncedURL.appending(path: Drawings.file(source).map { "ink/\(PageFile(page: $0, kind: .ink).name)" } ?? "photos/\((source as NSString).lastPathComponent)")
    }

    nonisolated func isShared(_ source: String) -> Bool { Self.isThere(sharedURL(source)) }

    /// Synced blocks, leaving out those that haven't changed since they were last asked for. Nil for one that isn't there, which
    /// can be because it's still on its way.
    func synced(_ ids: Set<UUID>) -> [UUID: BlockDocument?] {
        var result: [UUID: BlockDocument?] = [:]
        for id in ids {
            let url = syncedURL(id), values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemHasUnresolvedConflictsKey])
            let stamp = Stamp(dates: [values?.contentModificationDate], sizes: [values?.fileSize])
            if values != nil, values?.ubiquitousItemHasUnresolvedConflicts != true, syncedAsOf[id] == stamp { continue }
            // One that can't be read is left alone, and saving over it is refused.
            guard let document = try? self.synced(id) else { continue }
            syncedAsOf[id] = document == nil ? nil : stamp
            result[id] = .some(document)
        }
        return result
    }

    private func synced(_ id: UUID) throws -> BlockDocument? { try blocks(at: syncedURL(id)) }

    /// As with a document, takes in what another device has put there, and returns the two together.
    func save(_ document: BlockDocument, synced id: UUID) throws -> BlockDocument {
        let merged = try synced(id).map { BlockDocument.merge(document, $0) } ?? document
        try write(Self.encoder.encode(merged), to: syncedURL(id))
        return merged
    }

    /// Puts a file where a synced block's belong, and gives the name it has there. The note keeps its own, as undo may bring back
    /// a block that shows it. Nil if there's no such file.
    nonisolated func share(_ source: String, from id: UUID) async throws -> String? {
        if isShared(source) { return source }
        let url = blockURL(id, source)
        guard Self.isThere(url) else { return nil }
        guard Drawings.file(source) != nil else {
            try await share(at: url, as: source)
            return source
        }
        return try await shareInk(source, from: id)
    }

    /// It can be a film, so it's copied by the system, away from the queue.
    nonisolated private func share(at url: URL, as name: String) async throws {
        let target = sharedURL(name), presenter = presenter
        try await Task.detached { try Self.copy(url, to: target, presenter: presenter) }.value
    }

    /// Ink goes on changing, so the two mustn't be taken for one.
    private func shareInk(_ source: String, from id: UUID) throws -> String {
        let name = PageFile(page: UUID(), kind: .ink).name
        try write(try Drawings.file(source).flatMap { ink($0, note: id) } ?? read(blockURL(id, source)), to: sharedURL(name))
        return name
    }

    /// The names of everything kept for synced blocks, in one of the folders.
    nonisolated private func sharedNames(_ folder: String) -> [String] { Self.fileNames(in: syncedURL.appending(path: folder)) }

    private var syncedIDs: [UUID] { sharedNames("").compactMap { $0.hasSuffix(".json") ? UUID(uuidString: ($0 as NSString).deletingPathExtension) : nil } }

    /// Before a note is deleted. A synced block can still need a file that only this note has, if it hadn't come from iCloud when
    /// it was to be shared.
    private func keepShared(from id: UUID) throws {
        var needed = Set(syncedIDs.flatMap { ((try? synced($0)) ?? nil)?.blocks.flatMap(\.files) ?? [] })
        if let document = (try? document(id)) ?? nil { for (_, copy) in document.copies { needed.formUnion(copy.blocks.flatMap(\.files)) } }
        for name in needed where !isShared(name) {
            let own = blockURL(id, name), target = sharedURL(name)
            for (from, to) in [(own, target), (Self.standIn(own), Self.standIn(target))] where FileManager.default.fileExists(atPath: from.path) {
                try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Moved and not copied, or it would have to come from iCloud first.
                try FileManager.default.moveItem(at: from, to: to)
            }
        }
    }

    /// Brings in another library's synced blocks. They're merged, so it does no harm to do it again.
    private func absorbSynced(from other: LibraryDisk) async throws -> Int {
        for name in other.sharedNames("photos") where !isShared(name) { try await share(at: other.sharedURL(name), as: name) }
        for name in other.sharedNames("ink") where Drawings.file(name) != nil {
            let theirs = try Self.read(other.sharedURL(name))
            if let ours = try? read(sharedURL(name)) {
                if ours != theirs, let merged = Merge.pageFile(ours, theirs, kind: .ink) { try write(merged, to: sharedURL(name)) }
            } else {
                try write(theirs, to: sharedURL(name))
            }
        }
        var unreadable = 0
        for id in await other.syncedIDs {
            guard let theirs = try? await other.synced(id) else {
                unreadable += 1
                continue
            }
            _ = try save(theirs, synced: id)
        }
        return unreadable
    }

    // MARK: Photos

    /// Keeps a photo with the note, under a new name.
    func addPhoto(_ data: Data, note id: UUID) throws -> (name: String, size: CGSize) {
        guard data.count <= PhotoLimit.bytes else { throw LibraryError.photoTooLarge(data.count) }
        guard let info = PhotoInfo(data) else { throw LibraryError.notAPhoto }
        let name = "\(UUID().uuidString).\(info.pathExtension)"
        try writePhoto(data, name: name, note: id)
        return (name, info.size)
    }

    func writePhoto(_ data: Data, name: String, note id: UUID) throws {
        try write(data, to: photoURL(id, name))
    }

    /// Copies one of a document's files into another note, and gives the name it has there. Nil if there's no such file.
    nonisolated func copyFile(_ source: String, from id: UUID, to other: UUID) async throws -> String? {
        let url = blockURL(id, source), name = "\(UUID().uuidString).\(url.pathExtension)"
        guard Self.isThere(url) else { return nil }
        if let page = Drawings.file(source) { try await copyInk(page, from: id, to: blockURL(other, name)) } else { try await copyFile(at: url, as: name, note: other) }
        return name
    }

    private func copyInk(_ page: UUID, from id: UUID, to target: URL) throws { try write(try ink(page, note: id) ?? read(inkURL(id, page)), to: target) }

    func importPDF(from source: URL, note id: UUID) throws {
        let data = try Self.read(source, presenter: presenter)
        try write(data, to: pdfURL(id))
    }

    /// Brings every note in `other` into this library, leaving `other` as it is.
    ///
    /// The two folders may have shared notes before and changed since. `included` lists, per note, the versions
    /// already folded into a later one: a side still at such a version has nothing new and gives way to the other.
    /// When both sides have moved on, they are merged.
    func absorb(_ other: LibraryDisk, included: IncludedVersions) async throws -> (included: IncludedVersions, unreadable: Int) {
        var included = included
        // Before the documents that show them.
        var unreadable = try await absorbSynced(from: other) + absorbDatabases(from: other)
        let ours = Dictionary(folders().map { ($0.id, $0.modifiedAt) }) { first, _ in first }
        try await absorbLinks(from: other)
        for folder in await other.folders() where folder.modifiedAt > ours[folder.id] ?? .distantPast { try save(folder) }
        for id in await other.noteIDs() {
            guard let theirs = await other.note(id) else {
                unreadable += 1
                continue
            }
            if let ours = note(id) {
                let seen = included[id, default: []]
                if ours.modifiedAt != theirs.modifiedAt, !seen.contains(theirs.modifiedAt) {
                    try await update(ours, with: theirs, from: other, replacing: seen.contains(ours.modifiedAt))
                }
                if let reading = await other.reading(id), reading.updatedAt > (self.reading(id)?.updatedAt ?? .distantPast) {
                    try save(reading, for: id)
                }
                if let place = await other.place(id), place.date > (self.place(id)?.date ?? .distantPast) { try save(place, for: id) }
            } else {
                try copyFolder(id, from: other)
            }
            included[id, default: []].insert(theirs.modifiedAt)
        }
        return (included, unreadable)
    }

    private func update(_ ours: Note, with theirs: Note, from other: LibraryDisk, replacing: Bool) async throws {
        let id = ours.id
        let mine = pageFiles(id)
        for (file, data) in await other.pageFiles(id) where mine[file] != data {
            if !replacing, let existing = mine[file] {
                if let merged = Merge.pageFile(existing, data, kind: file.kind) { try write(merged, page: file, note: id) }
            } else {
                try write(data, page: file, note: id)
            }
        }
        // Documents know which side has seen what, so they can always be merged.
        if let document = try await other.document(id) { try save(document, for: id) }
        let photos = other.folder(id).appending(path: "photos")
        for name in Self.fileNames(in: photos) where !Self.isThere(photoURL(id, name)) { try await copyFile(at: photos.appending(path: name), as: name, note: id) }
        // Last, so a copy that stops halfway is picked up again next time.
        var result = theirs
        if !replacing {
            result = Merge.note(ours, theirs)
            result.modifiedAt = Date()
        }
        try save(result)
    }

    /// Copies under a temporary name first, so half a note is never mistaken for a whole one.
    private func copyFolder(_ id: UUID, from other: LibraryDisk) throws {
        let files = FileManager.default
        let partial = root.appending(path: ".copying-\(id.uuidString)", directoryHint: .isDirectory)
        try? files.removeItem(at: partial)
        do {
            try files.copyItem(at: other.folder(id), to: partial)
            if files.fileExists(atPath: folder(id).path) { try files.removeItem(at: folder(id)) }
            try files.moveItem(at: partial, to: folder(id))
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    // MARK: Coordinated primitives

    func decode<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? read(url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    func read(_ url: URL) throws -> Data {
        // Asking for one that isn't there takes as long as reading it, and most notes lack some.
        guard Self.isThere(url) else { throw CocoaError(.fileReadNoSuchFile) }
        // Files are only ever replaced whole, so there's always a complete one to read.
        return isPrivate ? try Data(contentsOf: url, options: .mappedIfSafe) : try Self.read(url, presenter: presenter)
    }

    /// Blocks until the file is available locally, downloading it from iCloud when needed.
    nonisolated static func read(_ url: URL, presenter: NSFilePresenter? = nil) throws -> Data {
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: presenter)
            .coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
                result = Result { try Data(contentsOf: url, options: .mappedIfSafe) }
            }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var failure: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: presenter)
            .coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
                do { try data.write(to: url, options: .atomic) } catch { failure = error }
            }
        if let error = coordinationError ?? failure { throw error }
    }

    /// When two devices edited the same page offline, iCloud keeps both versions. Fold them together so that
    /// neither device's work is lost.
    func resolveConflicts(at url: URL, merge: (Data, Data) -> Data?) {
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty,
              var merged = try? read(url) else { return }
        for version in versions {
            guard let other = try? Data(contentsOf: version.url),
                  let next = merge(merged, other) else { return }
            merged = next
        }
        guard (try? write(merged, to: url)) != nil else { return }
        versions.forEach { $0.isResolved = true }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    static let decoder = JSONDecoder()
}

typealias IncludedVersions = [UUID: Set<Date>]

struct PageFile: Hashable, Sendable {
    enum Kind: CaseIterable, Sendable {
        case content, ink

        var folder: String { self == .content ? "pages" : "ink" }
        var pathExtension: String { self == .content ? "json" : "ink" }
    }

    var page: UUID
    var kind: Kind

    var name: String { "\(page.uuidString).\(kind.pathExtension)" }
}

enum Merge {
    /// A folder is only a name, a colour and a place, so the later change wins outright.
    static func folderFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(Folder.self, from: a),
              let y = try? LibraryDisk.decoder.decode(Folder.self, from: b) else { return nil }
        return x.modifiedAt >= y.modifiedAt ? a : b
    }

    static func documentFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(BlockDocument.self, from: a),
              let y = try? LibraryDisk.decoder.decode(BlockDocument.self, from: b), max(x.format, y.format) <= BlockDocument.format else { return nil }
        return try? LibraryDisk.encoder.encode(BlockDocument.merge(x, y))
    }

    static func noteFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(Note.self, from: a),
              let y = try? LibraryDisk.decoder.decode(Note.self, from: b) else { return nil }
        return try? LibraryDisk.encoder.encode(note(x, y))
    }

    /// The later edit decides the title and page order; pages only the other side has keep their place in it. Which
    /// folder it's in is settled on its own, by whoever filed it last.
    static func note(_ a: Note, _ b: Note) -> Note {
        var result = a.modifiedAt >= b.modifiedAt ? a : b
        let older = a.modifiedAt >= b.modifiedAt ? b : a
        for (index, page) in older.pages.enumerated() where !result.pages.contains(where: { $0.id == page.id }) {
            let before = index > 0 ? result.pages.firstIndex { $0.id == older.pages[index - 1].id } : nil
            result.pages.insert(page, at: before.map { $0 + 1 } ?? min(index, result.pages.count))
        }
        if older.filedAt ?? .distantPast > result.filedAt ?? .distantPast { (result.folder, result.filedAt) = (older.folder, older.filedAt) }
        result.editedAt = max(a.lastEdited, b.lastEdited)
        return result
    }

    static func pageFile(_ a: Data, _ b: Data, kind: PageFile.Kind) -> Data? {
        switch kind {
        case .content:
            guard let x = try? LibraryDisk.decoder.decode(PageContent.self, from: a),
                  let y = try? LibraryDisk.decoder.decode(PageContent.self, from: b) else { return nil }
            return try? LibraryDisk.encoder.encode(content(x, y))
        case .ink:
            guard let x = try? PKDrawing(data: a), let y = try? PKDrawing(data: b) else { return nil }
            return ink(x, y).dataRepresentation()
        }
    }

    static func content(_ a: PageContent, _ b: PageContent) -> PageContent {
        var result = a
        result.items += b.items.filter { item in !a.items.contains { $0.id == item.id } }
        result.marks += b.marks.filter { mark in !a.marks.contains { $0.id == mark.id } }
        result.shapes += b.shapes.filter { shape in !a.shapes.contains { $0.id == shape.id } }
        return result
    }

    /// Strokes have no public identity, but the moment a stroke was drawn is unique in practice.
    static func ink(_ a: PKDrawing, _ b: PKDrawing) -> PKDrawing {
        let known = Set(a.strokes.map(\.path.creationDate))
        return PKDrawing(strokes: a.strokes + b.strokes.filter { !known.contains($0.path.creationDate) })
    }
}

/// Hears about changes other devices make to the folder.
final class LibraryPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    var onChange: (@Sendable () -> Void)?

    init(root: URL) {
        presentedItemURL = root
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func presentedItemDidChange() { onChange?() }
    func presentedSubitemDidChange(at url: URL) { onChange?() }
    func presentedSubitemDidAppear(at url: URL) { onChange?() }
}
