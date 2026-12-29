import Forme
import SwiftUI
import Testing
import UIKit
@testable import Saccade

@MainActor @Suite(.serialized) struct CodeAndListTests {
    private func open(_ blocks: [Block]) async throws -> (Library, TextNote) {
        let library = Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(blocks)
        return (library, text)
    }

    @Test func togglesLanguagesAndDatesAreSaved() async throws {
        var code = Block(.code, "let a = 1", indent: 1)
        code.language = "swift"
        let date = DateStamp("2027-01-05")!
        let (library, text) = try await open([Block(.toggle, "T"), code, Block(.paragraph, RichText([.init("5 January 2027", [.date(date)])]))])
        await text.flush()
        let saved = try #require(try await library.disk.document(text.note.id))
        #expect(saved.blocks.map(\.kind) == [.toggle, .code, .paragraph] && saved.blocks[1].language == "swift" && saved.blocks[2].text.runs[0].styles.date == date)
        let markdown = try String(contentsOf: await text.exportMarkdown(), encoding: .utf8)
        #expect(markdown.contains("- T\n\n    ```swift\n    let a = 1\n    ```\n\n5 January 2027"), "\(markdown)")
    }

    @Test func theOutlineFoldsTogglesToo() async throws {
        let (_, text) = try await open([Block(.heading1, "One"), Block(.toggle, "T"), Block(.paragraph, "a", indent: 1)])
        let blocks = text.editor.document.blocks
        #expect(text.editor.foldable == [blocks[0].id, blocks[1].id])
        #expect(text.editor.headings.map(\.title) == ["One"], "though only headings are listed")
        // Whatever it's given to show, it has to lay out.
        let outline = UIHostingController(rootView: DocumentOutline(editor: text.editor))
        #expect(outline.sizeThatFits(in: CGSize(width: 400, height: 800)).height > 100)
    }
}
