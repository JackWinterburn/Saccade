import Forme
import FormeModel
import Foundation

/// What an AI app may see and do.
struct AssistantAccess: Codable, Equatable {
    var isOn = false
    var canChange = true
    var seesDatabases = true
    var seesAllNotes = true
    /// Those chosen, and whatever is in them, when it doesn't see all notes.
    var folders: Set<UUID> = []
}

/// The one way that anything but the app's own screens reads or changes the library. It speaks in names and plain words, reads
/// and writes notes as Markdown a block at a time, records every change, and never deletes anything for good.
@MainActor
struct LibraryTools {
    struct Problem: LocalizedError, Equatable {
        let words: String
        init(_ words: String) { self.words = words }
        var errorDescription: String? { words }
    }

    let library: Library
    var access = AssistantAccess()
    /// Who's asking.
    var by = "An AI app"
    var history: AssistantHistory?
    /// The document on screen, which has the latest of what's in it.
    var openDocument: () -> TextNote? = { nil }
    var openNote: () -> UUID? = { nil }

    private var databases: Databases { library.databases }

    // MARK: What can be seen

    func canSee(_ note: Note) -> Bool {
        guard note.deletedAt == nil else { return false }
        if note.database != nil { return access.seesDatabases }
        return access.seesAllNotes || note.folder.map { canSee(folder: $0) } == true
    }

    private func canSee(folder id: UUID) -> Bool { access.seesAllNotes || library.tree.path(to: id).contains { access.folders.contains($0.id) } }

    private var notes: [Note] { library.notes.filter { $0.database == nil && canSee($0) } }
    private var seenDatabases: [Database] { access.seesDatabases ? databases.active : [] }
    private func title(_ note: UUID) -> String? { library.active.first { $0.id == note && canSee($0) }?.title }

    private func changing() throws { if !access.canChange { throw Problem("Saccade is set to let AI apps read but not change anything. The person using it can turn that on in Settings, under AI apps.") } }

    // MARK: Finding things

    /// By id, or by name if only one has it.
    private func find<T>(_ what: String, _ words: String, in all: [T], id: (T) -> UUID, name: (T) -> String) throws -> T {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if let wanted = UUID(uuidString: words), let found = all.first(where: { id($0) == wanted }) { return found }
        let found = all.filter { name($0).isSame(as: words) }
        if found.count == 1 { return found[0] }
        guard found.isEmpty else { throw Problem("There are \(found.count) \(what)s called “\(words)”. Use the id: \(found.map { id($0).uuidString }.joined(separator: ", ")).") }
        let near = all.filter { name($0).localizedCaseInsensitiveContains(words) }.prefix(8)
        throw Problem("There’s no \(what) “\(words)” that you can see." + (near.isEmpty ? "" : " Did you mean \(near.map { "“\(name($0))” (\(id($0).uuidString))" }.joined(separator: " or "))?"))
    }

    private func note(_ words: String) throws -> Note {
        // The page of an item has the item's id, and there may be nothing on it yet.
        if access.seesDatabases, let id = UUID(uuidString: words.trimmingCharacters(in: .whitespaces)), let home = databases.home(of: id), let item = databases.item(id, in: home), !item.isDeleted, databases[home]?.isDeleted == false {
            var page = library.page(of: id) ?? Note(id: id, title: item.title, kind: .document, pages: [])
            (page.database, page.title) = (home, item.title)
            return page
        }
        return try find("note", words, in: notes, id: \.id, name: \.title)
    }

    private func database(_ words: String) throws -> Database {
        guard access.seesDatabases else { throw Problem("Databases aren’t shared with AI apps. The person using Saccade can change that in Settings, under AI apps.") }
        return try find("database", words, in: seenDatabases, id: \.id, name: \.title)
    }

    private func folder(_ words: String?) throws -> UUID? {
        let all = library.tree.rows().map(\.folder).filter { canSee(folder: $0.id) }
        guard let words, !words.isEmpty else {
            if access.seesAllNotes { return nil }
            guard all.count == 1 else { throw Problem("Say which folder: \(all.map { "“\($0.name)”" }.joined(separator: ", ")).") }
            return all[0].id
        }
        return try find("folder", words, in: all, id: \.id, name: \.name).id
    }

    private func home(_ note: Note) -> String {
        if let id = note.database { return "database “\(databases[id]?.title ?? "")”" }
        return note.folder.flatMap { library.tree[$0] }.map { "folder “\($0.name)”" } ?? "Unsorted"
    }

    // MARK: Reading

    /// Everything there is, by name.
    func overview() -> String {
        var lines = ["# Folders and notes"]
        let byFolder = Dictionary(grouping: notes) { $0.folder.flatMap { library.tree[$0]?.id } }
        func list(_ notes: [Note]?, _ indent: String) {
            let notes = (notes ?? []).sorted { $0.lastEdited > $1.lastEdited }
            lines += notes.prefix(60).map { "\(indent)- \($0.title) (\($0.kind.rawValue), \($0.id.uuidString))" }
            if notes.count > 60 { lines.append("\(indent)- and \(notes.count - 60) more, which search finds") }
        }
        if access.seesAllNotes { lines.append("Unsorted"); list(byFolder[nil], "  ") }
        for row in library.tree.rows() where canSee(folder: row.folder.id) {
            let indent = String(repeating: "  ", count: row.depth)
            lines.append("\(indent)\(row.folder.name)/")
            list(byFolder[row.folder.id], indent + "  ")
        }
        if access.seesDatabases {
            lines += ["", "# Databases"] + (seenDatabases.isEmpty ? ["None yet"] : seenDatabases.map { "- \($0.title) (\($0.id.uuidString)), \(live($0).count) items. Fields: \($0.shown.map(\.name).joined(separator: ", "))" })
        }
        return lines.joined(separator: "\n")
    }

    /// Notes and items with every word of the query, those with it in their names first.
    func search(_ query: String, limit: Int = 20) throws -> String {
        let wanted = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !wanted.isEmpty else { throw Problem("Say what to search for.") }
        let ready = wanted.map(SearchText.init)
        func has(_ text: String) -> Bool { wanted.allSatisfy { text.localizedStandardContains($0) } }
        var named: [String] = [], other: [String] = []
        for note in library.notes.sorted(by: { $0.lastEdited > $1.lastEdited }) where canSee(note) {
            let line = "- \(note.title) (\(note.database == nil ? note.kind.rawValue : "page of an item"), \(note.id.uuidString), in \(home(note)))"
            if has(note.title) { named.append(line) } else if zip(wanted, ready).allSatisfy({ library.says(note.id, $1) || note.title.localizedStandardContains($0) }) { other.append(line + "\n  …\(Self.excerpt(library.words[note.id] ?? "", around: wanted))…") }
        }
        for database in seenDatabases {
            for item in live(database) {
                let line = "- \(item.title) (item, \(item.id.uuidString), in database “\(database.title)”): \(values(item, database, skipsName: true))"
                if has(item.title) { named.append(line) } else if has(database.shown.map { $0.text(item[$0.id], title: title) }.joined(separator: "\n")) { other.append(line) }
            }
        }
        let found = named + other
        guard !found.isEmpty else { return "Nothing matches “\(query)”." }
        let limit = min(max(limit, 1), 100)
        return found.prefix(limit).joined(separator: "\n") + (found.count > limit ? "\nand \(found.count - limit) more" : "")
    }

    static func excerpt(_ text: String, around wanted: [String]) -> String {
        guard let first = wanted.lazy.compactMap({ text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }).first else { return String(text.prefix(160)) }
        let start = text.index(first.lowerBound, offsetBy: -80, limitedBy: text.startIndex) ?? text.startIndex, end = text.index(first.upperBound, offsetBy: 120, limitedBy: text.endIndex) ?? text.endIndex
        return text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A document's blocks, each with a short id to change it by. Anything else as the words on its pages.
    func read(note words: String, from start: Int = 1, limit: Int = 400) async throws -> String {
        let note = try note(words), heading = "\(note.title) (\(note.kind.rawValue), \(note.id.uuidString), in \(home(note)))"
        let lines: [String]
        if note.kind.isText {
            let blocks = try await blocks(of: note)
            if blocks.isEmpty { return heading + "\nNothing is written here yet." }
            lines = blocks.map { line($0, in: blocks) }
        } else {
            guard let words = library.words[note.id], !words.isEmpty else { return heading + "\nThere are no typed words in this note. It may be handwriting, which can’t be read here." }
            let pages = words.components(separatedBy: LibraryDisk.pageBreak)
            lines = pages.count == 1 ? words.components(separatedBy: "\n") : pages.enumerated().flatMap { ["(page \($0 + 1))"] + $1.components(separatedBy: "\n") }
        }
        let first = min(max(start, 1), lines.count), last = min(first - 1 + max(limit, 1), lines.count)
        return ([heading] + lines[(first - 1)..<last]).joined(separator: "\n") + (last < lines.count ? "\nLines \(first) to \(last) of \(lines.count). Ask from \(last + 1) for more." : "")
    }

    private func blocks(of note: Note) async throws -> [Block] {
        if let open = openDocument(), open.note.id == note.id { return open.editor.document.blocks }
        return try await library.disk.document(note.id)?.blocks ?? []
    }

    static func short(_ id: UUID) -> String { String(id.uuidString.prefix(8)) }

    private func line(_ block: Block, in blocks: [Block]) -> String {
        let depth = block.indent + (block.place == nil ? 0 : 1)
        return "[\(Self.short(block.id))] " + String(repeating: "    ", count: depth) + words(block)
    }

    private func words(_ block: Block) -> String {
        switch block.kind {
        case .database:
            guard let id = block.databaseID else { return "(database)" }
            guard access.seesDatabases, let database = databases[id] else { return "(a database)" }
            return "(database “\(database.title)”, \(id.uuidString), shown as a \(block.arrangement.layout.title.lowercased()))"
        case Drawings.kind: return "(drawing)"
        case .image: return "(picture\(block.text.isEmpty ? "" : ": \(block.text.plain)"))"
        case _ where block.kind.isContainer: return "(\(block.kind.rawValue))"
        default:
            var alone = block
            (alone.place, alone.indent) = (nil, 0)
            return Markdown.write([alone]).replacingOccurrences(of: "\n", with: "\n    ")
        }
    }

    // MARK: Changing notes

    /// One thing to do to a document.
    struct Edit {
        enum Action: String, CaseIterable { case append, insertAfter = "insert_after", insertBefore = "insert_before", replace, delete }
        var action: Action
        /// The short or whole id of a block.
        var block: String?
        var markdown: String?
        /// A database to show there.
        var database: String?
    }

    func createNote(_ title: String, _ markdown: String, in folder: String?) async throws -> String {
        try changing()
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var blocks = Markdown.read(markdown)
        // The title is shown above the words already.
        if let first = blocks.first, first.kind == .heading1, first.text.plain.isSame(as: title) { blocks.removeFirst() }
        let note = try await library.createDocument(titled: title.isEmpty ? Note.untitledDocument : title, blocks, in: try self.folder(folder))
        record("Wrote “\(note.title)”", .note(NoteChange(note.id, isNew: true)))
        return "Created “\(note.title)” (\(note.id.uuidString)) in \(home(note))."
    }

    func edit(note words: String, title: String? = nil, _ edits: [Edit]) async throws -> String {
        try changing()
        let note = try note(words), title = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard note.kind.isText || edits.isEmpty else { throw Problem("“\(note.title)” is a \(note.kind.rawValue), and only documents can be written in from here.") }
        guard title != nil || !edits.isEmpty else { throw Problem("There’s nothing to change.") }
        guard title == nil || note.database == nil else { throw Problem("This is the page of an item, whose name is in its database. Change that instead.") }
        var change = NoteChange(note.id)
        if !edits.isEmpty {
            // All of them or none, so a wrong id doesn't leave half of it done.
            let (before, after) = try await rewrite(note) { blocks in for edit in edits { try apply(edit, to: &blocks) } }
            change = NoteChange(note.id, from: before, to: after)
        }
        if let title, title != note.title {
            change.titles = .init(before: note.title, after: title)
            rename(note.id, to: title)
        }
        guard !change.blocks.isEmpty || change.titles != nil else { return "That’s how it is already." }
        record("Edited “\(title ?? note.title)”", .note(change))
        return "Done. " + (try await read(note: note.id.uuidString))
    }

    private func rename(_ id: UUID, to title: String) { if let open = openDocument(), open.note.id == id { open.rename(title) } else { library.rename(id, to: title) } }

    private func apply(_ edit: Edit, to blocks: inout [Block]) throws {
        func index() throws -> Int {
            let words = edit.block?.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) ?? ""
            let found = words.count < 4 ? [] : blocks.indices.filter { blocks[$0].id.uuidString.hasPrefix(words.uppercased()) }
            guard found.count == 1 else { throw Problem("There’s no block “\(words)” in this note. Read it again for the ids as they are now.") }
            // What's in a synced block is shared with other notes, and kept apart from this one.
            guard container(of: found[0], in: blocks)?.kind != .synced else { throw Problem("Block \(words) is in a synced block, which can’t be changed from here.") }
            return found[0]
        }
        var new: [Block] = []
        if edit.action != .delete {
            if let words = edit.database { new = [.database(try database(words).id, shown: nil)] } else { new = Markdown.read(edit.markdown ?? "") }
            guard !new.isEmpty else { throw Problem("Say what to write, in markdown.") }
        }
        switch edit.action {
        case .append:
            // An empty line at the end is where someone would have started typing.
            if let last = blocks.last, last.kind == .paragraph, last.text.isEmpty, last.place == nil { blocks.removeLast() }
            blocks += new
        case .insertAfter, .insertBefore:
            let index = try index(), place = blocks[index].place
            for index in new.indices { new[index].place = place }
            blocks.insert(contentsOf: new, at: edit.action == .insertBefore ? index : end(of: index, in: blocks))
        case .replace:
            let index = try index(), old = blocks[index]
            guard !old.kind.isContainer else { throw Problem("That block holds others. Change those, or delete it and write something in its place.") }
            for index in new.indices { new[index].place = old.place; new[index].indent += old.indent }
            // The same block with other words, so that links to it and changes to it elsewhere still find it.
            new[0].id = old.id
            if new[0].kind == old.kind, old.kind.isText { new[0].props = old.props.merging(new[0].props) { $1 } }
            blocks.replaceSubrange(index...index, with: new)
        case .delete:
            let index = try index()
            blocks.removeSubrange(index..<end(of: index, in: blocks))
        }
    }

    private func container(of index: Int, in blocks: [Block]) -> Block? { blocks[index].place.flatMap { place in blocks.first { $0.id == place.container } } }

    /// Past the block, and past what's in it if it holds others.
    private func end(of index: Int, in blocks: [Block]) -> Int {
        guard blocks[index].kind.isContainer else { return index + 1 }
        return blocks[(index + 1)...].firstIndex { $0.place?.container != blocks[index].id } ?? blocks.endIndex
    }

    /// Changes a document wherever it is: on screen, or in its file.
    private func rewrite(_ note: Note, _ change: (inout [Block]) throws -> Void) async throws -> (before: [Block], after: [Block]) {
        // Not this device's own name, as what's on screen and what's in the file could then both be its latest.
        let device = "\(library.device).ai"
        if let open = openDocument(), open.note.id == note.id {
            var document = open.editor.document
            let before = document.blocks
            var blocks = before
            try change(&blocks)
            document.update(to: blocks, by: device)
            open.take(document)
            return (before, document.blocks)
        }
        var document = try await library.disk.document(note.id) ?? BlockDocument()
        let before = document.blocks
        var blocks = before
        try change(&blocks)
        document.update(to: blocks, by: device)
        try await library.write(document, to: note)
        return (before, document.blocks)
    }

    func delete(note words: String) throws -> String {
        try changing()
        let note = try note(words)
        guard note.database == nil else { throw Problem("This is the page of an item. Delete the item instead.") }
        guard openNote() != note.id else { throw Problem("“\(note.title)” is open on screen, so it can’t be deleted now.") }
        library.trash(note.id)
        record("Deleted “\(note.title)”", .note(NoteChange(note.id, isDeleted: true)))
        return "Moved “\(note.title)” to Recently deleted, where it can be put back."
    }

    // MARK: Databases

    private func live(_ database: Database) -> [DatabaseItem] { databases.items(in: database.id).values.filter { !$0.isDeleted }.sorted(by: Arrangement.inOrder) }

    private func values(_ item: DatabaseItem, _ database: Database, skipsName: Bool = false) -> String {
        database.shown.filter { !(skipsName && $0.isName) && !item[$0.id].isBlank }.map { field in
            let value = item[field.id]
            // As it's stored, since "Tomorrow" isn't a date to anyone but a person looking at it today.
            return "\(field.name): \(field.kind == .date ? value?.string ?? "" : field.text(value, title: title))"
        }.joined(separator: "; ")
    }

    private func describe(_ field: Field) -> String {
        "- \(field.name): \(field.kind?.word ?? "unknown")" + (field.kind?.hasChoices == true ? " (\(field.choices.map { $0.name + ($0.isDone == true ? " [counts as done]" : "") }.joined(separator: ", ")))" : "")
    }

    func read(database words: String, where wanted: [String: JSONValue] = [:], from start: Int = 1, limit: Int = 100) throws -> String {
        let database = try database(words)
        let filters = try wanted.map { name, value in (try field(name, in: database), Self.plain(value)) }
        let items = live(database).filter { item in
            filters.allSatisfy { field, value in
                if value.isEmpty { return item[field.id].isBlank }
                if field.kind?.hasChoices == true { return item[field.id].choiceIDs.contains { field.choice(id: $0)?.name.isSame(as: value) == true } }
                if field.kind == .date { return item[field.id]?.string?.hasPrefix(value) == true }
                return field.text(item[field.id], title: title).localizedCaseInsensitiveContains(value)
            }
        }
        var lines = ["\(database.title) (\(database.id.uuidString))", "Fields:"] + database.shown.map(describe)
        let first = max(start, 1), shown = items.dropFirst(first - 1).prefix(min(max(limit, 1), 500))
        lines.append(items.isEmpty ? "No items\(filters.isEmpty ? " yet" : " like that")." : "Items \(first) to \(first - 1 + shown.count) of \(items.count):")
        lines += shown.map { "[\($0.id.uuidString)] \(values($0, database))" + (library.page(of: $0.id) == nil ? "" : " (has a page: read_note with its id)") }
        return lines.joined(separator: "\n")
    }

    private func field(_ name: String, in database: Database) throws -> Field {
        if let field = database.field(named: name) ?? database.shown.first(where: { $0.id == name }) { return field }
        throw Problem("“\(database.title)” has no field “\(name)”. It has \(database.shown.map(\.name).joined(separator: ", ")). Use add_field to add one.")
    }

    private static func plain(_ value: JSONValue) -> String {
        switch value {
        case .null: ""
        case .bool(let value): value ? "yes" : "no"
        case .number(let value): value.formatted(.number.grouping(.never).precision(.fractionLength(0...10)).locale(Locale(identifier: "en_US_POSIX")))
        case .string(let value): value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .array(let values): values.map(plain).filter { !$0.isEmpty }.joined(separator: ", ")
        case .object: ""
        }
    }

    /// Turns names and words into fields and values, or says what's wrong with them.
    private func read(_ values: [String: JSONValue], in database: Database, addsChoices: Bool) throws -> [(field: Field, words: [String])] {
        try values.map { name, value in
            let field = try field(name, in: database), words = value.array?.map(Self.plain) ?? [Self.plain(value)], given = words.filter { !$0.isEmpty }
            guard !given.isEmpty else { return (field, []) }
            switch field.kind {
            case .choice, .choices:
                guard field.kind == .choices || given.count == 1 else { throw Problem("\(field.name) takes one choice.") }
                let unknown = given.filter { field.choice(named: $0) == nil }
                guard unknown.isEmpty || addsChoices else { throw Problem("\(field.name) has no choice “\(unknown[0])”. It has \(field.choices.map(\.name).joined(separator: ", ")). Send add_choices as true to add new ones.") }
                return (field, given)
            case nil: throw Problem("\(field.name) was made by a newer version of Saccade, and can’t be changed here.")
            case .note:
                return (field, [try note(given[0]).id.uuidString])
            default:
                guard field.value(from: given[0]) != nil else { throw Problem("“\(given[0])” isn’t \(field.kind == .number ? "a number" : "a date. Write it as 2027-01-31 or 2027-01-31T14:30"), which \(field.name) needs.") }
                return (field, [given.joined(separator: ", ")])
            }
        }
    }

    private static func value(_ words: [String], _ field: Field, _ draft: inout DatabaseDraft) -> JSONValue? {
        guard let first = words.first else { return nil }
        switch field.kind {
        case .choices: return .array(words.compactMap { draft.choice(named: $0, in: field.id) }.map(JSONValue.string))
        case .choice: return draft.choice(named: first, in: field.id).map(JSONValue.string)
        default: return field.value(from: first)
        }
    }

    struct NewField { var name: String, kind: String, choices: [String] = [] }

    private func kind(_ word: String) throws -> Field.Kind {
        guard let kind = Field.Kind.allCases.first(where: { $0.word.isSame(as: word) || $0.rawValue.isSame(as: word) || $0.title.isSame(as: word) }) else { throw Problem("There’s no kind of field called “\(word)”. There are \(Field.Kind.allCases.map(\.word).joined(separator: ", ")).") }
        return kind
    }

    func createDatabase(_ name: String, _ fields: [NewField]?) throws -> String {
        try changing()
        guard access.seesDatabases else { throw Problem("Databases aren’t shared with AI apps. The person using Saccade can change that in Settings, under AI apps.") }
        let kinds = try fields?.map { (field: $0, kind: try kind($0.kind)) }, id = UUID()
        let change = databases.create(name.trimmingCharacters(in: .whitespacesAndNewlines), id: id) { draft in
            guard let kinds else { return }
            for field in draft.database.shown { draft.deleteField(field.id) }
            for (field, kind) in kinds where !field.name.isSame(as: "name") { Self.add(field, kind, to: &draft) }
        }
        if let change { record("Made the database “\(change.after.title)”", .database(change)) }
        return try read(database: id.uuidString)
    }

    private static func add(_ field: NewField, _ kind: Field.Kind, to draft: inout DatabaseDraft) {
        let id = draft.addField(field.name, kind)
        for choice in field.choices { _ = draft.choice(named: choice, in: id) }
        // One that's called done is.
        if kind == .choice, let done = draft.database[id]?.choices.first(where: { choice in ["done", "finished", "complete", "completed"].contains { choice.name.isSame(as: $0) } }) { draft.editChoice(done.id, in: id) { $0.isDone = true } }
    }

    func addField(_ field: NewField, to words: String) throws -> String {
        try changing()
        let database = try database(words), kind = try kind(field.kind)
        guard database.field(named: field.name) == nil else { throw Problem("“\(database.title)” already has a field called “\(field.name)”.") }
        if let change = databases.change(database.id, "Add Field", { Self.add(field, kind, to: &$0) }) { record("Added the field “\(field.name)” to “\(database.title)”", .database(change)) }
        return try read(database: database.id.uuidString, limit: 1)
    }

    func addItems(_ items: [[String: JSONValue]], to words: String, addsChoices: Bool = false) throws -> String {
        try changing()
        let database = try database(words)
        guard !items.isEmpty else { throw Problem("There are no items to add.") }
        let read = try items.map { try self.read($0, in: database, addsChoices: addsChoices) }
        var ids: [UUID] = []
        let change = databases.change(database.id, items.count == 1 ? "Add Item" : "Add Items") { draft in
            for values in read {
                var new: [String: JSONValue] = [:]
                for (field, words) in values { new[field.id] = Self.value(words, field, &draft) }
                ids.append(draft.add(new))
            }
        }
        if let change { record(ids.count == 1 ? "Added “\(databases.item(ids[0], in: database.id)?.title ?? "")” to “\(database.title)”" : "Added \(ids.count) items to “\(database.title)”", .database(change)) }
        return "Added:\n" + shown(ids, in: database.id)
    }

    /// Adds what someone said in one line, understood as it is in the app.
    /// - Returns: What it's called.
    func add(line: String, to id: UUID) throws -> String {
        guard let database = databases[id], !database.isDeleted else { throw LibraryError.missingDatabase }
        let said = QuickAdd(line, for: database)
        databases.change(id, "Add Item") { _ = said.add(to: &$0) }
        return said.name
    }

    private func shown(_ ids: [UUID], in id: UUID) -> String {
        guard let database = databases[id] else { return "" }
        return ids.compactMap { databases.item($0, in: id) }.map { "[\($0.id.uuidString)] \(values($0, database))" }.joined(separator: "\n")
    }

    private func item(_ words: String, in database: Database) throws -> UUID { try find("item", words, in: live(database), id: \.id, name: \.title).id }

    func changeItems(_ changes: [(item: String, values: [String: JSONValue])], in words: String, addsChoices: Bool = false) throws -> String {
        try changing()
        let database = try database(words)
        let read = try changes.map { (try item($0.item, in: database), try self.read($0.values, in: database, addsChoices: addsChoices)) }
        let change = databases.change(database.id, "Change Items") { draft in
            for (id, values) in read { for (field, words) in values { draft.set(Self.value(words, field, &draft), field.id, of: id) } }
        }
        guard let change else { return "That’s how it is already." }
        record(read.count == 1 ? "Changed “\(databases.item(read[0].0, in: database.id)?.title ?? "")” in “\(database.title)”" : "Changed \(read.count) items in “\(database.title)”", .database(change))
        return "Now:\n" + shown(read.map(\.0), in: database.id)
    }

    func deleteItems(_ items: [String], in words: String) throws -> String {
        try changing()
        let database = try database(words), ids = try items.map { try item($0, in: database) }
        let names = ids.compactMap { databases.item($0, in: database.id)?.title }
        guard let change = databases.change(database.id, "Delete Items", { $0.delete(ids) }) else { return "There was nothing to delete." }
        record(ids.count == 1 ? "Deleted “\(names[0])” from “\(database.title)”" : "Deleted \(ids.count) items from “\(database.title)”", .database(change))
        return "Moved to Recently deleted, where they can be put back: \(names.joined(separator: ", "))."
    }

    // MARK: Taking things back

    private func record(_ summary: String, _ what: AssistantChange.What) { history?.record(AssistantChange(by: by, summary: summary, what: what)) }

    func changes() -> String {
        let changes = history?.changes.prefix(30) ?? []
        return changes.isEmpty ? "Nothing has been changed yet." : changes.map { "- \($0.summary) (\($0.id.uuidString)), \($0.at.formatted(.iso8601)), by \($0.by)\($0.state == .undone ? ", undone" : "")" }.joined(separator: "\n")
    }

    func undo(_ words: String) async throws -> String {
        guard let id = UUID(uuidString: words.trimmingCharacters(in: .whitespaces)), let change = history?.changes.first(where: { $0.id == id }) else { throw Problem("There’s no change with that id. list_changes has them.") }
        guard change.state != .undone else { return "That has been undone already." }
        try await undo(change)
        return "Undone: \(change.summary)."
    }

    /// Whoever's asking, as it's the person who undoes things in the app.
    func undo(_ change: AssistantChange) async throws {
        switch change.what {
        case .database(let change): databases.undo(change)
        case .note(let change):
            guard let note = library.notes.first(where: { $0.id == change.note }) else { throw LibraryError.missingNote }
            if change.isNew { guard openNote() != note.id else { throw Problem("“\(note.title)” is open. Close it first.") }; library.trash(note.id) }
            if change.isDeleted { library.restore(note.id) }
            if let titles = change.titles, note.title == titles.after { rename(note.id, to: titles.before) }
            if !change.blocks.isEmpty { _ = try await rewrite(note) { change.undo(in: &$0) } }
        }
        history?.mark([change.id], .undone)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Field.Kind {
    /// What it's called to an AI app.
    var word: String {
        switch self {
        case .text: "text"
        case .number: "number"
        case .choice: "choice"
        case .choices: "several choices"
        case .date: "date"
        case .tick: "tick box"
        case .link: "web link"
        case .note: "link to a note"
        }
    }
}
