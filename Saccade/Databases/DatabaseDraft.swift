import Forme
import FormeModel
import Foundation

/// A database while it's being changed. Every change to one goes through here, whoever makes it, which is what lets each be
/// undone.
struct DatabaseDraft {
    private(set) var database: Database
    private(set) var items: [UUID: DatabaseItem]
    /// Those that may have changed.
    private(set) var touched: Set<UUID> = []
    let now: Date

    init(_ database: Database, _ items: [UUID: DatabaseItem], now: Date = .now) { (self.database, self.items, self.now) = (database, items, now) }

    // MARK: Items

    private mutating func edit(_ id: UUID, _ change: (inout DatabaseItem, _ now: Date) -> Void) {
        guard items[id] != nil else { return }
        change(&items[id]!, now)
        touched.insert(id)
    }

    @discardableResult
    mutating func add(_ values: [String: JSONValue] = [:], id: UUID = UUID(), after previous: UUID? = nil) -> UUID {
        var item = DatabaseItem(id: id, at: now)
        for (field, value) in values { item.set(value, field, at: now) }
        items[id] = item
        touched.insert(id)
        if let previous { move(id, after: previous) } else {
            // Several added in the same moment stay in order.
            let last = items.values.lazy.filter { $0.id != id && !$0.isDeleted }.map(\.order).max() ?? 0
            if last >= item.order { edit(id) { $0.setOrder(last + 1, at: $1) } }
        }
        return id
    }

    mutating func set(_ value: JSONValue?, _ field: String, of id: UUID) { edit(id) { $0.set(value.isBlank ? nil : value, field, at: $1) } }
    mutating func delete(_ ids: some Sequence<UUID>) { for id in ids { edit(id) { $0.delete(at: $1) } } }
    mutating func restore(_ ids: some Sequence<UUID>) { for id in ids { edit(id) { $0.restore(at: $1) } } }
    mutating func erase(_ ids: some Sequence<UUID>) { for id in ids { edit(id) { item, _ in item.erase() } } }

    /// Puts an item right after another, or first.
    mutating func move(_ id: UUID, after previous: UUID?) {
        let others = items.values.filter { !$0.isDeleted && $0.id != id }.sorted(by: Arrangement.inOrder)
        let index = previous.flatMap { previous in others.firstIndex { $0.id == previous } }.map { $0 + 1 } ?? 0
        let before = index > 0 ? others[index - 1].order : nil, after = index < others.count ? others[index].order : nil
        let order = switch (before, after) {
        case (nil, nil): now.timeIntervalSinceReferenceDate
        case (nil, let after?): after - 1
        case (let before?, nil): before + 1
        case (let before?, let after?): (before + after) / 2
        }
        edit(id) { $0.setOrder(order, at: $1) }
    }

    /// Ticks something off, or takes that back.
    mutating func finish(_ isDone: Bool, _ id: UUID) {
        guard let field = database.progress else { return }
        if field.kind == .tick { set(.bool(isDone), field.id, of: id) } else { set((isDone ? field.done : field.choices.first { $0.isDone != true }).map { .string($0.id) }, field.id, of: id) }
    }

    mutating func undoItem(from before: DatabaseItem?, to after: DatabaseItem) { edit(after.id) { $0.undo(from: before, to: after, at: $1) } }
    mutating func undoDatabase(from before: Database?, to after: Database) { database.undo(from: before, to: after, at: now) }

    // MARK: The database

    mutating func rename(_ name: String) { if name != database.name.value { database.name.set(name, now) } }
    mutating func setIcon(_ icon: String?) { if icon != database.icon.value { database.icon.set(icon, now) } }
    mutating func setView(_ view: Arrangement) { if view != database.view.value { database.view.set(view, now) } }
    mutating func setDeleted(_ isDeleted: Bool) { if isDeleted != (database.deletedAt.value != nil) { database.deletedAt.set(isDeleted ? now : nil, now) } }

    mutating func erase() {
        database.erased = true
        database.fields = []
        items = [:]
        touched = []
    }

    // MARK: Fields

    @discardableResult
    mutating func addField(_ name: String, _ kind: Field.Kind) -> String {
        let field = Field(unused(name), kind, order: (database.shown.map(\.order).max() ?? 0) + 1, at: now)
        database.fields.append(field)
        return field.id
    }

    /// Two fields with one name couldn't be told apart.
    private func unused(_ name: String, besides id: String? = nil) -> String {
        let taken = database.shown.filter { $0.id != id }
        var result = name, count = 1
        while taken.contains(where: { $0.name.isSame(as: result) }) { count += 1; result = "\(name) \(count)" }
        return result
    }

    mutating func editField(_ id: String, _ change: (inout Field) -> Void) {
        guard let index = database.fields.firstIndex(where: { $0.id == id }) else { return }
        var field = database.fields[index]
        change(&field)
        guard field != database.fields[index] else { return }
        if !field.isSame(as: database.fields[index]) { field.at = max(now, field.at.addingTimeInterval(0.001)) }
        database.fields[index] = field
    }

    mutating func renameField(_ id: String, to name: String) {
        let name = unused(name.trimmingCharacters(in: .whitespacesAndNewlines), besides: id)
        if !name.isEmpty { editField(id) { $0.title = name } }
    }

    /// Its values stay with the items, so bringing it back brings them too.
    mutating func deleteField(_ id: String) { if id != Field.name { editField(id) { $0.deleted = true } } }

    mutating func moveField(_ id: String, before other: String?) {
        var fields = database.shown.filter { $0.id != id && !$0.isName }
        guard let field = database[id], !field.isName else { return }
        fields.insert(field, at: other.flatMap { other in fields.firstIndex { $0.id == other } } ?? fields.count)
        for (index, field) in fields.enumerated() { editField(field.id) { $0.order = Double(index + 1) } }
    }

    /// Makes another kind of field of one, with as much of what's in it as can be read that way.
    mutating func changeKind(_ id: String, to kind: Field.Kind, title: (UUID) -> String? = { _ in nil }) {
        guard let old = database[id], old.kind != kind, !old.isName else { return }
        editField(id) { $0.type = kind.rawValue }
        for item in items.values where !item[id].isBlank { set(value(from: old.text(item[id], title: title), for: id), id, of: item.id) }
    }

    /// Reads words as a field's value, making any choices that aren't there yet. Nil if they can't be read that way.
    mutating func value(from words: String, for id: String) -> JSONValue? {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let field = database[id], !words.isEmpty else { return nil }
        switch field.kind {
        case .choice: return choice(named: words, in: id).map(JSONValue.string)
        case .choices: return .array(words.split(separator: ",").compactMap { choice(named: $0.trimmingCharacters(in: .whitespaces), in: id) }.map(JSONValue.string))
        default: return field.value(from: words)
        }
    }

    // MARK: Choices

    /// Finds a choice, or adds it.
    mutating func choice(named name: String, in id: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let field = database[id], field.kind?.hasChoices == true, !name.isEmpty else { return nil }
        if let known = field.choice(named: name) { return known.id }
        // The next colour that isn't used, so that neighbours differ.
        let used = field.choices.map(\.color), colors: [BlockColor] = [.blue, .green, .orange, .purple, .pink, .yellow, .red, .brown, .gray]
        let color = colors.min { a, b in used.count { $0 == a } < used.count { $0 == b } }
        let choice = Choice(name, color, order: (field.choices.map(\.order).max() ?? -1) + 1, at: now)
        editField(id) { $0.options = ($0.options ?? []) + [choice] }
        return choice.id
    }

    mutating func editChoice(_ choice: String, in id: String, _ change: (inout Choice) -> Void) {
        let now = now
        editField(id) { field in
            guard let index = field.options?.firstIndex(where: { $0.id == choice }), let old = field.options?[index] else { return }
            var new = old
            change(&new)
            guard new != old else { return }
            new.at = max(now, new.at.addingTimeInterval(0.001))
            field.options?[index] = new
        }
    }

    mutating func moveChoice(_ choice: String, in id: String, before other: String?) {
        guard let field = database[id], let moved = field.choice(id: choice) else { return }
        var choices = field.choices.filter { $0.id != choice }
        choices.insert(moved, at: other.flatMap { other in choices.firstIndex { $0.id == other } } ?? choices.count)
        for (index, choice) in choices.enumerated() { editChoice(choice.id, in: id) { $0.order = Double(index) } }
    }
}

// MARK: - Values as words

extension Field {
    /// A value as people read it.
    func text(_ value: JSONValue?, title: (UUID) -> String? = { _ in nil }) -> String {
        guard !value.isBlank, let value else { return "" }
        switch kind {
        case .choice, .choices: return Optional(value).choiceIDs.compactMap { choice(id: $0)?.name }.joined(separator: ", ")
        case .date: return value.string.flatMap(DateStamp.init)?.brief ?? ""
        case .tick: return value.bool == true ? "Yes" : ""
        case .number: return value.number?.formatted(.number.precision(.fractionLength(0...6))) ?? ""
        case .note: return value.string.flatMap(UUID.init).flatMap(title) ?? ""
        case .text, .link, nil: return value.string ?? ""
        }
    }

    /// For kinds that don't have choices, which may have to be made first.
    func value(from words: String) -> JSONValue? {
        switch kind {
        case .text, .link: return .string(words)
        case .number:
            let style = FloatingPointFormatStyle<Double>.number
            return (Double(words) ?? (try? style.parseStrategy.parse(words))).flatMap { $0.isFinite ? .number($0) : nil }
        case .date: return (DateStamp(words) ?? DateReader().suggestions(for: words).first?.stamp).map { .string($0.stored) }
        case .tick:
            let isOff = ["no", "false", "off", "0", "n"].contains { $0.isSame(as: words) }
            return .bool(!isOff)
        case .note: return (UUID(uuidString: words) ?? NoteLink(words)?.note).map { .string($0.uuidString) }
        case .choice, .choices, nil: return nil
        }
    }
}

extension DateStamp {
    /// "Today" or "Fri 5 Jan", with the year only if it might be taken for another.
    var brief: String {
        let today = DateStamp(Date.now)
        let day: String = switch dateOnly.stored {
        case today.stored: "Today"
        case today.adding(days: 1).stored: "Tomorrow"
        case today.adding(days: -1).stored: "Yesterday"
        default:
            year == today.year || (today.adding(days: -90).stored...today.adding(days: 90).stored).contains(dateOnly.stored) ? dateOnly.date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) : dateOnly.date().formatted(.dateTime.day().month(.abbreviated).year())
        }
        return minutes == nil ? day : "\(day), \(date().formatted(date: .omitted, time: .shortened))"
    }
}
