import Forme
import Testing
import UIKit
@testable import Saccade

@MainActor struct PageStyleTests {
    private func library(_ defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!, root: URL? = nil) -> Library {
        Library(localRoot: root ?? .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: defaults)
    }

    @Test func newDocumentsStartWithTheChosenStyle() async throws {
        let library = library()
        library.pageStyle = PageStyle()
        let before = try await library.createDocument()
        #expect(try await library.disk.document(before.id) == nil, "nothing to write down")
        (library.pageStyle.font, library.pageStyle.isSmall, library.pageStyle.isWide) = (.serif, true, true)
        let blank = try await library.createDocument(), filled = try await library.createDocument(titled: "Filled", [Block(.paragraph, "Words")], in: nil)
        library.pageStyle = PageStyle()
        for note in [blank, filled] {
            let style = try await TextNote.open(note, in: library).editor.pageStyle
            #expect(style.font == .serif && style.isSmall && style.isWide, "a later change leaves it alone")
        }
        #expect(try await TextNote.open(before, in: library).editor.pageStyle == PageStyle())
        #expect(try await library.disk.document(filled.id)?.blocks.map(\.text.plain) == ["Words"])
    }

    @Test func theChoiceForNewDocumentsIsRemembered() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        #expect(library(defaults).pageStyle.font == .serif, "until one is chosen")
        library(defaults).pageStyle = PageStyle()
        #expect(library(defaults).pageStyle == PageStyle(), "the standard one can be chosen too")
        let first = library(defaults)
        (first.pageStyle.font, first.pageStyle.isWide) = (.mono, true)
        let again = library(defaults).pageStyle
        #expect(again.font == .mono && again.isWide && !again.isSmall)
    }

    @Test func aStyleIsSavedAndReachesOtherDevices() async throws {
        let here = library(), note = try await here.createDocument(), mine = try await TextNote.open(note, in: here)
        mine.editor.insert(markdown: "words")
        await mine.flush()
        let there = library(root: here.disk.root)
        await there.reload()
        let theirs = try await TextNote.open(try #require(there.notes.first), in: there)
        mine.editor.pageStyle.font = .serif
        theirs.editor.pageStyle.isSmall = true
        await mine.flush()
        await theirs.flush()
        await mine.reloadFromDisk()
        for editor in [mine.editor, theirs.editor] { #expect(editor.pageStyle.font == .serif && editor.pageStyle.isSmall && !editor.pageStyle.isWide) }
        #expect(PageStyle(mine.printed.settings) == mine.editor.pageStyle, "and paper")
    }

    @Test func theWordCountReads() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(), in: library)
        #expect(WordCountLine.text(text.editor).title == "0 words" && WordCountLine.text(text.editor).detail == "0 characters")
        text.editor.insert(markdown: "word")
        #expect(WordCountLine.text(text.editor).title == "1 word" && WordCountLine.text(text.editor).detail == "4 characters, 1 min read")
        text.editor.insert(markdown: String(repeating: " word", count: 1499))
        #expect(WordCountLine.text(text.editor).title == "\(1500.formatted()) words" && WordCountLine.text(text.editor).detail.hasSuffix(", 7 min read"))
    }
}
