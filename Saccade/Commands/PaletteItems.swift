import Forme
import FormeModel
import SwiftUI

/// One line of the command palette.
struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// In place of the symbol, for a document with one of its own.
    var emoji: String?
    var tint = Theme.quiet
    var detail: String?
    var shortcut: Shortcut?
    var isOn = false
    /// Other words that find it.
    var words = ""
    /// Left out until something is typed, as there are many like it.
    var waits = false
    /// Only for notes, which can also be renamed, moved and so on from here.
    var note: Note?
    let run: @MainActor () -> Void
}

struct PaletteSection: Identifiable {
    let title: String
    var items: [PaletteItem]
    var id: String { title }
}

/// What the command palette offers, given what's open and what's been typed.
@MainActor
struct PaletteItems {
    private let app: AppState
    private let commands: [PaletteSection]
    private let notes: [Note]

    /// Commands are worked out once, when the palette opens. Nothing else can change while it's there.
    init(app: AppState) {
        self.app = app
        notes = app.library.active.sorted { $0.lastEdited > $1.lastEdited }
        commands = Self.commands(app)
    }

    func sections(for query: String) -> [PaletteSection] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            let recent = notes.filter { $0.id != app.open?.note.id }.prefix(5).map { item($0) }
            let ready = commands.map { PaletteSection(title: $0.title, items: $0.items.filter { !$0.waits }) }
            return ([PaletteSection(title: "Recent notes", items: recent)] + ready).filter { !$0.items.isEmpty }
        }
        var found = [ranked("Notes", notes.prefix(5000).map { item($0) }, query, limit: 12), ranked("Folders", places, query, limit: 6), ranked("Databases", databases, query, limit: 6), ranked("Items", items, query, limit: 8), ranked("Commands", commands.flatMap(\.items), query, limit: 12)]
        found.sort { $0.best > $1.best }
        var sections = found.map(\.section)
        if let page = pageItem(query) { sections.insert(PaletteSection(title: "Pages", items: [page]), at: 0) }
        let named = Set(found.flatMap(\.section.items).compactMap(\.note?.id))
        sections.append(PaletteSection(title: "Inside documents", items: inside(query, except: named)))
        if !notes.contains(where: { $0.title.localizedCaseInsensitiveCompare(query) == .orderedSame }) {
            sections.append(PaletteSection(title: "New", items: [
                PaletteItem(id: "create", title: "New document “\(query)”", symbol: "plus", tint: Theme.accent) { [app] in app.actions.newDocument(titled: query) },
            ]))
        }
        return sections.filter { !$0.items.isEmpty }
    }

    private func ranked(_ title: String, _ items: [PaletteItem], _ query: String, limit: Int) -> (section: PaletteSection, best: Int) {
        let scored = items.compactMap { item in PaletteMatch.score(query, title: item.title, words: item.words).map { (item, $0) } }
        // Equals stay as they were: notes with the latest first, commands with the most relevant.
        let best = scored.enumerated().sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.prefix(limit).map(\.element)
        return (PaletteSection(title: title, items: best.map(\.0)), best.first?.1 ?? 0)
    }

    // MARK: Notes and folders

    private func item(_ note: Note, detail: String? = nil) -> PaletteItem {
        PaletteItem(id: note.id.uuidString, title: note.title, symbol: note.kind.symbol, emoji: app.library.icon(of: note), detail: detail ?? app.library.tree[note.folder]?.name, isOn: note.id == app.open?.note.id, note: note) { [app] in
            app.actions.open(note)
        }
    }

    private func inside(_ query: String, except named: Set<UUID>) -> [PaletteItem] {
        guard query.count > 1 else { return [] }
        let wanted = SearchText(query)
        return notes.lazy.filter { !named.contains($0.id) && app.library.says($0.id, wanted) }
            .compactMap { note in app.library.words[note.id].flatMap { PaletteMatch.snippet(query, in: $0) }.map { item(note, detail: $0) } }
            .prefix(8).map(\.self)
    }

    private var places: [PaletteItem] {
        app.library.tree.rows().map { row in
            let parent = app.library.tree.path(to: row.id).dropLast().last?.name
            return PaletteItem(id: row.id.uuidString, title: row.folder.name, symbol: "folder.fill", tint: row.folder.color.color, detail: parent, words: "folder") { [app] in
                app.actions.go(to: .folder(row.id))
            }
        }
    }

    private var databases: [PaletteItem] {
        app.library.databases.active.map { database in
            PaletteItem(id: database.id.uuidString, title: database.title, symbol: Place.database(database.id).symbol, tint: Theme.accent, words: "database") { [app] in app.actions.go(to: .database(database.id)) }
        }
    }

    private var items: [PaletteItem] {
        app.library.databases.active.flatMap { database in
            app.library.databases.items(in: database.id).values.lazy.filter { !$0.isDeleted && !$0.name.isEmpty }.prefix(5000).map { item in
                PaletteItem(id: item.id.uuidString, title: item.title, symbol: "circle.dotted", detail: database.title) { [app] in app.actions.show(item.id, in: database.id) }
            }
        }
    }

    /// A number goes to that page.
    private func pageItem(_ query: String) -> PaletteItem? {
        guard let model = app.model, !model.isReading, model.doc.note.kind != .whiteboard, let page = Int(query), model.doc.note.pages.indices.contains(page - 1) else { return nil }
        return PaletteItem(id: "page", title: "Go to page \(page)", symbol: "arrow.right.doc.on.clipboard", tint: Theme.accent) { model.canvas?.scroll(toPage: page - 1) }
    }

    // MARK: Commands

    /// What's nearest to hand comes first: a selection, then the open note, then the rest of the app.
    private static func commands(_ app: AppState) -> [PaletteSection] {
        var sections = [PaletteSection(title: "Selection", items: selection(app)), PaletteSection(title: "This folder", items: folder(app))]
        let groups: [AppAction.Group] = app.open == nil ? [.create, .go, .app] : [.reading, .document, .page, .tools, .modes, .note, .create, .go, .app]
        for group in groups {
            // Over a note, searching is what the palette is doing.
            var items = AppAction.all(in: group).filter { $0 != .palette && ($0 != .search || app.open == nil) && $0.isAvailable(in: app) }.map { action in
                PaletteItem(id: action.rawValue, title: action.title(in: app), symbol: action.symbol(in: app), shortcut: action.shortcut, isOn: action.isOn(in: app), words: action.info.words) { action.run(in: app) }
            }
            if group == .document { items += text(app) }
            if group == .tools { items += toolSettings(app) }
            if group == .go, app.open == nil { items += filters(app) }
            if group == .app { items += themes(app) }
            sections.append(PaletteSection(title: group.rawValue, items: items))
        }
        return sections.filter { !$0.items.isEmpty }
    }

    private static func selection(_ app: AppState) -> [PaletteItem] {
        if let drawings = app.document?.drawings {
            guard let canvas = drawings.canvas else { return [] }
            return drawings.shapes != nil ? shapes(canvas) : canvas.hasInkSelection ? ink(canvas) : []
        }
        guard let model = app.model, !model.isReading, let canvas = model.canvas else { return [] }
        if model.selection != nil {
            return MarkColor.allCases.map { color in
                PaletteItem(id: "highlight.\(color)", title: "Highlight in \(color)", symbol: "highlighter", tint: Color(UIColor(hex: color.hex)), words: "mark colour selection") { model.highlightSelection(color) }
            } + [
                PaletteItem(id: "selection.note", title: "Add a note to the selection", symbol: "note.text.badge.plus", words: "comment") { model.noteOnSelection() },
                PaletteItem(id: "selection.copy", title: "Copy the selection", symbol: "doc.on.doc") { model.copySelection() },
            ]
        }
        if let mark = model.activeMark {
            return [
                PaletteItem(id: "mark.note", title: mark.mark.note.isEmpty ? "Add a note to this highlight" : "Edit this highlight’s note", symbol: "note.text", words: "comment") { model.noteEditor = mark },
                PaletteItem(id: "mark.delete", title: "Delete this highlight", symbol: "trash") { model.delete(mark) },
            ]
        }
        if model.shapes != nil {
            return shapes(canvas)
        }
        return canvas.hasInkSelection ? ink(canvas) : []
    }

    private static func shapes(_ canvas: any InkEditing) -> [PaletteItem] {
        [
            PaletteItem(id: "shape.duplicate", title: "Duplicate the shape", symbol: "plus.square.on.square") { canvas.shapes.duplicate() },
            PaletteItem(id: "shape.separate", title: "Separate shapes", symbol: "square.on.square.dashed", words: "ungroup") { canvas.shapes.separate() },
            PaletteItem(id: "shape.join", title: "Join shapes", symbol: "square.on.square", words: "group") { canvas.shapes.join() },
            PaletteItem(id: "shape.delete", title: "Delete the shape", symbol: "trash") { canvas.shapes.delete() },
        ]
    }

    private static func ink(_ canvas: any InkEditing & UIResponder) -> [PaletteItem] {
        [
            PaletteItem(id: "ink.duplicate", title: "Duplicate the ink", symbol: "plus.square.on.square", shortcut: Shortcut("d", .command)) { canvas.duplicate(nil) },
            PaletteItem(id: "ink.copy", title: "Copy the ink", symbol: "doc.on.doc", shortcut: Shortcut("c", .command)) { canvas.copy(nil) },
            PaletteItem(id: "ink.cut", title: "Cut the ink", symbol: "scissors", shortcut: Shortcut("x", .command)) { canvas.cut(nil) },
            PaletteItem(id: "ink.delete", title: "Delete the ink", symbol: "trash", shortcut: Shortcut(UIKeyCommand.inputDelete)) { canvas.delete(nil) },
        ]
    }

    private static func folder(_ app: AppState) -> [PaletteItem] {
        guard app.open == nil, case .folder(let id) = app.browser.place, let folder = app.library.tree[id] else { return [] }
        return [
            PaletteItem(id: "folder.edit", title: "Rename or recolour “\(folder.name)”", symbol: "pencil", words: "folder name colour") { app.browser.sheet = .folder(folder, parent: folder.parent) },
            PaletteItem(id: "folder.move", title: "Move “\(folder.name)” to…", symbol: "folder", words: "folder") { app.browser.sheet = .moveFolder(folder) },
            PaletteItem(id: "folder.delete", title: "Delete “\(folder.name)”", symbol: "trash", words: "folder remove") { app.browser.delete(folder, from: app.library) },
        ]
    }

    /// What Forme can do to the words. Only offered to someone who was writing, as it acts where the caret was.
    private static func text(_ app: AppState) -> [PaletteItem] {
        guard let editor = app.document?.editor, app.wasTyping else { return [] }
        func item(_ command: BlockCommand, _ title: String? = nil, words: String = "", isOn: Bool = false) -> PaletteItem {
            PaletteItem(id: "text.\(command.title)", title: title ?? command.title, symbol: command.symbol, shortcut: FormatMenu.entries.first { $0.command == command }?.shortcut,
                        isOn: isOn, words: words) { editor.run(command) }
        }
        let styles: [FormeModel.TextStyle] = [.bold, .italic, .underline, .strikethrough, .highlight, .code]
        var items = styles.map { item(.style($0), words: "format style", isOn: editor.state.styles.contains($0)) }
        items.append(item(.lastColor, words: "color format"))
        items += (ColorChoice.all(background: false) + ColorChoice.all(background: true)).map { choice in
            let isOn = choice.color != nil && (choice.isBackground ? editor.state.background : editor.state.color) == choice.color
            let title = choice.isBackground || choice.color == nil ? choice.title : "\(choice.title) text"
            return PaletteItem(id: "text.color.\(title)", title: title, symbol: "paintpalette", tint: choice.color.map { Color(editor.theme.color($0)) } ?? Theme.quiet, isOn: isOn, words: "colour color format", waits: true) { editor.run(.color(choice)) }
        }
        items.append(item(.link, "Add a web link", words: "url address"))
        items += BlockCommand.kinds.map { kind in
            let name = kind == .paragraph ? "plain text" : BlockCommand.turnInto(kind).title.lowercased()
            return item(.turnInto(kind), "Turn into \(name)", words: "block format", isOn: editor.state.kind == kind)
        }
        items += [item(.turnInto(.table), "Add a table", words: "insert grid"), item(.turnInto(.divider), "Add a divider", words: "insert line rule"),
                  item(.turnInto(.contents), "Add a table of contents", words: "insert toc outline index headings"),
                  item(.turnInto(.equation), "Add an equation", words: "insert maths math latex formula"), item(.inlineEquation, "Add an inline equation", words: "insert maths math latex formula"),
                  item(.turnInto(.template), "Add a template button", words: "insert repeat copy")]
        items += [item(.moveUp, "Move block up"), item(.moveDown, "Move block down"), item(.duplicate, "Duplicate block"),
                  item(.fold, words: "collapse heading toggle"), item(.delete, "Delete block")]
        return items
    }

    private static func toolSettings(_ app: AppState) -> [PaletteItem] {
        guard let tools = app.model?.tools, app.model?.isReading == false else { return [] }
        let pens = PenStyle.allCases.map { style in
            PaletteItem(id: "pen.\(style)", title: "Pen style: \(style.label)", symbol: "pencil.tip", isOn: tools.penStyle == style, words: "nib") { (tools.penStyle, tools.tool) = (style, .pen) }
        }
        let colors = ToolState.penColors.map { hex in
            PaletteItem(id: "pen.\(hex)", title: "Pen colour: \(UIColor(hex: hex).accessibilityName)", symbol: "circle.fill", tint: Color(UIColor(hex: hex)), isOn: tools.penColor == hex, words: "color ink") { (tools.penColor, tools.tool) = (hex, .pen) }
        }
        let erasers = [false, true].map { whole in
            PaletteItem(id: "eraser.\(whole)", title: whole ? "Erase whole strokes" : "Erase part of a stroke", symbol: "eraser", isOn: tools.erasesWholeStrokes == whole) {
                tools.keepEraser()
                (tools.erasesWholeStrokes, tools.tool) = (whole, .eraser)
            }
        }
        return pens + colors + erasers
    }

    private static func filters(_ app: AppState) -> [PaletteItem] {
        guard app.browser.place != .trash else { return [] }
        let kinds = ([nil] + NoteKind.allCases.map(Optional.init)).map { kind in
            PaletteItem(id: "show.\(kind?.rawValue ?? "all")", title: kind.map { "Show only \($0 == .pdf ? $0.plural : $0.plural.lowercased())" } ?? "Show every kind of note",
                        symbol: "line.3.horizontal.decrease", isOn: app.browser.kind == kind, words: "filter") { app.browser.kind = kind }
        }
        let sorts = NoteSort.allCases.map { sort in
            PaletteItem(id: "sort.\(sort)", title: "Sort by \(sort.label.lowercased())", symbol: "arrow.up.arrow.down", isOn: app.preferences.sort == sort, words: "order") { app.preferences.sort = sort }
        }
        return kinds + sorts
    }

    private static func themes(_ app: AppState) -> [PaletteItem] {
        AppTheme.allCases.map { theme in
            PaletteItem(id: "theme.\(theme)", title: theme == .system ? "Use the system’s theme" : "Use the \(theme.rawValue) theme", symbol: theme == .dark ? "moon" : theme == .light ? "sun.max" : "circle.lefthalf.filled",
                        isOn: app.preferences.theme == theme, words: "appearance mode") { app.preferences.theme = theme }
        }
    }
}
