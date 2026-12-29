import Forme
import FormeModel
import Observation
import SwiftUI

/// One place that shows a database: its own screen, a document it's in, or the page of one of its items. All of them read and
/// change the same items, and each has its own way of showing them.
@MainActor @Observable
final class DatabasePlace {
    let library: Library
    let id: UUID
    /// Among the words of a document, where it's as tall as what's in it.
    let isInline: Bool
    /// How it's shown here, if anyone has said.
    var chosen: Arrangement? { didSet { if chosen != oldValue { resized() } } }
    /// Keeps `chosen` wherever that belongs.
    @ObservationIgnored var keep: (Arrangement) -> Void = { _ in }
    /// Puts a step in the history of whatever this is part of.
    @ObservationIgnored var recordUndo: (_ name: String, _ undo: @escaping () -> Void, _ redo: @escaping () -> Void) -> Void = { _, _, _ in }
    /// It may be taller or shorter now.
    @ObservationIgnored var resized: () -> Void = {}

    var width: CGFloat = 0 { didSet { if oldValue > 0, isNarrow != (oldValue < Self.narrow) { editing = nil } } }
    var sheet: Sheet?
    /// The cell whose words are being changed. One at a time, wherever it is.
    var editing: Cell?
    /// More than the first few, in a document.
    var showsAll = false { didSet { resized() } }
    /// The month a calendar is on, and the day chosen in it.
    var month = DateStamp(Date.now) { didSet { resized() } }
    var day = DateStamp(Date.now) { didSet { resized() } }
    var showsDateless = false { didSet { resized() } }
    /// The board column in view, when there's only room for one.
    var column: String? { didSet { resized() } }
    /// The last item added here.
    private(set) var added: UUID?
    /// Columns while they're being made wider or narrower.
    var widths: [String: Double]?

    enum Sheet: Identifiable, Hashable {
        case item(UUID), fields, field(String), note(item: UUID, field: String)
        var id: Self { self }
    }

    struct Cell: Hashable {
        var item: UUID, field: String
    }

    static let narrow: CGFloat = 560
    /// How many items a document shows before it asks.
    static let few = 10
    /// More than this belong on the database's own screen, which only draws what's in sight.
    static let many = 200

    init(_ id: UUID, in library: Library, isInline: Bool = false, chosen: Arrangement? = nil) { (self.id, self.library, self.isInline, self.chosen) = (id, library, isInline, chosen) }

    var databases: Databases { library.databases }
    var database: Database? { databases[id] }
    var isNarrow: Bool { width < Self.narrow }

    /// A table needs more room than a phone has, so until someone chooses it's a list there.
    var arrangement: Arrangement {
        get { chosen ?? Arrangement(isNarrow && width > 0 ? .list : .table) }
        set {
            guard newValue != arrangement else { return }
            chosen = newValue
            keep(newValue)
        }
    }

    var items: [DatabaseItem] {
        guard let database else { return [] }
        return arrangement.items(of: database, from: databases.items(in: id).values, title: title)
    }

    func item(_ item: UUID) -> DatabaseItem? { databases.item(item, in: id) }
    /// The name of a note that's linked to.
    func title(_ note: UUID) -> String? { library.active.first { $0.id == note }?.title }
    func text(_ item: DatabaseItem, _ field: Field) -> String { field.text(item[field.id], title: title) }

    // MARK: Changing

    @discardableResult
    func change(_ name: String, _ edit: (inout DatabaseDraft) -> Void) -> DatabaseChange? {
        guard let change = databases.change(id, name, edit) else { return nil }
        record(change)
        return change
    }

    /// Undoing gives the change that does it again, and so on back and forth.
    func record(_ change: DatabaseChange) {
        var last: DatabaseChange? = change
        let databases = databases
        func turn() { last = last.flatMap { databases.undo($0) } ?? last }
        recordUndo(change.name, turn, turn)
    }

    func set(_ value: JSONValue?, _ field: Field, of item: UUID) { change("Change \(field.name)") { $0.set(value, field.id, of: item) } }

    /// Takes what was typed. Something that can't be read as the field's kind leaves it as it was.
    func set(words: String, _ field: Field, of item: UUID) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        change("Change \(field.name)") { draft in
            let value = draft.value(from: words, for: field.id)
            if words.isEmpty || value != nil { draft.set(value, field.id, of: item) }
        }
    }

    /// Adds what each line says, with what the filters here need, and what goes with where it's added.
    func add(_ lines: [QuickAdd], with extra: [String: JSONValue] = [:]) {
        guard let database, let last = lines.last else { return }
        let usual = arrangement.suggestions(in: database).merging(extra) { $1 }
        change(lines.count == 1 ? "Add Item" : "Add Items") { for line in lines { added = line.add(to: &$0, with: usual) } }
        UIAccessibility.post(notification: .announcement, argument: lines.count == 1 ? "Added \(last.name)" : "Added \(lines.count) items")
    }

    func finish(_ item: DatabaseItem) { change(isDone(item) ? "Not Done" : "Done") { $0.finish(!isDone(item), item.id) } }
    func isDone(_ item: DatabaseItem) -> Bool {
        guard let field = database?.progress else { return false }
        return field.kind == .tick ? item[field.id]?.bool == true : field.choice(id: item[field.id]?.string)?.isDone == true
    }

    func delete(_ ids: [UUID]) {
        if case .item(let shown)? = sheet, ids.contains(shown) { sheet = nil }
        change(ids.count == 1 ? "Delete Item" : "Delete Items") { $0.delete(ids) }
    }

    func duplicate(_ item: DatabaseItem) {
        change("Duplicate Item") { draft in
            let values = Dictionary(uniqueKeysWithValues: draft.database.shown.compactMap { field in item[field.id].map { (field.id, $0) } })
            draft.add(values, after: item.id)
        }
    }

    /// Whether items can be put in an order of their own here.
    var isInOwnOrder: Bool { arrangement.sort == nil }
    func move(_ item: UUID, before other: UUID) {
        guard item != other else { return }
        // Among all of them, and not only those that show.
        let all = databases.items(in: id).values.filter { !$0.isDeleted && $0.id != item }.sorted(by: Arrangement.inOrder)
        guard let index = all.firstIndex(where: { $0.id == other }) else { return }
        change("Move Item") { $0.move(item, after: index > 0 ? all[index - 1].id : nil) }
    }

    func openPage(_ item: UUID) {
        guard let item = self.item(item) else { return }
        (sheet, editing) = (nil, nil)
        AppState.shared.actions.open(item, of: id)
    }
}

/// An item being dragged, to another place in the order, another column or another day.
struct DraggedItem: Codable, Transferable {
    var database: UUID, item: UUID
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: LibraryItem.type) }
}
