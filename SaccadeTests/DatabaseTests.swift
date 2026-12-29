@testable import Forme
import FormeModel
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Saccade

/// What databases hold, how they're saved, and how copies from different devices come together.
@MainActor struct DatabaseTests {
    private func folder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }

    private func library(_ root: URL? = nil) -> Library { Library(localRoot: root ?? folder(), defaults: UserDefaults(suiteName: UUID().uuidString)!) }

    private func names(_ store: Databases, _ id: UUID, _ view: Arrangement = Arrangement()) throws -> [String] {
        view.items(of: try #require(store[id]), from: store.items(in: id).values).map(\.name)
    }

    // MARK: Changing and undoing

    @Test func aChangeCanBeUndoneAndDoneAgain() throws {
        let store = Databases(LibraryDisk(root: folder(), isPrivate: true)), id = UUID()
        store.create("Reading", id: id)
        let added = try #require(store.change(id, "Add") { $0.add([Field.name: .string("One")]); $0.add([Field.name: .string("Two")]) })
        #expect(try names(store, id) == ["One", "Two"])
        let again = try #require(store.undo(added))
        #expect(try names(store, id).isEmpty && store.deletedItems.isEmpty)
        store.undo(again)
        #expect(try names(store, id) == ["One", "Two"])

        // Something changed since is left as it is.
        let one = try #require(store.items(in: id).values.first { $0.name == "One" }).id
        let renamed = try #require(store.change(id, "Edit") { $0.set(.string("Uno"), Field.name, of: one); $0.set(.string("doing"), "status", of: one) })
        store.change(id, "Edit") { $0.set(.string("done"), "status", of: one) }
        store.undo(renamed)
        #expect(store.item(one, in: id)?.name == "One" && store.item(one, in: id)?["status"] == .string("done"))
    }

    @Test func fieldsAndChoicesCanBeUndone() throws {
        let store = Databases(LibraryDisk(root: folder(), isPrivate: true)), id = UUID()
        store.create("Reading", id: id)
        let before = try #require(store[id]).shown
        let change = try #require(store.change(id, "Edit") { draft in
            draft.addField("Pages", .number)
            draft.renameField("tags", to: "Subjects")
            draft.deleteField("date")
            draft.editChoice("todo", in: "status") { $0.name = "Later" }
            _ = draft.choice(named: "Paused", in: "status")
        })
        #expect(store[id]?.shown.map(\.name) == ["Name", "Status", "Subjects", "Pages"])
        #expect(store[id]?["status"]?.choices.map(\.name) == ["Later", "Doing", "Done", "Paused"])
        store.undo(change)
        #expect(store[id]?.shown.map(\.name) == before.map(\.name))
        #expect(store[id]?["status"]?.choices.map(\.name) == ["To do", "Doing", "Done"])
    }

    @Test func aFieldsKindCanChange() throws {
        let store = Databases(LibraryDisk(root: folder(), isPrivate: true)), id = UUID()
        store.create("Reading", id: id)
        var field = "", item = UUID()
        store.change(id, "Edit") { draft in
            field = draft.addField("Stage", .text)
            item = draft.add([field: .string("draft, final")])
            draft.changeKind(field, to: .choices)
        }
        #expect(store[id]?[field]?.choices.map(\.name) == ["draft", "final"] && store.item(item, in: id)?[field].choiceIDs.count == 2)
        store.change(id, "Edit") { $0.changeKind(field, to: .text) }
        #expect(store.item(item, in: id)?[field] == .string("draft, final"))
        store.change(id, "Edit") { $0.changeKind(field, to: .number) }
        #expect(store.item(item, in: id)?[field] == nil)
    }

    @Test func itemsKeepTheOrderTheyArePutIn() throws {
        let store = Databases(LibraryDisk(root: folder(), isPrivate: true)), id = UUID()
        store.create("Reading", id: id)
        var ids: [UUID] = []
        store.change(id, "Add") { draft in ids = ["a", "b", "c", "d"].map { draft.add([Field.name: .string($0)]) } }
        store.change(id, "Move") { $0.move(ids[3], after: ids[0]) }
        store.change(id, "Move") { $0.move(ids[2], after: nil) }
        #expect(try names(store, id) == ["c", "a", "d", "b"])
    }

    // MARK: Two devices

    @Test func changesFromTwoDevicesComeTogether() throws {
        let start = Date(timeIntervalSinceReferenceDate: 1000), base = Database(name: "Reading", at: start)
        var item = DatabaseItem(at: start)
        item.set(.string("Essay"), Field.name, at: start)

        var a = DatabaseDraft(base, [item.id: item], now: start + 1), b = DatabaseDraft(base, [item.id: item], now: start + 2)
        a.set(.string("doing"), "status", of: item.id)
        a.set(.string("From A"), Field.name, of: item.id)
        a.renameField("status", to: "Stage")
        let mine = a.choice(named: "history", in: "tags")
        b.set(.string("2027-01-05"), "date", of: item.id)
        b.set(.string("From B"), Field.name, of: item.id)
        b.rename("Books")
        let theirs = b.choice(named: "physics", in: "tags")
        b.editChoice("doing", in: "status") { $0.name = "Now" }

        let database = Database.merge(a.database, b.database), merged = DatabaseItem.merge(a.items[item.id]!, b.items[item.id]!)
        #expect(database == Database.merge(b.database, a.database) && merged == DatabaseItem.merge(b.items[item.id]!, a.items[item.id]!))
        #expect(database.title == "Books" && database["status"]?.name == "Stage" && database["status"]?.choice(id: "doing")?.name == "Now")
        #expect(Set(database["tags"]?.choices.map(\.id) ?? []) == Set([mine, theirs].compactMap(\.self)))
        // Different fields are both kept, and of the same one the later.
        #expect(merged["status"] == .string("doing") && merged["date"] == .string("2027-01-05") && merged.name == "From B")
    }

    @Test func whatWasDoneLastStandsEvenIfAnotherClockIsAhead() {
        var item = DatabaseItem()
        item.set(.string("ahead"), Field.name, at: .now + 3600)
        let theirs = item
        item.set(.string("mine"), Field.name, at: .now)
        #expect(DatabaseItem.merge(item, theirs).name == "mine")
    }

    @Test func deletedForGoodStaysDeleted() async throws {
        let disk = LibraryDisk(root: folder(), isPrivate: true), store = Databases(disk), id = UUID()
        store.create("Reading", id: id)
        var item = UUID()
        store.change(id, "Add") { item = $0.add([Field.name: .string("Essay")]) }
        await store.flush()
        let offline = try #require(try await disk.item(item, in: id)), old = try #require(try await disk.database(id))
        store.change(id, "Delete") { $0.erase([item]) }
        await store.flush()
        #expect(try await disk.save([offline], in: id).first?.isDeleted == true)
        store.change(id, "Delete") { $0.erase() }
        await store.flush()
        #expect(try await disk.save(old).erased == true && store[id] == nil)
    }

    // MARK: On disk

    @Test func databasesAreReadBackAndSeeOtherDevicesChanges() async throws {
        let root = folder(), first = Databases(LibraryDisk(root: root, isPrivate: true)), second = Databases(LibraryDisk(root: root, isPrivate: true)), id = UUID()
        first.create("Reading", id: id)
        var item = UUID()
        first.change(id, "Add") { item = $0.add([Field.name: .string("Essay"), "date": .string("2027-01-05")]) }
        await first.flush()
        await second.reload()
        #expect(try names(second, id) == ["Essay"] && second.isLoaded)

        // Neither has seen the other's change when it makes its own.
        second.change(id, "Edit") { $0.set(.string("Long essay"), Field.name, of: item) }
        await second.flush()
        first.change(id, "Edit") { $0.set(.string("done"), "status", of: item) }
        await first.flush()
        await first.reload()
        await second.reload()
        for store in [first, second] { #expect(store.item(item, in: id)?.name == "Long essay" && store.item(item, in: id)?["status"] == .string("done")) }
    }

    @Test func aFileFromANewerVersionIsNotWrittenOver() async throws {
        let root = folder(), disk = LibraryDisk(root: root, isPrivate: true)
        var database = Database(name: "Later")
        try await disk.save(database)
        let url = root.appending(path: "databases/\(database.id.uuidString)/database.json")
        database.format = Database.format + 1
        try LibraryDisk.encoder.encode(database).write(to: url)
        let before = try Data(contentsOf: url)
        database.format = Database.format
        await #expect(throws: LibraryError.self) { try await disk.save(database) }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func movingTheLibraryTakesDatabasesAlong() async throws {
        let old = LibraryDisk(root: folder(), isPrivate: true), new = LibraryDisk(root: folder(), isPrivate: true), store = Databases(old), id = UUID()
        store.create("Reading", id: id) { $0.add([Field.name: .string("Essay")]) }
        await store.flush()
        for _ in 0..<2 { _ = try await new.absorb(old, included: [:]) }
        let moved = Databases(new)
        await moved.reload()
        #expect(moved.active.map(\.title) == ["Reading"])
        #expect(try names(moved, id) == ["Essay"])
    }

    @Test func manyItemsAreQuick() async throws {
        let store = Databases(LibraryDisk(root: folder(), isPrivate: true)), id = UUID()
        store.create("Many", id: id) { draft in for index in 0..<2000 { draft.add([Field.name: .string("Item \(index)"), "status": .string(["todo", "doing", "done"][index % 3])]) } }
        var view = Arrangement()
        view.sort = .init(field: Field.name, isDescending: true)
        view.filters = [ItemFilter("status", .isAny, .array([.string("done")]))]
        let clock = ContinuousClock(), database = try #require(store[id]), items = store.items(in: id)
        #expect(view.items(of: database, from: items.values).first?.name == "Item 1997")
        #expect(clock.measure { _ = view.items(of: database, from: items.values) } < .milliseconds(250))
        #expect(clock.measure { store.change(id, "Add") { $0.add() } } < .milliseconds(100))
        await store.flush()
    }

    // MARK: Showing

    @Test func itemsAreFilteredAndSorted() throws {
        let today = try #require(DateStamp("2027-01-06")), start = Date(timeIntervalSinceReferenceDate: 0)
        var draft = DatabaseDraft(Database(name: "Work", at: start), [:], now: start)
        let made = draft.choice(named: "physics", in: "tags"), physics = try #require(made)
        draft.add([Field.name: .string("Item 10"), "status": .string("done"), "date": .string("2027-01-06")])
        draft.add([Field.name: .string("Item 9"), "status": .string("todo"), "date": .string("2027-01-05T09:00"), "tags": .array([.string(physics)])])
        draft.add([Field.name: .string("Item 11"), "status": .string("doing")])
        func names(_ edit: (inout Arrangement) -> Void) -> [String] {
            var view = Arrangement()
            edit(&view)
            return view.items(of: draft.database, from: draft.items.values, today: today).map(\.name)
        }
        #expect(names { _ in } == ["Item 10", "Item 9", "Item 11"])
        #expect(names { $0.sort = .init(field: Field.name) } == ["Item 9", "Item 10", "Item 11"])
        #expect(names { $0.sort = .init(field: "status", isDescending: true) } == ["Item 10", "Item 11", "Item 9"])
        // Without a date it's last either way.
        #expect(names { $0.sort = .init(field: "date") } == ["Item 9", "Item 10", "Item 11"])
        #expect(names { $0.sort = .init(field: "date", isDescending: true) } == ["Item 10", "Item 9", "Item 11"])
        #expect(names { $0.filters = [ItemFilter("status", .isNone, .array([.string("done")]))] } == ["Item 9", "Item 11"])
        #expect(names { $0.filters = [ItemFilter("tags", .isAny, .array([.string(physics)]))] } == ["Item 9"])
        #expect(names { $0.filters = [ItemFilter("date", .isPast)] } == ["Item 9"])
        #expect(names { $0.filters = [ItemFilter("date", .isToday)] } == ["Item 10"])
        #expect(names { $0.filters = [ItemFilter("date", .isThisWeek)] } == ["Item 10", "Item 9"])
        #expect(names { $0.filters = [ItemFilter(Field.name, .contains, .string("1"))] } == ["Item 10", "Item 11"])
        // One about a field that has gone, or still being filled in, hides nothing.
        #expect(names { $0.filters = [ItemFilter("gone", .isFilled), ItemFilter("status", .isAny)] }.count == 3)

        var view = Arrangement()
        view.filters = [ItemFilter("tags", .isAny, .array([.string(physics)])), ItemFilter("status", .isAny, .array([.string("doing"), .string("todo")]))]
        #expect(view.suggestions(in: draft.database) == ["tags": .array([.string(physics)]), "status": .string("doing")])
    }

    @Test func howItIsShownSurvivesBeingStored() throws {
        var view = Arrangement(.board)
        view.sort = .init(field: "date", isDescending: true)
        view.filters = [ItemFilter("tags", .isAny, .array([.string("a")]))]
        view.hidden = ["status"]
        view.widths = ["name": 240]
        #expect(Arrangement(view.stored) == view)
        // Something only a newer version knows is left out, and the rest is kept.
        #expect(Arrangement(.object(["layout": .string("timeline"), "hidden": .array([.string("status")]), "filters": .array([.object(["test": .string("odd")])])])) == { var view = Arrangement(); view.hidden = ["status"]; return view }())
    }

    // MARK: Adding a line

    @Test(arguments: [
        ("Lab report fri #physics", "Lab report", "2027-01-08", ["physics"]),
        ("Lab report #physics by Friday", "Lab report", "2027-01-08", ["physics"]),
        ("Call Sam tomorrow at 3pm", "Call Sam", "2027-01-07T15:00", []),
        ("Buy sun cream", "Buy sun cream", nil, []),
        ("Read chapter 3", "Read chapter 3", nil, []),
        ("March", "March", nil, []),
        ("Plan the march", "Plan the march", nil, []),
        ("Start now", "Start now", nil, []),
        ("Essay 3 March #doing", "Essay", "2027-03-03", ["Doing"]),
        ("Essay on 2027-02-01", "Essay", "2027-02-01", []),
        ("Meeting next tuesday 14:30", "Meeting", "2027-01-12T14:30", []),
        ("friday", "friday", nil, []),
        ("C# and #", "C# and #", nil, []),
    ] as [(String, String, String?, [String])])
    func aLineBecomesAnItem(line: String, name: String, date: String?, choices: [String]) throws {
        let now = try #require(DateStamp("2027-01-06")).date(), reader = DateReader(now: now, locale: Locale(identifier: "en_GB"))
        let add = QuickAdd(line, for: Database(name: "Work"), reader: reader)
        var draft = DatabaseDraft(Database(name: "Work"), [:])
        let id = add.add(to: &draft), item = try #require(draft.items[id])
        #expect(add.name == name && item.name == name && item["date"]?.string == date)
        let said = ["status", "tags"].flatMap { field in item[field].choiceIDs.compactMap { draft.database[field]?.choice(id: $0)?.name } }
        #expect(said == choices)
    }

    @Test func whatALineSaysCanBeTurnedDown() {
        let database = Database(name: "Work"), first = QuickAdd("Enjoy the sun #1 today", for: database)
        #expect(first.parts.count == 2)
        let second = QuickAdd("Enjoy the sun #1 today", for: database, ignoring: ["#1", "today"])
        #expect(second.parts.isEmpty && second.name == "Enjoy the sun #1 today")
    }

    @Test func whatALineSaysGoesBeforeTheFilter() throws {
        var draft = DatabaseDraft(Database(name: "Work"), [:])
        let made = draft.choice(named: "physics", in: "tags"), physics = try #require(made)
        let id = QuickAdd("Essay #history #done", for: draft.database).add(to: &draft, with: ["status": .string("todo"), "tags": .array([.string(physics)])])
        let item = try #require(draft.items[id])
        #expect(item["status"] == .string("done") && item["tags"].choiceIDs.compactMap { draft.database["tags"]?.choice(id: $0)?.name } == ["physics", "history"])
    }

    // MARK: In the library

    @Test func documentsSayWhichDatabasesTheyShow() async throws {
        let library = library(), id = UUID()
        library.databases.create("Reading", id: id)
        let note = try await library.createDocument(titled: "Plan", [Block.database(id, shown: Arrangement(.list))], in: nil)
        #expect(library.showing(database: id).map(\.id) == [note.id])
        await library.databases.flush()

        let again = Library(localRoot: library.disk.root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await again.reload()
        #expect(again.showing(database: id).map(\.id) == [note.id] && again.databases[id]?.title == "Reading")
    }

    @Test func anItemsPageIsNotAmongTheNotes() async throws {
        let library = library()
        var page = Note(title: "Essay", kind: .document, pages: [])
        page.database = UUID()
        await library.save(page).value
        #expect(library.active.isEmpty && library.page(of: page.id)?.title == "Essay" && library.notes(in: .unsorted).isEmpty)
    }
}

/// Databases on screen, in a document.
@MainActor @Suite(.serialized)
struct DatabaseScreenTests {
    @Test func aFieldThatsDoneLeavesTheDocumentAlone() {
        let editor = BlockEditor(BlockDocument([Block(.paragraph, "Above")]), device: "test"), controller = UIViewController(), field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 30))
        controller.view.addSubview(field)
        let held = HeldView(controller)
        editor.headerView = (held, { _ in 60 })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 900)), host = BlockEditorHost(editor.view)
        host.frame = window.bounds
        window.addSubview(host)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        #expect(field.becomeFirstResponder())
        field.resignFirstResponder()
        #expect(!field.isFirstResponder && !editor.view.isFirstResponder)
        #expect(field.becomeFirstResponder())
        editor.focus()
        #expect(editor.view.isFirstResponder)
    }

    /// Keys pressed while the new item was being drawn used to go missing.
    @Test func whatIsTypedStraightAfterReturnIsKept() {
        var added: [String] = [], text = "", ended = 0
        let line = LineField(text: Binding { text } set: { text = $0 }, prompt: "") { added += $0 } onEnd: { ended += 1 }
        let coordinator = line.makeCoordinator(), field = UITextField()
        field.delegate = coordinator
        field.text = "Buy paper "
        #expect(!coordinator.textFieldShouldReturn(field) && added == ["Buy paper"] && field.text == "" && text == "")
        field.insertText("N")
        coordinator.changed(field)
        #expect(field.text == "N" && text == "N")
        #expect(!coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: 1, length: 0), replacementString: "ote\n\nAnother\n") && added == ["Buy paper", "Note", "Another"] && field.text == "")
        #expect(coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "one line"))
        // Lines pasted in the middle of one keep both its ends.
        (added, field.text) = ([], "Buy paper")
        #expect(!coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: 4, length: 0), replacementString: "pens\nInk\nblue ") && added == ["Buy pens", "Ink", "blue paper"])
        coordinator.textFieldDidEndEditing(field)
        #expect(ended == 1)
    }
}
