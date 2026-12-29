import FormeModel
import Foundation

/// A set of items that can be seen as a table, a list, a board or a calendar. It belongs to no note, and any number of documents
/// can show it.
///
/// Everything that can be changed says when it was, so two devices that changed different things both keep them, and of two
/// changes to the same thing the later stands.
struct Database: Codable, Identifiable, Hashable, Sendable {
    /// Goes up when an older version of the app would lose something by saving over a file.
    static let format = 1
    static let untitled = "Untitled database"

    var format = Self.format
    var id = UUID()
    var name: Stamped<String>
    var icon = Stamped<String?>(nil, .distantPast)
    /// Includes deleted ones; `shown` has only those to show.
    var fields: [Field]
    /// How its own screen shows it. Each document that has it keeps its own way.
    var view = Stamped(Arrangement(), .distantPast)
    var deletedAt = Stamped<Date?>(nil, .distantPast)
    var createdAt = Date()
    /// Deleted for good. The marker stays, so a device that was offline doesn't bring it back.
    var erased: Bool?

    init(id: UUID = UUID(), name: String, fields: [Field] = Field.usual, at date: Date = .now) {
        (self.id, self.name, self.fields, createdAt) = (id, Stamped(name, date), fields, date)
    }

    var title: String { name.value.isEmpty ? Self.untitled : name.value }
    var isDeleted: Bool { deletedAt.value != nil || erased == true }

    /// The fields to show, in order. The name is always first.
    var shown: [Field] { fields.filter { !$0.isDeleted }.sorted { ($0.id == Field.name ? 0 : 1, $0.order, $0.id) < ($1.id == Field.name ? 0 : 1, $1.order, $1.id) } }
    subscript(id: String?) -> Field? { id.flatMap { id in fields.first { $0.id == id && !$0.isDeleted } } }
    func field(named name: String) -> Field? { shown.first { $0.name.isSame(as: name) } }
    func first(_ kinds: Field.Kind...) -> Field? { shown.first { $0.kind.map(kinds.contains) == true } }

    /// The field that says whether something's finished: one with a choice that counts as done, or a tick box.
    var progress: Field? { shown.first { $0.kind == .choice && $0.done != nil } ?? first(.tick) }
}

/// A value, and when it was set.
struct Stamped<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    var value: Value
    var at: Date

    init(_ value: Value, _ at: Date) { (self.value, self.at) = (value, at) }

    static func later(_ a: Self, _ b: Self) -> Self {
        if a.at != b.at { return a.at > b.at ? a : b }
        return a.value == b.value || a.tieBreaker > b.tieBreaker ? a : b
    }

    /// The same on every device.
    private var tieBreaker: String { (try? LibraryDisk.encoder.encode([value])).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    /// Another device's clock may be ahead, and what's done last has to win.
    mutating func set(_ new: Value, _ now: Date) { self = Stamped(new, max(now, at.addingTimeInterval(0.001))) }
}

// MARK: - Fields

struct Field: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable { case text, number, choice, choices, date, tick, link, note }

    static let name = "name"

    var id = String(UUID().uuidString.prefix(8))
    var title: String
    /// Kept as it's written, so one from a newer version of the app survives this one.
    var type: String
    var options: [Choice]?
    var order: Double
    var at: Date
    var deleted: Bool?

    init(id: String = String(UUID().uuidString.prefix(8)), _ title: String, _ kind: Kind, choices: [Choice] = [], order: Double = 0, at: Date = .distantPast) {
        (self.id, self.title, type, options, self.order, self.at) = (id, title, kind.rawValue, choices.isEmpty ? nil : choices, order, at)
    }

    var name: String { title.isEmpty ? "Untitled" : title }
    /// Nil for one this version doesn't know.
    var kind: Kind? { Kind(rawValue: type) }
    var isDeleted: Bool { deleted == true }
    var isName: Bool { id == Self.name }

    var choices: [Choice] { (options ?? []).filter { !$0.isDeleted }.sorted { ($0.order, $0.id) < ($1.order, $1.id) } }
    func choice(_ id: String?) -> Choice? { id.flatMap { id in options?.first { $0.id == id && !$0.isDeleted } } }
    func choice(named name: String) -> Choice? { choices.first { $0.name.isSame(as: name) } }
    /// The choice that finishes something.
    var done: Choice? { choices.first { $0.isDone == true } }

    /// What a new database has.
    static var usual: [Field] {
        [Field(id: Self.name, "Name", .text, order: 0),
         Field(id: "status", "Status", .choice, choices: [Choice(id: "todo", "To do", .gray, order: 0), Choice(id: "doing", "Doing", .blue, order: 1), Choice(id: "done", "Done", .green, order: 2, isDone: true)], order: 1),
         Field(id: "date", "Date", .date, order: 2),
         Field(id: "tags", "Tags", .choices, order: 3)]
    }
}

extension Field.Kind {
    var title: String {
        switch self {
        case .text: "Text"
        case .number: "Number"
        case .choice: "Choice"
        case .choices: "Several choices"
        case .date: "Date"
        case .tick: "Tick box"
        case .link: "Web link"
        case .note: "Link to a note"
        }
    }

    var symbol: String {
        switch self {
        case .text: "textformat"
        case .number: "number"
        case .choice: "circle.lefthalf.filled"
        case .choices: "tag"
        case .date: "calendar"
        case .tick: "checkmark.square"
        case .link: "link"
        case .note: "doc.text"
        }
    }

    var hasChoices: Bool { self == .choice || self == .choices }
}

/// One of the values a field can have. Items refer to it by id, so it can be renamed without touching them.
struct Choice: Codable, Identifiable, Hashable, Sendable {
    var id = String(UUID().uuidString.prefix(8))
    var name: String
    var colorName: String?
    var order: Double
    var at: Date
    var deleted: Bool?
    /// Whatever has it is finished.
    var isDone: Bool?

    init(id: String = String(UUID().uuidString.prefix(8)), _ name: String, _ color: BlockColor?, order: Double = 0, at: Date = .distantPast, isDone: Bool? = nil) {
        (self.id, self.name, colorName, self.order, self.at, self.isDone) = (id, name, color?.rawValue, order, at, isDone)
    }

    var isDeleted: Bool { deleted == true }
    var color: BlockColor { colorName.flatMap(BlockColor.init) ?? .gray }
}

// MARK: - Items

/// One thing in a database.
struct DatabaseItem: Codable, Identifiable, Hashable, Sendable {
    /// Kept beside the fields' values, so they're merged and undone in the same way.
    private static let order = "_order", deleted = "_deleted"
    /// It was added and then undone, so it needn't be offered in Recently deleted.
    private static let undone = JSONValue.string("undone")

    var id = UUID()
    var createdAt = Date()
    /// By field. Those of deleted fields stay, in case the field is brought back.
    private(set) var values: [String: Stamped<JSONValue>] = [:]
    /// Deleted for good. As with a database, the marker stays.
    private(set) var erased: Bool?

    init(id: UUID = UUID(), at date: Date = .now) { (self.id, createdAt) = (id, date) }

    subscript(field: String) -> JSONValue? { values[field].flatMap { $0.value == .null ? nil : $0.value } }
    var name: String { self[Field.name]?.string ?? "" }
    var title: String { name.isEmpty ? "Untitled" : name }

    mutating func set(_ value: JSONValue?, _ field: String, at now: Date) {
        guard self[field] != value else { return }
        var stamped = values[field] ?? Stamped(.null, .distantPast)
        stamped.set(value ?? .null, now)
        values[field] = stamped
    }

    /// Where it goes when nothing else says.
    var order: Double { self[Self.order]?.number ?? createdAt.timeIntervalSinceReferenceDate }
    mutating func setOrder(_ order: Double, at now: Date) { set(.number(order), Self.order, at: now) }

    var isDeleted: Bool { erased == true || self[Self.deleted] != nil }
    /// Nil too for one that was never really there.
    var deletedAt: Date? { erased == true ? nil : self[Self.deleted]?.number.map(Date.init(timeIntervalSinceReferenceDate:)) }
    mutating func delete(at now: Date) { set(.number(now.timeIntervalSinceReferenceDate), Self.deleted, at: now) }
    mutating func restore(at now: Date) { set(nil, Self.deleted, at: now) }

    mutating func erase() { (values, erased) = ([:], true) }

    static func merge(_ a: DatabaseItem, _ b: DatabaseItem) -> DatabaseItem {
        var result = a
        result.createdAt = min(a.createdAt, b.createdAt)
        if a.erased == true || b.erased == true { result.erase() } else { result.values = a.values.merging(b.values, uniquingKeysWith: Stamped.later) }
        return result
    }

    /// Takes back what a change did to it, and leaves whatever has been changed since.
    mutating func undo(from before: DatabaseItem?, to after: DatabaseItem, at now: Date) {
        guard erased != true else { return }
        guard let before else { return set(Self.undone, Self.deleted, at: now) }
        for key in Set(before.values.keys).union(after.values.keys) where before[key] != after[key] && self[key] == after[key] { set(before[key], key, at: now) }
    }
}

// MARK: - Merging

extension Database {
    static func merge(_ a: Database, _ b: Database) -> Database {
        var result = a
        result.format = max(a.format, b.format)
        result.name = .later(a.name, b.name)
        result.icon = .later(a.icon, b.icon)
        result.view = .later(a.view, b.view)
        result.deletedAt = .later(a.deletedAt, b.deletedAt)
        result.createdAt = min(a.createdAt, b.createdAt)
        result.erased = a.erased == true || b.erased == true ? true : nil
        result.fields = merged(a.fields, b.fields) { x, y in
            var field = later(x, y)
            let options = merged(x.options ?? [], y.options ?? [], by: later)
            field.options = options.isEmpty ? nil : options
            return field
        }
        return result
    }

    /// In the same order on every device.
    private static func merged<Part: Identifiable>(_ a: [Part], _ b: [Part], by merge: (Part, Part) -> Part) -> [Part] where Part.ID == String {
        Dictionary((a + b).map { ($0.id, $0) }, uniquingKeysWith: merge).values.sorted { $0.id < $1.id }
    }

    private static func later<Part: DatabasePart>(_ a: Part, _ b: Part) -> Part { Stamped.later(Stamped(a, a.at), Stamped(b, b.at)).value }

    /// Takes back what a change did, and leaves whatever has been changed since.
    mutating func undo(from before: Database?, to after: Database, at now: Date) {
        guard let before else { return deletedAt.set(now, now) }
        if before.name.value != after.name.value, name.value == after.name.value { name.set(before.name.value, now) }
        if before.icon.value != after.icon.value, icon.value == after.icon.value { icon.set(before.icon.value, now) }
        if before.view.value != after.view.value, view.value == after.view.value { view.set(before.view.value, now) }
        if before.deletedAt.value != after.deletedAt.value { deletedAt.set(before.deletedAt.value, now) }
        Self.undo(&fields, from: before.fields, to: after.fields, at: now) { field, before, after in
            var options = field.options ?? []
            Self.undo(&options, from: before.options ?? [], to: after.options ?? [], at: now) { _, _, _ in }
            field.options = options.isEmpty ? nil : options
        }
    }

    private static func undo<Part: DatabasePart>(_ parts: inout [Part], from before: [Part], to after: [Part], at now: Date, inside: (inout Part, Part, Part) -> Void) {
        let before = Dictionary(before.map { ($0.id, $0) }) { first, _ in first }
        for new in after {
            guard let index = parts.firstIndex(where: { $0.id == new.id }) else { continue }
            let old = before[new.id]
            if let old, old.isSame(as: new) { inside(&parts[index], old, new); continue }
            guard parts[index].isSame(as: new) else { continue }
            var part = parts[index]
            if let old { part.take(old) } else { part.deleted = true }
            part.at = max(now, part.at.addingTimeInterval(0.001))
            if let old { inside(&part, old, new) }
            parts[index] = part
        }
    }
}

/// A field or a choice.
protocol DatabasePart: Codable, Hashable, Identifiable, Sendable where ID == String {
    var at: Date { get set }
    var deleted: Bool? { get set }
    /// All about it but when it changed, and what's inside it.
    func isSame(as other: Self) -> Bool
    mutating func take(_ other: Self)
}

extension Field: DatabasePart {
    func isSame(as other: Field) -> Bool { title == other.title && type == other.type && order == other.order && isDeleted == other.isDeleted }
    mutating func take(_ other: Field) { (title, type, order, deleted) = (other.title, other.type, other.order, other.deleted) }
}

extension Choice: DatabasePart {
    func isSame(as other: Choice) -> Bool { name == other.name && colorName == other.colorName && order == other.order && isDeleted == other.isDeleted && isDone == other.isDone }
    mutating func take(_ other: Choice) { (name, colorName, order, deleted, isDone) = (other.name, other.colorName, other.order, other.deleted, other.isDone) }
}

extension Merge {
    static func databaseFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(Database.self, from: a), let y = try? LibraryDisk.decoder.decode(Database.self, from: b), max(x.format, y.format) <= Database.format else { return nil }
        return try? LibraryDisk.encoder.encode(Database.merge(x, y))
    }

    static func itemFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(DatabaseItem.self, from: a), let y = try? LibraryDisk.decoder.decode(DatabaseItem.self, from: b) else { return nil }
        return try? LibraryDisk.encoder.encode(DatabaseItem.merge(x, y))
    }
}

extension String {
    /// As people compare names: capitals, accents and stray spaces aside.
    func isSame(as other: String) -> Bool {
        trimmingCharacters(in: .whitespaces).compare(other.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
