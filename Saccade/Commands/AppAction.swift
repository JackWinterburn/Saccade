import Forme
import SwiftUI
import UIKit

/// Everything that can be done by name. The menu bar, the keyboard, the command palette, the More menus and the list in
/// Settings are all made from this, so an action has one title, one icon and one shortcut wherever it appears.
enum AppAction: String, CaseIterable {
    case newNotebook, newDocument, newWhiteboard, newFolder, newDatabase, importFile
    case allNotes, favourites, unsorted, trash, graph, search, selectNotes, closeNote
    case rename, favourite, move, showInGraph, delete, exportPDF, exportMarkdown
    case undo, redo
    case addPage, pages, paper, darkPaper, photoLibrary, photoFile, zoomIn, zoomOut, resetZoom
    case select, pen, highlighter, eraser, lasso, text, laser
    case readNormally, wordByWord, followAlong
    case toggleReading, stopReading, previousSentence, nextSentence, faster, slower, highlightSentence, noteSentence
    case outline, find, drawing, database, link, bookmark, file, icon, cover, standardFont, serifFont, monoFont, smallText, fullWidth
    case palette, sidebar, settings, shortcuts, sync

    enum Group: String, CaseIterable {
        case note = "This note", document = "Document", reading = "While reading", page = "Pages", tools = "Tools", modes = "Reading modes"
        case create = "New", go = "Go to", app = "Saccade"
    }

    struct Info {
        var title: String
        var symbol: String
        var group: Group
        var shortcut: Shortcut?
        /// Other words people might type to find it.
        var words = ""
    }

    var title: String { info.title }
    var symbol: String { info.symbol }
    var group: Group { info.group }
    var shortcut: Shortcut? { info.shortcut }

    var info: Info {
        switch self {
        case .newNotebook: Info(title: "New notebook", symbol: NoteKind.notebook.symbol, group: .create, shortcut: Shortcut("n", .command), words: "create add note handwriting")
        case .newDocument: Info(title: "New document", symbol: NoteKind.document.symbol, group: .create, shortcut: Shortcut("n", [.command, .control]), words: "create add note text type")
        case .newWhiteboard: Info(title: "New whiteboard", symbol: NoteKind.whiteboard.symbol, group: .create, shortcut: Shortcut("n", [.command, .shift]), words: "create add note canvas board")
        case .newFolder: Info(title: "New folder", symbol: "folder.badge.plus", group: .create, shortcut: Shortcut("n", [.command, .alternate]), words: "create add")
        case .newDatabase: Info(title: "New database", symbol: "cylinder.split.1x2", group: .create, words: "create add table board list calendar tracker")
        case .importFile: Info(title: "Import a file", symbol: "square.and.arrow.down", group: .create, shortcut: Shortcut("o", .command), words: "open pdf markdown add")

        case .allNotes: Info(title: "All notes", symbol: "square.grid.2x2", group: .go, shortcut: Shortcut("1", .command), words: "library home")
        case .favourites: Info(title: "Favourites", symbol: "star", group: .go, shortcut: Shortcut("2", .command), words: "favorites starred")
        case .unsorted: Info(title: "Unsorted", symbol: "tray", group: .go, shortcut: Shortcut("3", .command), words: "inbox")
        case .trash: Info(title: "Recently deleted", symbol: "trash", group: .go, shortcut: Shortcut("4", .command), words: "bin trash restore")
        case .graph: Info(title: "Graph", symbol: "point.3.connected.trianglepath.dotted", group: .go, shortcut: Shortcut("5", .command), words: "links connections map network")
        case .search: Info(title: "Search all notes", symbol: "magnifyingglass", group: .go, shortcut: Shortcut("f", [.command, .shift]), words: "find")
        case .selectNotes: Info(title: "Select notes", symbol: "checkmark.circle", group: .go, words: "choose several multiple")
        case .closeNote: Info(title: "Back to library", symbol: "chevron.left", group: .go, shortcut: Shortcut("l", [.command, .shift]), words: "close note")

        case .rename: Info(title: "Rename", symbol: "pencil", group: .note, shortcut: Shortcut("r", [.command, .shift]), words: "title name")
        case .favourite: Info(title: "Add to favourites", symbol: "star", group: .note, shortcut: Shortcut("d", [.command, .shift]), words: "favorite star")
        case .move: Info(title: "Move to…", symbol: "folder", group: .note, shortcut: Shortcut("m", [.command, .shift]), words: "file folder")
        case .showInGraph: Info(title: "Show in graph", symbol: "point.3.connected.trianglepath.dotted", group: .note, words: "links connections map network")
        case .delete: Info(title: "Delete note", symbol: "trash", group: .note, words: "remove bin")
        case .exportPDF: Info(title: "Export as PDF", symbol: "square.and.arrow.up", group: .note, shortcut: Shortcut("e", [.command, .shift]), words: "share save print")
        case .exportMarkdown: Info(title: "Export as Markdown", symbol: "arrow.down.doc", group: .note, words: "share save text")
        case .undo: Info(title: "Undo", symbol: "arrow.uturn.backward", group: .note, shortcut: Shortcut("z", .command))
        case .redo: Info(title: "Redo", symbol: "arrow.uturn.forward", group: .note, shortcut: Shortcut("z", [.command, .shift]))

        case .addPage: Info(title: "Add page after this one", symbol: "doc.badge.plus", group: .page, shortcut: Shortcut("\r", [.command, .alternate]), words: "new insert")
        case .pages: Info(title: "Pages and highlights", symbol: "square.grid.2x2", group: .page, shortcut: Shortcut("p", [.command, .shift]), words: "contents thumbnails jump")
        case .paper: Info(title: "Paper", symbol: "squareshape.split.3x3", group: .page, words: "line spacing ruled grid dots plain dark")
        case .darkPaper: Info(title: "Dark paper", symbol: "moon", group: .page, words: "black white theme")
        case .photoLibrary: Info(title: "Add a photo", symbol: "photo.badge.plus", group: .page, words: "image picture insert")
        case .photoFile: Info(title: "Add a photo from a file", symbol: "folder", group: .page, words: "image picture insert")
        case .zoomIn: Info(title: "Zoom in", symbol: "plus.magnifyingglass", group: .page, shortcut: Shortcut("=", .command), words: "bigger")
        case .zoomOut: Info(title: "Zoom out", symbol: "minus.magnifyingglass", group: .page, shortcut: Shortcut("-", .command), words: "smaller")
        case .resetZoom: Info(title: "Reset zoom", symbol: "arrow.up.left.and.down.right.magnifyingglass", group: .page, shortcut: Shortcut("0", .command), words: "fit width actual size")

        case .select: Info(title: "Read and select", symbol: "character.cursor.ibeam", group: .tools, shortcut: Shortcut("v"), words: "move around hand tool")
        case .pen: Info(title: "Pen", symbol: "pencil.tip", group: .tools, shortcut: Shortcut("p"), words: "draw write tool")
        case .highlighter: Info(title: "Highlighter", symbol: "highlighter", group: .tools, shortcut: Shortcut("m"), words: "marker tool")
        case .eraser: Info(title: "Eraser", symbol: "eraser", group: .tools, shortcut: Shortcut("e"), words: "rubber tool")
        case .lasso: Info(title: "Lasso", symbol: "lasso", group: .tools, shortcut: Shortcut("l"), words: "select ink tool")
        case .text: Info(title: "Text", symbol: "textformat", group: .tools, shortcut: Shortcut("t"), words: "type box tool")
        case .laser: Info(title: "Laser pointer", symbol: "smallcircle.filled.circle", group: .tools, shortcut: Shortcut("k"), words: "present tool")

        case .readNormally: Info(title: "Read normally", symbol: "book", group: .modes, words: "mode off")
        case .wordByWord: Info(title: "Read word by word", symbol: ReadingMode.words.symbol, group: .modes, words: "speed rsvp mode start")
        case .followAlong: Info(title: "Follow along", symbol: ReadingMode.follow.symbol, group: .modes, words: "marker pace mode start read")

        case .toggleReading: Info(title: "Start, pause or carry on", symbol: "playpause", group: .reading, shortcut: Shortcut(" "), words: "play reading resume")
        case .stopReading: Info(title: "Back to the page", symbol: "xmark", group: .reading, shortcut: Shortcut(UIKeyCommand.inputEscape), words: "stop reading")
        case .previousSentence: Info(title: "Previous sentence", symbol: "backward.end", group: .reading, shortcut: Shortcut(UIKeyCommand.inputLeftArrow))
        case .nextSentence: Info(title: "Next sentence", symbol: "forward.end", group: .reading, shortcut: Shortcut(UIKeyCommand.inputRightArrow))
        case .faster: Info(title: "Faster", symbol: "plus", group: .reading, shortcut: Shortcut(UIKeyCommand.inputUpArrow), words: "speed wpm")
        case .slower: Info(title: "Slower", symbol: "minus", group: .reading, shortcut: Shortcut(UIKeyCommand.inputDownArrow), words: "speed wpm")
        case .highlightSentence: Info(title: "Highlight this sentence", symbol: "highlighter", group: .reading, shortcut: Shortcut("h"), words: "mark")
        case .noteSentence: Info(title: "Add a note to this sentence", symbol: "note.text.badge.plus", group: .reading, shortcut: Shortcut("n"), words: "comment")

        case .outline: Info(title: "Outline", symbol: "list.bullet.indent", group: .document, shortcut: Shortcut("o", [.command, .shift]), words: "headings contents fold")
        // The system has ⌘F for this already.
        case .find: Info(title: "Find in document", symbol: "text.magnifyingglass", group: .document, words: "search replace words")
        case .drawing: Info(title: "Add a drawing", symbol: "scribble", group: .document, words: "sketch ink handwriting insert")
        case .database: Info(title: "Add a database", symbol: "cylinder.split.1x2", group: .document, words: "table board list calendar tracker insert")
        case .link: Info(title: "Link to a note", symbol: "link.badge.plus", group: .document, words: "insert reference backlink")
        case .bookmark: Info(title: "Add a web bookmark", symbol: "bookmark", group: .document, words: "insert link card website page")
        case .file: Info(title: "Add a file", symbol: "paperclip", group: .document, words: "insert attach attachment pdf audio video")
        case .icon: Info(title: "Add icon", symbol: "face.smiling", group: .document, words: "page emoji change remove")
        case .cover: Info(title: "Add cover", symbol: "photo.on.rectangle", group: .document, words: "page banner picture colour color change remove reposition")
        case .standardFont: Info(title: "Default font", symbol: "textformat", group: .document, words: "page style typeface sans")
        case .serifFont: Info(title: "Serif font", symbol: "textformat", group: .document, words: "page style typeface")
        case .monoFont: Info(title: "Mono font", symbol: "textformat", group: .document, words: "page style typeface monospaced")
        case .smallText: Info(title: "Small text", symbol: "textformat.size.smaller", group: .document, words: "page style size")
        case .fullWidth: Info(title: "Full width", symbol: "arrow.left.and.right", group: .document, words: "page style wide column")

        case .palette: Info(title: "Search and commands", symbol: "command", group: .app, shortcut: Shortcut("k", .command), words: "palette find")
        case .sidebar: Info(title: "Show or hide sidebar", symbol: "sidebar.left", group: .app, shortcut: Shortcut("s", [.command, .control]), words: "list notes toggle")
        case .settings: Info(title: "Settings", symbol: "gearshape", group: .app, shortcut: Shortcut(",", .command), words: "preferences options")
        case .shortcuts: Info(title: "Keyboard shortcuts", symbol: "keyboard", group: .app, shortcut: Shortcut("/", .command), words: "keys help")
        case .sync: Info(title: "Sync between devices", symbol: "arrow.triangle.2.circlepath.icloud", group: .app, words: "icloud drive folder settings")
        }
    }

    static func all(in group: Group) -> [AppAction] { allCases.filter { $0.group == group } }

    private static let tools: [AppAction: Tool] = [.select: .read, .pen: .pen, .highlighter: .highlighter, .eraser: .eraser, .lasso: .lasso, .text: .text, .laser: .laser]
    private static let fonts: [AppAction: DocumentFont] = [.standardFont: .standard, .serifFont: .serif, .monoFont: .mono]

    // MARK: In the app as it stands

    /// Its name, where that depends on what's on screen.
    @MainActor func title(in app: AppState) -> String {
        switch self {
        case .favourite where app.openIsFavourite: "Remove from favourites"
        case .addPage where app.model?.doc.note.kind == .pdf: "Add note page after this one"
        case .select where app.model?.doc.note.kind == .whiteboard || app.document != nil: "Move around"
        case .icon where app.document?.editor.icon != nil: "Change icon"
        case .cover where app.document?.editor.cover != nil: "Change cover"
        case .sidebar: app.browser.showsSidebar ? "Hide sidebar" : "Show sidebar"
        case .toggleReading:
            if let model = app.model, model.isReading { model.isPaused ? "Carry on reading" : "Pause reading" } else { "Start reading" }
        default: title
        }
    }

    @MainActor func symbol(in app: AppState) -> String { self == .favourite && app.openIsFavourite ? "star.slash" : symbol }

    @MainActor func isOn(in app: AppState) -> Bool {
        if let tool = Self.tools[self] { return app.inkTools?.tool == tool }
        if let font = Self.fonts[self] { return app.document?.editor.pageStyle.font == font }
        return switch self {
        case .smallText: app.document?.editor.pageStyle.isSmall == true
        case .fullWidth: app.document?.editor.pageStyle.isWide == true
        case .darkPaper: app.model?.usesDarkPaper == true
        case .readNormally: app.model.map { $0.canRead && $0.readingMode == nil } ?? false
        case .wordByWord: app.model?.canRead == true && app.model?.readingMode == .words
        case .followAlong: app.model?.canRead == true && app.model?.readingMode == .follow
        case .allNotes: app.open == nil && app.browser.place == .all
        case .favourites: app.open == nil && app.browser.place == .favourites
        case .unsorted: app.open == nil && app.browser.place == .unsorted
        case .trash: app.open == nil && app.browser.place == .trash
        case .graph: app.isOnGraph
        default: false
        }
    }

    @MainActor func isAvailable(in app: AppState) -> Bool {
        let model = app.model, onPage = model.map { !$0.isReading } ?? false, kind = model?.doc.note.kind
        switch self {
        case .newNotebook, .newDocument, .newWhiteboard, .importFile: return !app.isOpening
        case .newFolder, .newDatabase, .allNotes, .favourites, .unsorted, .trash, .graph, .search, .palette, .settings, .shortcuts, .sync: return true
        case .selectNotes: return app.open == nil && app.browser.place != .trash && !app.library.notes(in: app.browser.place).isEmpty
        case .closeNote, .delete: return app.open != nil && !app.isOpening
        case .rename, .favourite, .move, .showInGraph: return app.open != nil && app.open?.note.database == nil && !app.isOpening
        case .exportPDF: return onPage && model?.isExporting == false || app.document?.isExporting == false
        case .exportMarkdown: return app.document?.isExporting == false
        case .undo: return onPage && model?.doc.undoManager.canUndo == true || app.document?.editor.state.canUndo == true || app.history?.canUndo == true
        case .redo: return onPage && model?.doc.undoManager.canRedo == true || app.document?.editor.state.canRedo == true || app.history?.canRedo == true
        case .addPage, .pages: return onPage && kind != .whiteboard
        case .paper: return onPage && model?.paperPage != nil || app.document?.drawings.active != nil
        case .darkPaper: return onPage && model?.paperPage != nil
        case .photoLibrary, .photoFile: return onPage || app.document != nil
        case .zoomIn, .zoomOut, .resetZoom: return onPage || app.isOnGraph && app.graph.view == .graph
        case .select, .pen, .highlighter, .eraser, .lasso, .text, .laser: return onPage || app.document?.drawings.active != nil
        case .readNormally, .wordByWord, .followAlong: return onPage && model?.canRead == true
        case .toggleReading: return model?.canRead == true && model?.readingMode != nil
        case .stopReading, .previousSentence, .nextSentence, .faster, .slower, .highlightSentence, .noteSentence: return model?.isReading == true
        case .outline, .find, .drawing, .database, .link, .bookmark, .file, .icon, .cover, .standardFont, .serifFont, .monoFont, .smallText, .fullWidth: return app.document != nil
        case .sidebar: return app.fitsSidebar
        }
    }

    @MainActor func run(in app: AppState) {
        guard isAvailable(in: app) else { return }
        let actions = app.actions, model = app.model, document = app.document
        if let tool = Self.tools[self] {
            if tool == .eraser { app.inkTools?.keepEraser() }
            app.inkTools?.tool = tool
            return
        }
        if let font = Self.fonts[self] {
            document?.editor.pageStyle.font = font
            return
        }
        switch self {
        case .newNotebook: actions.newNotebook()
        case .newDocument: actions.newDocument()
        case .newWhiteboard: actions.newWhiteboard()
        case .newFolder: actions.newFolder()
        case .newDatabase: actions.newDatabase()
        case .importFile: actions.importFile()
        case .allNotes: actions.go(to: .all)
        case .favourites: actions.go(to: .favourites)
        case .unsorted: actions.go(to: .unsorted)
        case .trash: actions.go(to: .trash)
        case .graph: actions.go(to: .graph)
        case .search: actions.search()
        case .selectNotes: app.browser.request = .select
        case .closeNote: actions.close()
        case .rename: app.browser.renaming = app.open?.note
        case .favourite: if let id = app.open?.note.id { actions.toggleFavourite(id) }
        case .move: if let id = app.open?.note.id { app.browser.sheet = .moveNotes([id]) }
        case .showInGraph: if let id = app.open?.note.id { actions.showInGraph(id) }
        case .delete: actions.deleteOpen()
        case .exportPDF: if let model { model.exportPDF() } else { document?.share { try await $0.exportPDF() } }
        case .exportMarkdown: document?.share { try await $0.exportMarkdown() }
        case .undo: if let model { model.undo() } else if let document { document.undo() } else { app.history?.undo() }
        case .redo: if let model { model.redo() } else if let document { document.redo() } else { app.history?.redo() }
        case .addPage: model?.addPage()
        case .pages: model?.panel = .pages
        case .paper: if let model { model.panel = .paper } else { document?.drawings.choosesPaper = true }
        case .darkPaper: if let model { model.setDarkPaper(!model.usesDarkPaper) }
        case .photoLibrary: model?.photoSource = .library; document?.photoSource = .library
        case .photoFile: model?.photoSource = .file; document?.photoSource = .file
        case .zoomIn: if let model { model.canvas?.zoom(by: 1.25) } else { app.graph.zoom(by: 1.25) }
        case .zoomOut: if let model { model.canvas?.zoom(by: 0.8) } else { app.graph.zoom(by: 0.8) }
        case .resetZoom: if let model { model.canvas?.resetZoom() } else { app.graph.showAll() }
        case .readNormally: model?.choose(nil)
        case .wordByWord: model?.choose(.words)
        case .followAlong: model?.choose(.follow)
        case .toggleReading: model?.toggleReading()
        case .stopReading: model?.stopReading()
        case .previousSentence: model?.player.step(-1)
        case .nextSentence: model?.player.step(1)
        case .faster: model?.player.wpm += 25
        case .slower: model?.player.wpm -= 25
        case .highlightSentence: model?.highlightCurrentSentence()
        case .noteSentence: model?.noteCurrentSentence()
        case .outline: document?.showsOutline = true
        case .drawing: document?.drawings.insert()
        case .database: document?.addsDatabase = true
        case .link: document?.isLinking = true
        case .bookmark: document?.editor.run(.insert(.bookmark))
        case .file: document?.editor.run(.insert(.file))
        // Once the menu it was chosen from has gone.
        case .find: DispatchQueue.main.async { document?.editor.find() }
        case .icon: DispatchQueue.main.async { document?.editor.chooseIcon() }
        case .cover: DispatchQueue.main.async { document?.editor.chooseCover() }
        case .smallText: document?.editor.pageStyle.isSmall.toggle()
        case .fullWidth: document?.editor.pageStyle.isWide.toggle()
        case .palette: app.togglePalette()
        case .sidebar: app.toggleSidebar()
        case .settings: app.showSettings()
        case .shortcuts: app.showSettings(.shortcuts)
        case .sync: app.showSettings(.sync)
        case .select, .pen, .highlighter, .eraser, .lasso, .text, .laser, .standardFont, .serifFont, .monoFont: break
        }
    }
}

/// An action as an item in a menu.
struct ActionButton: View {
    let action: AppAction
    var title: String?

    init(_ action: AppAction, _ title: String? = nil) { (self.action, self.title) = (action, title) }

    var body: some View {
        let app = AppState.shared
        Button(title ?? action.title(in: app), kit: action.symbol(in: app), role: action == .delete ? .destructive : nil) { action.run(in: app) }
            .disabled(!action.isAvailable(in: app))
            .kitShortcut(Shortcut.hasKeyboard ? action.shortcut?.label : nil)
    }
}
