import FormeModel
import Foundation
import Observation

/// Something an AI app changed, with enough of what was there before to put it back.
struct AssistantChange: Codable, Identifiable, Sendable {
    enum What: Codable, Sendable { case database(DatabaseChange), note(NoteChange) }
    enum State: String, Codable, Sendable { case new, kept, undone }

    var id = UUID()
    var at = Date()
    /// The app that did it, as it calls itself.
    var by: String
    /// Such as "Added 3 items to Coursework".
    var summary: String
    var what: What
    var state = State.new

    /// The note or the database that it changed.
    var target: UUID {
        switch what {
        case .database(let change): change.database
        case .note(let change): change.note
        }
    }
}

/// What a change did to one note.
struct NoteChange: Codable, Hashable, Sendable {
    struct BlockChange: Codable, Hashable, Sendable {
        var id: UUID
        /// Nil if the change added it.
        var before: Block?
        /// Nil if the change took it out.
        var after: Block?
        /// What it came after, so that it can go back there.
        var follows: UUID?
    }

    var note: UUID
    /// The change made the note, or put it in Recently deleted.
    var isNew = false
    var isDeleted = false
    var titles: Titles?
    var blocks: [BlockChange] = []

    struct Titles: Codable, Hashable, Sendable { var before: String, after: String }

    init(_ note: UUID, isNew: Bool = false, isDeleted: Bool = false) { (self.note, self.isNew, self.isDeleted) = (note, isNew, isDeleted) }

    init(_ note: UUID, from before: [Block], to after: [Block], titles: Titles? = nil) {
        self.note = note
        self.titles = titles
        let old = Dictionary(before.map { ($0.id, $0) }) { first, _ in first }, new = Set(after.map(\.id))
        for (index, block) in before.enumerated() where !new.contains(block.id) { blocks.append(BlockChange(id: block.id, before: block, follows: index > 0 ? before[index - 1].id : nil)) }
        for block in after {
            guard let was = old[block.id] else { blocks.append(BlockChange(id: block.id, after: block)); continue }
            if !was.hasSameContent(as: block) { blocks.append(BlockChange(id: block.id, before: was, after: block)) }
        }
    }

    /// Puts back what was there, and leaves alone whatever has been changed since.
    func undo(in blocks: inout [Block]) {
        for change in self.blocks {
            let index = blocks.firstIndex { $0.id == change.id }
            switch (change.before, change.after) {
            case (nil, let after?): if let index, blocks[index].hasSameContent(as: after) { blocks.remove(at: index) }
            case (let before?, let after?): if let index, blocks[index].hasSameContent(as: after) { blocks[index] = before }
            case (let before?, nil): if index == nil { blocks.insert(before, at: change.follows.flatMap { id in blocks.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0) }
            case (nil, nil): break
            }
        }
    }
}

/// What AI apps have changed lately. Kept on the device they did it on.
@MainActor @Observable
final class AssistantHistory {
    private(set) var changes: [AssistantChange] = []
    @ObservationIgnored private let url: URL?
    private static let most = 200

    /// - Parameter url: Where it's kept, or nil to keep it nowhere.
    init(_ url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url) { changes = (try? JSONDecoder().decode([AssistantChange].self, from: data)) ?? [] }
    }

    /// Those that nobody has said anything about, the latest first.
    var new: [AssistantChange] { changes.filter { $0.state == .new } }

    func record(_ change: AssistantChange) {
        changes = Array(([change] + changes).prefix(Self.most))
        save()
    }

    func mark(_ ids: some Sequence<UUID>, _ state: AssistantChange.State) {
        let ids = Set(ids)
        for index in changes.indices where ids.contains(changes[index].id) { changes[index].state = state }
        save()
    }

    func clear() {
        changes = []
        save()
    }

    private func save() {
        guard let url, let data = try? JSONEncoder().encode(changes) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
