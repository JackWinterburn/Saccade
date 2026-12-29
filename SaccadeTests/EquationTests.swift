import Forme
import PDFKit
import Testing
import UIKit
@testable import Saccade

@MainActor @Suite(.serialized) struct EquationTests {
    @Test func areSavedFoundAndExported() async throws {
        let library = Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(markdown: "Energy $E=mc^2$ costs $5 or $6.\n\n$$\n\\zeta(s) = \\sum_{n=1}^\\infty n^{-s}\n$$")
        await text.flush()
        let saved = try #require(try await library.disk.document(text.note.id))
        #expect(saved.blocks.contains { $0.kind == .equation } && saved.blocks[0].text.runs.compactMap(\.equations) == [["E=mc^2"]])
        #expect(library.words[text.note.id]?.contains("mc^2") == true && library.words[text.note.id]?.contains("\\zeta") == true)
        let markdown = try String(contentsOf: await text.exportMarkdown(), encoding: .utf8)
        #expect(markdown.contains("Energy $E=mc^2$ costs \\$5 or \\$6.") && markdown.contains("$$\n\\zeta(s)"), "\(markdown)")
        #expect(PDFDocument(url: try await text.exportPDF())?.pageCount == 1)
    }

    @Test func areInTheMenus() {
        #expect(BlockCommand.insertable.contains(.turnInto(.equation)) && BlockCommand.insertable.contains(.inlineEquation))
        for command in [BlockCommand.turnInto(.equation), .inlineEquation] { #expect(UIImage(systemName: command.symbol) != nil) }
    }
}
