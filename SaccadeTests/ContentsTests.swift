import Forme
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import Saccade

@MainActor @Suite(.serialized) struct ContentsTests {
    private func open(_ markdown: String) async throws -> (Library, TextNote) {
        let library = Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let text = try await TextNote.open(library.createDocument(), in: library)
        text.editor.insert(markdown: markdown)
        return (library, text)
    }

    @Test func theOutlinePutsOneInAtTheCaret() async throws {
        let (library, text) = try await open("# One\n\nwords\n\n## Two")
        #expect(!text.editor.hasContents)
        DocumentOutline.insertContents(in: text.editor)
        #expect(text.editor.hasContents && text.editor.document.blocks.map(\.kind) == [.heading1, .paragraph, .heading2, .contents, .paragraph])
        await text.flush()
        let saved = try #require(try await library.disk.document(text.note.id))
        #expect(saved.blocks.contains { $0.kind == .contents })
        text.editor.run(.undo)
        #expect(!text.editor.hasContents)
    }

    @Test func theSwitchIsKeptWithTheDocument() async throws {
        let (library, text) = try await open("# One\n\n# Two")
        #expect(text.editor.floatsContents && text.editor.settings.floatingContents == nil)
        text.editor.floatContents(false)
        await text.flush()
        let saved = try await library.disk.document(text.note.id)
        #expect(saved?.settings.floatingContents == false)
        text.editor.floatContents(true)
        #expect(text.editor.settings.floatingContents == nil, "the default isn't worth keeping")
        text.editor.floatsContents = false
        text.editor.floatContents(true)
        #expect(text.editor.settings.floatingContents == true)
    }

    @Test func theDefaultIsRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        #expect(Preferences(defaults: defaults).floatingContents)
        Preferences(defaults: defaults).floatingContents = false
        #expect(!Preferences(defaults: defaults).floatingContents)
    }

    @Test func exportsListTheHeadingsButNotTheTitle() async throws {
        let (_, text) = try await open("# One\n\nwords\n\n## Two")
        text.rename("Trip")
        text.editor.insert([Block(.contents)])
        let markdown = try String(contentsOf: await text.exportMarkdown(), encoding: .utf8)
        #expect(markdown.hasPrefix("# Trip\n\n# One") && markdown.contains("- [One](#one)\n    - [Two](#two)") && !markdown.contains("[Trip]"), "\(markdown)")
        let page = try #require(PDFDocument(url: try await text.exportPDF())?.page(at: 0))
        #expect(page.annotations.count == 2)
        #expect(page.string?.components(separatedBy: "Trip").count == 2)
        #expect(!text.editor.document.blocks.contains { $0.isTitle })
    }

    @Test func thePaletteOffersOne() async throws {
        #expect(BlockCommand.insertable.contains(.turnInto(.contents)) && BlockCommand.turnInto(.contents).title == "Table of contents")
    }
}
