import Foundation

/// Databases on disk. Each item is a file of its own, so changes to different ones never meet, and whatever is saved takes in
/// what another device has put there since.
extension LibraryDisk {
    nonisolated private var databasesURL: URL { root.appending(path: "databases", directoryHint: .isDirectory) }
    nonisolated private func databaseURL(_ id: UUID) -> URL { databasesURL.appending(path: "\(id.uuidString)/database.json") }
    nonisolated private func itemsURL(_ id: UUID) -> URL { databasesURL.appending(path: "\(id.uuidString)/items", directoryHint: .isDirectory) }
    nonisolated private func itemURL(_ item: UUID, in id: UUID) -> URL { itemsURL(id).appending(path: "\(item.uuidString).json") }

    nonisolated private func ids(in folder: URL) -> [UUID] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { UUID(uuidString: ($0 as NSString).deletingPathExtension) }
    }

    /// Whether a file is as it was when this last said it wasn't.
    private func isKnown(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemHasUnresolvedConflictsKey])
        let stamp = Stamp(dates: [values?.contentModificationDate], sizes: [values?.fileSize])
        if values != nil, values?.ubiquitousItemHasUnresolvedConflicts != true, databasesAsOf[url.path] == stamp { return true }
        databasesAsOf[url.path] = values == nil ? nil : stamp
        return false
    }

    private func saved<Value: Codable>(_ url: URL, merge: (Data, Data) -> Data?) throws -> Value? {
        resolveConflicts(at: url, merge: merge)
        guard let value = decode(Value.self, at: url) else {
            // Something is there, so it mustn't be written over.
            if FileManager.default.fileExists(atPath: url.path) || Self.isThere(url) { throw LibraryError.unreadableDatabase }
            return nil
        }
        return value
    }

    func database(_ id: UUID) throws -> Database? {
        let database: Database? = try saved(databaseURL(id), merge: Merge.databaseFile)
        if let database, database.format > Database.format { throw LibraryError.unreadableDatabase }
        return database
    }

    func item(_ item: UUID, in id: UUID) throws -> DatabaseItem? { try saved(itemURL(item, in: id), merge: Merge.itemFile) }

    /// The databases that have changed since they were last asked for, or all of them.
    func databases(all: Bool = false) -> [Database] {
        ids(in: databasesURL).compactMap { id in
            if isKnown(databaseURL(id)), !all { return nil }
            guard let database = try? database(id) else { databasesAsOf[databaseURL(id).path] = nil; return nil }
            return database
        }
    }

    /// Every item of a database, by file name alone.
    func itemIDs(in id: UUID) -> [UUID] { ids(in: itemsURL(id)) }

    /// Reads items from the front of a list until a moment has passed, leaving out those that haven't changed, and says how many
    /// it got through.
    func items(_ ids: ArraySlice<UUID>, in id: UUID, all: Bool = false, for moment: Duration = .milliseconds(120)) -> (items: [DatabaseItem], count: Int) {
        let start = ContinuousClock.now
        var result: [DatabaseItem] = [], count = 0
        for item in ids {
            count += 1
            let url = itemURL(item, in: id)
            if !isKnown(url) || all {
                if let found = try? self.item(item, in: id) { result.append(found) } else { databasesAsOf[url.path] = nil }
            }
            if ContinuousClock.now - start > moment { break }
        }
        return (result, count)
    }

    /// Returns it together with whatever was there.
    @discardableResult
    func save(_ database: Database) throws -> Database {
        let merged = try self.database(database.id).map { Database.merge(database, $0) } ?? database
        if merged.erased == true { try? FileManager.default.removeItem(at: itemsURL(database.id)) }
        try write(Self.encoder.encode(merged), to: databaseURL(database.id))
        return merged
    }

    @discardableResult
    func save(_ items: [DatabaseItem], in id: UUID) throws -> [DatabaseItem] {
        try items.map { item in
            let merged = try self.item(item.id, in: id).map { DatabaseItem.merge(item, $0) } ?? item
            try write(Self.encoder.encode(merged), to: itemURL(item.id, in: id))
            return merged
        }
    }

    /// Brings in another library's databases. They're merged, so it does no harm to do it again.
    func absorbDatabases(from other: LibraryDisk) async throws -> Int {
        let found = await other.databases(all: true)
        var unreadable = other.ids(in: other.databasesURL).count - found.count
        for database in found {
            guard try save(database).erased != true else { continue }
            let ids = await other.itemIDs(in: database.id)
            let (items, _) = await other.items(ids[...], in: database.id, all: true, for: .seconds(3600))
            unreadable += ids.count - items.count
            try save(items, in: database.id)
        }
        return unreadable
    }
}
