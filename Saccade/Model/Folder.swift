import Foundation

enum FolderColor: String, Codable, CaseIterable, Sendable {
    case blue, indigo, purple, pink, red, orange, yellow, green, teal, gray
}

/// A place to keep notes of any kind, and other folders. Notes and folders point at the folder they are in, so moving
/// something only ever changes that one thing.
struct Folder: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var color = FolderColor.blue
    var parent: UUID?
    var createdAt = Date()
    var modifiedAt = Date()
    /// Deleted folders leave this mark behind, so a device that was offline doesn't bring them back.
    var deletedAt: Date?
}

/// The folders arranged as a tree.
///
/// Two devices can make a tangle between them: one moves A into B while the other moves B into A, or one deletes a
/// folder the other has just moved something into. Anything left without a way up to the top is shown at the top.
struct FolderTree: Hashable, Sendable {
    private let byID: [UUID: Folder]
    private let byParent: [UUID?: [Folder]]

    struct Row: Identifiable, Hashable {
        var folder: Folder
        var depth: Int
        var id: UUID { folder.id }
    }

    init(_ folders: [Folder] = []) {
        let live = Dictionary(folders.filter { $0.deletedAt == nil }.map { ($0.id, $0) }) { first, _ in first }
        byID = live
        byParent = Dictionary(grouping: live.values) { folder in
            guard let parent = folder.parent, live[parent] != nil else { return nil }
            var seen: Set<UUID> = [], next: UUID? = parent
            while let id = next, seen.insert(id).inserted {
                if id == folder.id { return nil }
                next = live[id]?.parent
            }
            return parent
        }
        .mapValues { $0.sorted(by: Self.inOrder) }
    }

    /// The order Files uses, where “Week 2” comes before “Week 10”.
    private static func inOrder(_ a: Folder, _ b: Folder) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
    }

    var isEmpty: Bool { byID.isEmpty }
    subscript(id: UUID?) -> Folder? { id.flatMap { byID[$0] } }
    func children(of id: UUID?) -> [Folder] { byParent[id] ?? [] }

    /// From the top down to the folder itself.
    func path(to id: UUID) -> [Folder] {
        guard let folder = byID[id] else { return [] }
        var path = [folder]
        while let last = path.first, !children(of: nil).contains(where: { $0.id == last.id }), let parent = self[last.parent] {
            path.insert(parent, at: 0)
        }
        return path
    }

    /// The folder and everything beneath it.
    func family(of id: UUID) -> Set<UUID> {
        children(of: id).reduce(into: [id]) { $0.formUnion(family(of: $1.id)) }
    }

    /// Every folder in reading order, for menus and pickers.
    func rows(under id: UUID? = nil, depth: Int = 0) -> [Row] {
        children(of: id).flatMap { [Row(folder: $0, depth: depth)] + rows(under: $0.id, depth: depth + 1) }
    }
}

/// A screenful of the library.
enum Place: Hashable, Codable {
    case all, graph, favourites, unsorted, trash, folder(UUID), database(UUID)
}
