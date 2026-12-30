import UIKit

/// The menu bar on a Mac, and the shortcuts an iPad or iPhone lists when ⌘ is held down. SwiftUI's `commands` don't reach the
/// menu bar on Mac Catalyst, so this uses UIKit directly.
///
/// Only shortcuts with ⌘ or ⌃ are here. The rest are also letters people type, so `CanvasController` offers them, and only
/// while the page has the keyboard.
@MainActor
enum MenuBar {
    static func build(with builder: UIMenuBuilder) {
        // Added by macOS for apps that open PDFs. Notes save themselves, so none of them apply.
        for menu in [UIMenu.Identifier.open, .openRecent, .document, .newScene] { builder.remove(menu: menu) }

        let settings = UIMenu(identifier: .preferences, options: .displayInline, children: [command(.settings, title: "Settings…")])
        if builder.menu(for: .preferences) != nil {
            builder.replace(menu: .preferences, with: settings)
        } else if builder.menu(for: .about) != nil {
            builder.insertSibling(settings, afterMenu: .about)
        } else {
            builder.insertChild(settings, atStartOfMenu: .file)
        }
        for actions in [[AppAction.exportPDF, .exportMarkdown], [.rename, .favourite, .move, .delete], [.newNotebook, .newDocument, .newWhiteboard, .newFolder, .importFile]] {
            builder.insertChild(group(actions), atStartOfMenu: .file)
        }

        // Some versions of the system have a sidebar item already.
        builder.remove(menu: .sidebar)
        builder.insertChild(UIMenu(identifier: .sidebar, options: .displayInline, children: [command(.sidebar)]), atStartOfMenu: .view)
        builder.insertChild(group([.palette]), atStartOfMenu: .view)

        // A Mac doesn't give this app one. The items go to whatever has the keyboard, or else to `AppDelegate`.
        if builder.menu(for: .find) == nil {
            builder.insertChild(UIMenu(title: "Find", identifier: .find, children: [
                UIKeyCommand(title: "Find…", action: #selector(UIResponderStandardEditActions.find(_:)), input: "f", modifierFlags: .command),
                UIKeyCommand(title: "Find and Replace…", action: #selector(UIResponderStandardEditActions.findAndReplace(_:)), input: "f", modifierFlags: [.command, .alternate]),
                UIKeyCommand(title: "Find Next", action: #selector(UIResponderStandardEditActions.findNext(_:)), input: "g", modifierFlags: .command),
                UIKeyCommand(title: "Find Previous", action: #selector(UIResponderStandardEditActions.findPrevious(_:)), input: "g", modifierFlags: [.command, .shift]),
            ]), atEndOfMenu: .edit)
        }
        FormatMenu.install(in: builder)
        // After that, as the system's own zoom items go away with its Format menu.
        builder.insertChild(group([.zoomIn, .zoomOut, .resetZoom]), atEndOfMenu: .view)
        let go = UIMenu(title: "Go", children: [group([.closeNote]), group([.allNotes, .favourites, .unsorted, .trash, .graph]), group([.search, .selectNotes])])
        let note = UIMenu(title: "Note", children: [
            group([.addPage, .pages, .paper, .darkPaper]), group([.outline, .drawing, .link, .bookmark, .file]), group([.icon, .cover]), group([.photoLibrary, .photoFile]), group([.showInGraph]),
            UIMenu(title: "Page Style", children: [group([.standardFont, .serifFont, .monoFont]), group([.smallText, .fullWidth])]),
            UIMenu(title: "Tools", children: AppAction.all(in: .tools).map { command($0) }),
            UIMenu(title: "Reading Mode", children: AppAction.all(in: .modes).map { command($0) }),
        ])
        builder.insertSibling(go, afterMenu: .view)
        builder.insertSibling(note, afterMenu: .view)
        if builder.menu(for: .help) != nil { builder.insertChild(group([.shortcuts]), atStartOfMenu: .help) } else { builder.insertChild(group([.shortcuts]), atEndOfMenu: .view) }
    }

    /// Brings an item up to date just before it's shown or its shortcut is used.
    static func validate(_ command: UICommand) {
        guard let action = action(of: command) else { return }
        let app = AppState.shared
        command.attributes = app.canPerform(action) ? [] : .disabled
        command.state = action.isOn(in: app) ? .on : .off
        if action != .settings { command.title = action.title(in: app).inTitleCase }
    }

    static func action(of command: UICommand) -> AppAction? { (command.propertyList as? String).flatMap(AppAction.init) }

    private static func group(_ actions: [AppAction]) -> UIMenu { UIMenu(options: .displayInline, children: actions.map { command($0) }) }

    private static func command(_ action: AppAction, title: String? = nil) -> UICommand {
        let title = title ?? action.title.inTitleCase, selector = #selector(AppDelegate.runAction(_:))
        guard let shortcut = action.shortcut, !shortcut.isPlain else { return UICommand(title: title, action: selector, propertyList: action.rawValue) }
        let command = UIKeyCommand(title: title, action: selector, input: shortcut.input, modifierFlags: shortcut.modifiers, propertyList: action.rawValue)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }
}

extension String {
    /// As a Mac writes the items in its menus.
    var inTitleCase: String {
        let small: Set<Substring> = ["a", "and", "as", "by", "from", "in", "of", "or", "the", "to"]
        let words = split(separator: " ")
        return words.enumerated().map { index, word in
            index > 0 && index < words.count - 1 && small.contains(word) ? String(word) : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}
