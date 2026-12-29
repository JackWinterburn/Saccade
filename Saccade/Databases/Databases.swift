import Foundation
import Observation

/// What one change did, so it can be taken back.
struct DatabaseChange: Codable, Hashable, Sendable {
    /// How it's named in Undo.
    var name: String
    var database: UUID
    /// Nil if the change made it.
    var before: Database?
    var after: Database
    var items: [ItemChange]

    struct ItemChange: Codable, Hashable, Sendable {
        /// Nil if the change added it.
        var before: DatabaseItem?
        var after: DatabaseItem
    }
}

/// The library's databases. Every screen and every document that shows one reads it from here, so a change is in all of them at
/// once.
@MainActor @Observable
final class Databases {
    /// Includes deleted ones, and markers of those that are gone for good.
    private var all: [UUID: Database] = [:]
    private var contents: [UUID: Contents] = [:]
    private(set) var isLoaded = false
    @ObservationIgnored private let disk: LibraryDisk
    @ObservationIgnored private var saving: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var onError: (String) -> Void = { _ in }
    /// Called with every change made here, for whoever keeps up with one database.
    @ObservationIgnored private var watchers: [UUID: (UUID) -> Void] = [:]

    /// One database's items, watched on their own, so a change in one doesn't redraw the others.
    @MainActor @Observable
    final class Contents {
        fileprivate(set) var items: [UUID: DatabaseItem] = [:]
    }

    init(_ disk: LibraryDisk) { self.disk = disk }

    subscript(id: UUID) -> Database? { all[id].flatMap { $0.erased == true ? nil : $0 } }
    /// By name.
    var active: [Database] { all.values.filter { !$0.isDeleted }.sorted { ($0.title.localizedLowercase, $0.id.uuidString) < ($1.title.localizedLowercase, $1.id.uuidString) } }
    var deleted: [Database] { all.values.filter { $0.isDeleted && $0.erased != true }.sorted { $0.deletedAt.value ?? .distantPast > $1.deletedAt.value ?? .distantPast } }

    func items(in id: UUID) -> [UUID: DatabaseItem] { contents[id]?.items ?? [:] }
    func item(_ item: UUID, in id: UUID) -> DatabaseItem? { contents[id]?.items[item] }
    /// The database an item is in.
    func home(of item: UUID) -> UUID? { contents.first { $0.value.items[item] != nil }?.key }
    /// Deleted items that can be put back, the latest first, leaving out those of a deleted database.
    var deletedItems: [(database: Database, item: DatabaseItem, at: Date)] {
        active.flatMap { database in items(in: database.id).values.compactMap { item in item.deletedAt.map { (database, item, $0) } } }.sorted { $0.at > $1.at }
    }

    // MARK: Reading

    /// Reads whatever has changed on disk.
    func reload() async {
        for database in await disk.databases() { take(database) }
        for id in Array(all.keys) where all[id]?.erased != true {
            var rest = await disk.itemIDs(in: id)[...]
            while !rest.isEmpty {
                let (items, count) = await disk.items(rest, in: id)
                guard !Task.isCancelled else { return }
                rest = rest.dropFirst(count)
                take(items, in: id)
            }
        }
        isLoaded = true
    }

    /// Always merged, never put in place of what's here, which may be newer.
    private func take(_ database: Database) {
        let merged = all[database.id].map { Database.merge($0, database) } ?? database
        if contents[database.id] == nil { contents[database.id] = Contents() }
        guard all[database.id] != merged else { return }
        all[database.id] = merged
        if merged.erased == true { contents[database.id]?.items = [:] }
        changed(database.id)
    }

    private func take(_ items: [DatabaseItem], in id: UUID) {
        guard let contents = contents[id] else { return }
        var new = contents.items
        for item in items { new[item.id] = new[item.id].map { DatabaseItem.merge($0, item) } ?? item }
        guard new != contents.items else { return }
        contents.items = new
        changed(id)
    }

    func watch(_ watcher: UUID, _ onChange: @escaping (UUID) -> Void) { watchers[watcher] = onChange }
    func stopWatching(_ watcher: UUID) { watchers[watcher] = nil }
    private func changed(_ id: UUID) { for watcher in watchers.values { watcher(id) } }

    // MARK: Changing

    @discardableResult
    func create(_ name: String, id: UUID = UUID(), _ edit: (inout DatabaseDraft) -> Void = { _ in }) -> DatabaseChange? {
        let database = Database(id: id, name: name)
        contents[id] = Contents()
        all[id] = database
        return change(id, "New Database", isNew: true, edit)
    }

    /// Changes a database, its items or both, as one step. Shown at once, and then saved. Nil if nothing came of it.
    @discardableResult
    func change(_ id: UUID, _ name: String, _ edit: (inout DatabaseDraft) -> Void) -> DatabaseChange? { change(id, name, isNew: false, edit) }

    private func change(_ id: UUID, _ name: String, isNew: Bool, _ edit: (inout DatabaseDraft) -> Void) -> DatabaseChange? {
        guard let before = self[id], let contents = contents[id] else { return nil }
        let old = contents.items
        var draft = DatabaseDraft(before, old)
        edit(&draft)
        let items = draft.touched.compactMap { id -> DatabaseChange.ItemChange? in
            guard let after = draft.items[id], after != old[id] else { return nil }
            return .init(before: old[id], after: after)
        }
        let after = draft.database
        guard isNew || after != before || !items.isEmpty else { return nil }
        if after != before { all[id] = after }
        if after.erased == true { contents.items = [:] } else if !items.isEmpty { contents.items = draft.items }
        save(id, after != before || isNew ? after : nil, items.map(\.after))
        changed(id)
        return DatabaseChange(name: name, database: id, before: isNew ? nil : before, after: after, items: items)
    }

    /// Takes back what a change did, and leaves whatever has been changed since.
    /// - Returns: The change that does it again.
    @discardableResult
    func undo(_ change: DatabaseChange) -> DatabaseChange? {
        self.change(change.database, change.name) { $0.undo(change) }
    }

    private func save(_ id: UUID, _ database: Database?, _ items: [DatabaseItem]) {
        let disk = disk, before = saving[id]
        // One after another, so an older copy never lands on a newer one's heels.
        saving[id] = Task {
            await before?.value
            do {
                if let database { take(try await disk.save(database)) }
                if !items.isEmpty { take(try await disk.save(items, in: id), in: id) }
            } catch {
                onError("Couldn’t save “\(self[id]?.title ?? Database.untitled)”. \(error.localizedDescription)")
            }
        }
    }

    /// Waits until everything is on disk, such as before the app is suspended.
    func flush() async { for task in Array(saving.values) { await task.value } }
}

extension DatabaseDraft {
    mutating func undo(_ change: DatabaseChange) {
        undoDatabase(from: change.before, to: change.after)
        for item in change.items { undoItem(from: item.before, to: item.after) }
    }
}
