import Forme
import FormeModel
import Foundation
import Testing
import UIKit
@testable import Saccade

@MainActor struct AssistantTests {
    private let library = Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    private let history = AssistantHistory(nil)

    private func tools(_ access: AssistantAccess = AssistantAccess(), open: TextNote? = nil) -> LibraryTools {
        LibraryTools(library: library, access: access, by: "Tester", history: history, openDocument: { open }, openNote: { open?.note.id })
    }

    private func words(_ id: UUID) async throws -> [String] { try #require(try await library.disk.document(id)).blocks.map(\.text.plain) }
    private func problem(_ work: () async throws -> String) async -> String {
        do { return "no problem: " + (try await work()) } catch { return error.localizedDescription }
    }

    // MARK: Notes

    @Test func aNoteIsWrittenReadAndRefinedABlockAtATime() async throws {
        let tools = tools()
        _ = try await tools.createNote("Rivers", "# Rivers\n\nThey run.\n\n- Severn\n- Wye", in: nil)
        let note = try #require(library.active.first)
        #expect(try await words(note.id) == ["They run.", "Severn", "Wye"], "its title isn't written twice")
        let read = try await tools.read(note: "rivers"), ids = try #require(try await library.disk.document(note.id)).blocks.map { LibraryTools.short($0.id) }
        #expect(read.hasSuffix("[\(ids[0])] They run.\n[\(ids[1])] - Severn\n[\(ids[2])] - Wye"), "\(read)")
        _ = try await tools.edit(note: "Rivers", title: "Rivers of Wales", [
            .init(action: .replace, block: ids[0], markdown: "They **flow**."), .init(action: .insertAfter, block: "[\(ids[1])]", markdown: "- Usk\n- Taff"), .init(action: .delete, block: ids[2]), .init(action: .append, markdown: "## Lakes")
        ])
        #expect(try await words(note.id) == ["They flow.", "Severn", "Usk", "Taff", "Lakes"])
        #expect(library.active.first?.title == "Rivers of Wales" && library.search("taff").count == 1)
        #expect(try #require(try await library.disk.document(note.id)).blocks[0].id.uuidString.hasPrefix(ids[0]), "links to it still find it")
        #expect(history.changes.map(\.summary) == ["Edited “Rivers of Wales”", "Wrote “Rivers”"] && history.changes[0].by == "Tester" && history.changes[0].target == note.id)
    }

    @Test func aWrongEditChangesNothing() async throws {
        let note = try await library.createDocument(titled: "Plan", [Block(.paragraph, "One")], in: nil)
        let said = await problem { try await tools().edit(note: "Plan", [.init(action: .append, markdown: "Two"), .init(action: .delete, block: "FFFFFFFF")]) }
        #expect(said.contains("There’s no block"))
        #expect(try await words(note.id) == ["One"] && history.changes.isEmpty)
        #expect(await problem { try await tools().read(note: "Pla") }.contains("Did you mean “Plan”"))
    }

    @Test func undoingLeavesWhatWasChangedSince() async throws {
        let note = try await library.createDocument(titled: "Plan", [Block(.paragraph, "One"), Block(.paragraph, "Two"), Block(.paragraph, "Three")], in: nil)
        let blocks = try #require(try await library.disk.document(note.id)).blocks
        _ = try await tools().edit(note: "Plan", [.init(action: .replace, block: LibraryTools.short(blocks[0].id), markdown: "1"), .init(action: .delete, block: LibraryTools.short(blocks[1].id)), .init(action: .replace, block: LibraryTools.short(blocks[2].id), markdown: "3")])
        var document = try #require(try await library.disk.document(note.id)), mine = document.blocks
        #expect(mine.map(\.text.plain) == ["1", "3"])
        mine[1].text = "3, my way"
        document.update(to: mine, by: library.device)
        try await library.write(document, to: note)
        _ = try await tools().undo(history.changes[0].id.uuidString)
        #expect(try await words(note.id) == ["One", "Two", "3, my way"])
        #expect(history.changes[0].state == .undone && history.new.isEmpty)
        #expect(try await tools().undo(history.changes[0].id.uuidString).contains("already"))
    }

    @Test func anOpenDocumentIsChangedOnScreen() async throws {
        let note = try await library.createDocument(titled: "Open", [Block(.paragraph, "Before")], in: nil), text = try await TextNote.open(note, in: library)
        text.editor.change(text.editor.document.blocks[0].id) { $0.text = "Typed just now" }
        _ = try await tools(open: text).edit(note: "Open", [.init(action: .append, markdown: "Added")])
        #expect(text.editor.document.blocks.map(\.text.plain) == ["Typed just now", "Added"])
        #expect(await problem { try tools(open: text).delete(note: "Open") }.contains("open on screen"))
        await text.close()
        #expect(try await words(note.id) == ["Typed just now", "Added"])
        #expect(try tools().delete(note: "Open").contains("Recently deleted") && library.active.isEmpty)
        try await tools().undo(history.changes[0])
        #expect(library.active.map(\.title) == ["Open"])
    }

    // MARK: Databases

    @Test func itemsAreAddedChangedAndFoundByName() throws {
        let tools = tools()
        _ = try tools.createDatabase("Coursework", [.init(name: "Status", kind: "choice", choices: ["To do", "Done"]), .init(name: "Due", kind: "date"), .init(name: "Marks", kind: "number"), .init(name: "Topics", kind: "several choices")])
        let added = try tools.addItems([["Name": .string("Essay"), "status": .string("to do"), "Due": .string("2027-01-31"), "Topics": .array([.string("History")])], ["Name": .string("Lab report"), "Marks": .number(12.5)]], to: "coursework", addsChoices: true)
        #expect(added.contains("Name: Essay; Status: To do; Due: 2027-01-31; Topics: History") && added.contains("Name: Lab report; Marks: 12.5"), "\(added)")
        #expect(throws: LibraryTools.Problem("Status has no choice “Doing”. It has To do, Done. Send add_choices as true to add new ones.")) { try tools.changeItems([("Essay", ["Status": .string("Doing")])], in: "Coursework") }
        #expect(throws: LibraryTools.Problem.self) { try tools.addItems([["Name": .string("X"), "Due": .string("whenever")]], to: "Coursework") }
        #expect(throws: LibraryTools.Problem.self) { try tools.addItems([["Title": .string("X")]], to: "Coursework") }
        #expect(try tools.changeItems([("Essay", ["Status": .string("Done"), "Due": .null])], in: "Coursework").contains("Name: Essay; Status: Done; Topics: History"))
        #expect(try tools.read(database: "Coursework", where: ["Status": .string("done")]).contains("Items 1 to 1 of 1") && tools.search("history").contains("Essay"))
        let database = try #require(library.databases.active.first)
        #expect(database.field(named: "Status")?.choices.map { $0.isDone == true } == [false, true])
        _ = try tools.deleteItems(["Lab report"], in: "Coursework")
        #expect(try !tools.read(database: "Coursework").contains("Lab report") && library.databases.items(in: database.id).count == 2, "it's only in Recently deleted")
    }

    @Test func undoingPutsItemsBack() async throws {
        let tools = tools()
        _ = try tools.createDatabase("Tasks", nil)
        _ = try tools.addItems([["Name": .string("Call Sam"), "Status": .string("To do")]], to: "Tasks", addsChoices: true)
        _ = try tools.changeItems([("Call Sam", ["Name": .string("Call Alex"), "Status": .null])], in: "Tasks")
        try await tools.undo(history.changes[0])
        #expect(try tools.read(database: "Tasks").contains("Name: Call Sam; Status: To do"))
        try await tools.undo(history.changes[1])
        #expect(try tools.read(database: "Tasks").contains("No items yet"))
    }

    // MARK: What's allowed

    @Test func onlyChosenFoldersCanBeSeen() async throws {
        let work = library.createFolder("Work", in: nil), inside = library.createFolder("Inside", in: work.id), home = library.createFolder("Home", in: nil)
        _ = try await library.createDocument(titled: "Mine", [Block(.paragraph, "secret heron")], in: home.id)
        _ = try await library.createDocument(titled: "Theirs", [Block(.paragraph, "public heron")], in: inside.id)
        _ = library.databases.create("Hidden")
        let tools = tools(AssistantAccess(canChange: false, seesDatabases: false, seesAllNotes: false, folders: [work.id]))
        #expect(try tools.search("heron").contains("Theirs") && !tools.search("heron").contains("Mine"))
        let all = tools.overview()
        #expect(all.contains("Theirs") && !all.contains("Mine") && !all.contains("Home") && !all.contains("Hidden"))
        let mine = try #require(library.active.first { $0.title == "Mine" })
        #expect(await problem { try await tools.read(note: mine.id.uuidString) }.contains("There’s no note"))
        #expect(await problem { try tools.read(database: "Hidden") }.contains("aren’t shared"))
        #expect(await problem { try await tools.createNote("New", "words", in: "Work") }.contains("not change anything"))
    }

    // MARK: Talking

    private func ask(_ json: String, _ access: AssistantAccess = AssistantAccess()) async -> JSONValue? {
        let tools = tools(access)
        return await AssistantProtocol { _ in tools }.answer(Data(json.utf8), by: "Tester")
    }

    @Test func itSpeaksTheProtocol() async throws {
        let hello = try #require(await ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)?.object?["result"]?.object)
        #expect(hello["protocolVersion"]?.string == "2025-06-18" && hello["serverInfo"]?.object?["name"]?.string == "saccade")
        #expect(await ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        let all = await ask(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)?.object?["result"]?.object?["tools"]?.array
        #expect(all?.count == AssistantTool.allCases.count && all?.allSatisfy { $0.object?["inputSchema"]?.object?["type"]?.string == "object" } == true)
        let some = await ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#, AssistantAccess(canChange: false))?.object?["result"]?.object?["tools"]?.array
        #expect(some?.compactMap { $0.object?["name"]?.string } == ["search", "list_library", "read_note", "read_database", "list_changes"])
        let made = await ask(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"create_note","arguments":{"title":"Hello","markdown":"There"}}}"#)?.object?["result"]?.object
        #expect(made?["isError"] == nil && library.active.map(\.title) == ["Hello"])
        let wrong = await ask(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"read_note","arguments":{}}}"#)?.object?["result"]?.object
        #expect(wrong?["isError"]?.bool == true)
        #expect(await ask(#"{"jsonrpc":"2.0","id":5,"method":"nonsense"}"#)?.object?["error"]?.object?["code"]?.number == -32601)
        #expect(await ask("nonsense")?.object?["error"]?.object?["code"]?.number == -32700)
    }

    @Test func theServerWantsItsKeyAndTurnsAwayWebPages() async throws {
        let tools = tools(), server = AssistantServer(key: "right") { _ in tools }
        defer { server.stop() }
        server.start(port: 0)
        for _ in 0..<100 { if case .on = server.state { break }; try await Task.sleep(for: .milliseconds(20)) }
        guard case .on(let port) = server.state else { Issue.record("\(server.state)"); return }
        func send(_ key: String?, _ headers: [String: String] = [:], method: String = "POST", body: String = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#) async throws -> (Int, String, HTTPURLResponse) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
            request.httpMethod = method
            if method == "POST" { request.httpBody = Data(body.utf8) }
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request), http = try #require(response as? HTTPURLResponse)
            return (http.statusCode, String(decoding: data, as: UTF8.self), http)
        }
        #expect(try await send("right").0 == 200)
        let (wrong, none) = (try await send("wrong").0, try await send(nil).0)
        #expect(wrong == 401 && none == 401)
        #expect(try await send("right", ["Origin": "https://example.com"]).0 == 403)
        #expect(try await send("right", method: "GET").0 == 405)
        #expect(try await send("right", body: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).0 == 202)
        let hello = try await send("right", body: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"claude-code"}}}"#)
        #expect(hello.2.value(forHTTPHeaderField: "Mcp-Session-Id") != nil)
        // Long enough to come in several pieces.
        let long = String(repeating: "word ", count: 40_000)
        #expect(try await send("right", body: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"create_note","arguments":{"title":"Long","markdown":"\#(long)"}}}"#).1.contains("Created"))
    }

    @Test func requestsArePutTogetherFromPieces() {
        var reader = HTTPRequest.Reader(), done: HTTPRequest?
        for byte in Data("POST /mcp?x HTTP/1.1\r\nHost: localhost:1\r\ncontent-length: 5\r\n\r\nhello".utf8) { if case .done(let request) = reader.take(Data([byte])) { done = request } }
        #expect(done?.method == "POST" && done?.path == "/mcp" && done?["host"] == "localhost:1" && done?.body == Data("hello".utf8))
        func status(_ text: String) -> Int? { var reader = HTTPRequest.Reader(); if case .bad(let status) = reader.take(Data(text.utf8)) { return status } else { return nil } }
        #expect(status("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n") == 413 && status("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == 400 && status("nonsense\r\n\r\n") == 400)
    }

    // MARK: Remembering and searching

    @Test func changesAreKept() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/changes.json"), first = AssistantHistory(url)
        let note = try await library.createDocument(titled: "Kept", in: nil)
        first.record(AssistantChange(by: "Tester", summary: "Edited", what: .note(NoteChange(note.id, from: [Block(.paragraph, "a")], to: []))))
        first.mark([first.changes[0].id], .kept)
        let again = AssistantHistory(url)
        #expect(again.changes.count == 1 && again.changes[0].state == .kept && again.new.isEmpty && again.changes[0].target == note.id)
    }

    @Test func pagesAndPDFsCanBeSearched() async throws {
        var note = try await library.createNotebook()
        let content = PageContent(items: [Item(kind: .text, frame: .zero, text: "Café kingfisher")])
        try await library.disk.write(LibraryDisk.encoder.encode(content), page: PageFile(page: note.pages[0].id, kind: .content), note: note.id)
        note.modifiedAt = Date()
        await library.save(note).value
        let pdf = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 300)).writePDF(to: pdf) { context in
            for words in ["osprey nests", "heron wades"] { context.beginPage(); (words as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: nil) }
        }
        let paper = try await library.importPDF(pdf)
        await library.readPages()
        #expect(library.search("cafe KING").map(\.id) == [note.id] && library.search("osprey").map(\.id) == [paper.id])
        let read = try await tools().read(note: paper.id.uuidString)
        #expect(read.contains("(page 2)\nheron wades"), "\(read)")
        try await library.disk.delete(paper.id)
        #expect(!FileManager.default.fileExists(atPath: LibraryDisk.keptWords(paper.id).path), "nothing of it is left behind")
    }
}
