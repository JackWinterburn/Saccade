import Forme
import Testing
import UIKit
@testable import Saccade

@MainActor struct CommandTests {
    private func library(_ defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!) -> Library {
        Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: defaults)
    }

    // MARK: Shortcuts

    @Test func noTwoActionsShareAShortcut() {
        // While reading, letters mean something else than they do for the tools, and the two are never on offer together.
        let reading = AppAction.all(in: .reading).compactMap(\.shortcut), rest = AppAction.allCases.filter { $0.group != .reading }.compactMap(\.shortcut)
        #expect(Set(reading).count == reading.count)
        #expect(Set(rest).count == rest.count)
    }

    @Test func shortcutsKeepClearOfTheSystemAndOfDocuments() {
        #expect(FormatMenu.entries.first { $0.command == .link }?.shortcut?.label == "⇧⌘K", "⌘K is the palette, so links have moved")
        #expect(FormatMenu.entries.first { $0.command == .turnInto(.code) }?.shortcut?.label == "⌥⌘8" && FormatMenu.entries.first { $0.command == .turnInto(.callout) }?.shortcut?.label == "⌥⌘9")
        #expect(BlockCommand.kinds.filter { kind in FormatMenu.entries.first { $0.command == .turnInto(kind) }?.shortcut == nil } == [.heading4, .toggle], "⌥⌘4 is a to-do")
        #expect(FormatMenu.entries.first { $0.command == .inlineEquation }?.shortcut?.label == "⌥⌘E")
        let keys = FormatMenu.entries.compactMap(\.shortcut)
        #expect(Set(keys).count == keys.count)
        let system = ["q", "w", "h", "m", "a", "c", "v", "x", "f", "`"].map { Shortcut($0, .command) }
        let taken = Set(keys + system)
        let ours = Set(AppAction.allCases.compactMap(\.shortcut).filter { !$0.isPlain })
        #expect(ours.isDisjoint(with: taken), "\(ours.intersection(taken).map(\.label))")
    }

    @Test func onlyThePageOffersKeysThatCanBeTyped() {
        for action in AppAction.allCases where action.shortcut?.isPlain == true { #expect([.tools, .reading].contains(action.group), "\(action)") }
    }

    @Test func shortcutsAreWrittenAppleStyle() {
        #expect(Shortcut("n", [.command, .shift, .alternate, .control]).label == "⌃⌥⇧⌘N")
        #expect(Shortcut(" ").label == "Space" && Shortcut("=", .command).label == "⌘+" && Shortcut("\r", [.command, .alternate]).label == "⌥⌘↩")
        #expect("Export as PDF".inTitleCase == "Export as PDF" && "Zoom in".inTitleCase == "Zoom In" && "Add page after this one".inTitleCase == "Add Page After This One")
    }

    @Test func everyIconExists() {
        for action in AppAction.allCases { #expect(UIImage(systemName: action.symbol) != nil, "\(action)") }
        for tab in SettingsTab.allCases { #expect(UIImage(systemName: tab.symbol) != nil, "\(tab)") }
        for name in ["scissors", "arrow.right.doc.on.clipboard", "square.on.square.dashed", "circle.lefthalf.filled", "sun.max", "star.slash"] { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }

    // MARK: Finding things

    @Test func theClosestMatchComesFirst() throws {
        func score(_ query: String, _ title: String, _ words: String = "") -> Int { PaletteMatch.score(query, title: title, words: words) ?? -1 }
        #expect(score("biology", "Biology") > score("biology", "Biology week 2"))
        #expect(score("bio", "Biology") > score("bio", "Marine biology"))
        #expect(score("bio", "Marine biology") > score("bio", "Symbiosis"))
        #expect(score("new", "New document") > score("new", "Add page after this one", "new insert"))
        #expect(score("doc new", "New document") > 0, "words can come in any order")
        #expect(score("nd", "New document") > 0 && score("cafe", "Café notes") > 0)
        #expect(score("bio zebra", "Biology") == -1 && score("xyz", "New document") == -1)
        #expect(score("", "Anything") == 0)
    }

    @Test func snippetsShowTheMatch() throws {
        let text = "One two three four five six seven eight nine\n\nthe HERON stands still beside the water all morning and does not move at all until noon"
        let snippet = try #require(PaletteMatch.snippet("heron", in: text))
        #expect(snippet.hasPrefix("…") && snippet.hasSuffix("…") && snippet.contains("the HERON stands") && !snippet.contains("\n"))
        #expect(PaletteMatch.snippet("heron", in: "heron") == "heron" && PaletteMatch.snippet("stork", in: text) == nil)
    }

    // MARK: Settings

    @Test func notesCanLookDifferentFromTheApp() async throws {
        let library = library()
        #expect(!library.usesDarkPaper, "white until someone chooses")
        library.appIsDark = { true }
        #expect(!library.usesDarkPaper)
        library.paperTheme = .app
        #expect(try await library.createNotebook().pages[0].isDark)
        library.appIsDark = { false }
        #expect(try await !library.createNotebook().pages[0].isDark)
        library.paperTheme = .dark
        #expect(try await library.createWhiteboard().pages[0].isDark)
    }

    @Test func darkPaperChosenBeforeSettingsExistedIsKept() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(true, forKey: "darkPaper")
        #expect(library(defaults).paperTheme == .dark)
        library(defaults).paperTheme = .app
        #expect(library(defaults).paperTheme == .app)
    }

    @Test func darkeningOneNoteLeavesTheDefaultAlone() async throws {
        let library = library()
        let model = EditorModel(doc: try await NoteDocument.open(library.createNotebook(), in: library), library: library)
        model.setDarkPaper(true)
        #expect(model.usesDarkPaper && !library.usesDarkPaper)
    }

    /// These change what the app itself has open, so they take turns.
    @MainActor @Suite(.serialized) struct SharedAppTests {
        /// It used to close and open again, which left it up with the keyboard back in the note.
        @Test func searchingFromThePaletteOverANoteKeepsTheKeyboardThere() async throws {
            let app = AppState.shared, library = CommandTests().library(), before = app.open
            app.open = .text(try await TextNote.open(library.createDocument(), in: library))
            defer { app.closePalette(); app.open = before }
            func items(_ query: String) -> [String] { PaletteItems(app: app).sections(for: query).flatMap(\.items).map(\.id) }
            #expect(items("find").contains("find") && !items("find").contains("search") && !items("search").contains("search"))
            app.actions.search()
            #expect(app.showsPalette)
            app.actions.search()
            #expect(app.showsPalette, "it's what does the searching")
            app.closePalette()
            app.open = nil
            #expect(items("find").contains("search") && !items("find").contains("find"))
        }

        /// The note keeps its room until the system has begun to move the sidebar. Changing both at once stopped the app.
        @Test func anOpenNoteFollowsTheSidebar() async throws {
            let app = AppState.shared, library = CommandTests().library(), before = (app.open, app.browser.width, app.browser.showsSidebar)
            defer { (app.open, app.browser.width, app.browser.showsSidebar) = before }
            app.browser.width = 1000
            app.open = .text(try await TextNote.open(library.createDocument(), in: library))
            app.browser.showsSidebar = true
            try await Task.sleep(for: .milliseconds(600))
            #expect(app.makesRoom)
            for shows in [false, true] {
                app.toggleSidebar()
                #expect(app.browser.showsSidebar == shows && app.makesRoom == !shows)
                try await Task.sleep(for: .milliseconds(600))
                #expect(app.makesRoom == shows && app.slide == 0)
            }
            // There and back before anything has moved.
            app.toggleSidebar()
            app.toggleSidebar()
            try await Task.sleep(for: .milliseconds(600))
            #expect(app.makesRoom == app.browser.showsSidebar && app.slide == 0)
        }
    }

    @Test func preferencesAreRemembered() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let first = Preferences(defaults: defaults)
        #expect(first.theme == .system && first.documentTheme == .app && first.documentSize == .standard && first.sort == .edited)
        (first.theme, first.documentTheme, first.documentSize, first.sort) = (.dark, .light, .large, .title)
        let again = Preferences(defaults: defaults)
        #expect(again.theme == .dark && again.documentTheme == .light && again.documentSize == .large && again.sort == .title)
    }

    @Test func notesSort() {
        let old = Date(timeIntervalSince1970: 0), new = Date(timeIntervalSince1970: 100)
        let a = Note(title: "Week 10", kind: .notebook, createdAt: old, editedAt: new, pages: []), b = Note(title: "Week 2", kind: .notebook, createdAt: new, editedAt: old, pages: [])
        #expect(NoteSort.title.sorted([a, b]).map(\.title) == ["Week 2", "Week 10"])
        #expect(NoteSort.created.sorted([a, b]).first == b && NoteSort.edited.sorted([b, a]).first == a)
    }
}
