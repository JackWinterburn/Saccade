import Forme
import FormeModel
import UIKit

/// The Format menu, which acts on the document being written.
///
/// Forme has one of its own, but with ⌘K for a link, which is the command palette here. This has the same commands with the
/// same keys, and links on ⇧⌘K.
@MainActor
enum FormatMenu {
    struct Entry {
        let command: BlockCommand
        let shortcut: Shortcut
        var title: String { command == .link ? "Web link" : command.title }
    }

    private static let groups: [[Entry]] = {
        let kinds = zip(BlockCommand.kinds, ["0", "1", "2", "3", "4", "5", "6", "7", "9", "8"]).map { Entry(command: .turnInto($0), shortcut: Shortcut($1, [.command, .alternate])) }
        return [
            [
                Entry(command: .style(.bold), shortcut: Shortcut("b", .command)), Entry(command: .style(.italic), shortcut: Shortcut("i", .command)),
                Entry(command: .style(.underline), shortcut: Shortcut("u", .command)), Entry(command: .style(.strikethrough), shortcut: Shortcut("x", [.command, .shift])),
                Entry(command: .style(.highlight), shortcut: Shortcut("h", [.command, .shift])), Entry(command: .style(.code), shortcut: Shortcut("e", .command)),
                Entry(command: .lastColor, shortcut: Shortcut("c", [.command, .shift])),
                Entry(command: .link, shortcut: Shortcut("k", [.command, .shift])),
            ],
            kinds,
            [
                Entry(command: .toggleDone, shortcut: Shortcut("\r", .command)), Entry(command: .indent, shortcut: Shortcut("]", .command)),
                Entry(command: .outdent, shortcut: Shortcut("[", .command)), Entry(command: .moveUp, shortcut: Shortcut(UIKeyCommand.inputUpArrow, [.command, .alternate])),
                Entry(command: .moveDown, shortcut: Shortcut(UIKeyCommand.inputDownArrow, [.command, .alternate])), Entry(command: .duplicate, shortcut: Shortcut("d", .command)),
                Entry(command: .fold, shortcut: Shortcut("t", [.command, .alternate])),
            ],
        ]
    }()

    static let entries = groups.flatMap(\.self)

    static func install(in builder: UIMenuBuilder) {
        // Tells Forme not to offer its keys from the text as well. Its menu is then put out of the way.
        BlockMenu.install(in: builder)
        builder.remove(menu: .format)
        var index = 0
        let menus = groups.map { group in
            UIMenu(options: .displayInline, children: group.map { entry in
                defer { index += 1 }
                let command = UIKeyCommand(title: entry.title.inTitleCase, image: entry.command.image, action: #selector(AppDelegate.runFormat(_:)),
                                           input: entry.shortcut.input, modifierFlags: entry.shortcut.modifiers, propertyList: index)
                command.wantsPriorityOverSystemBehavior = true
                return command
            })
        }
        // “Use Selection for Find” has ⌘E on an iPad. If a menu has a key that's taken, the system leaves all of it out and says nothing.
        let keys = Set(entries.map(\.shortcut))
        builder.replaceChildren(ofMenu: .find) { $0.filter { ($0 as? UIKeyCommand).map { !keys.contains(Shortcut($0.input ?? "", $0.modifierFlags)) } ?? true } }
        builder.insertSibling(UIMenu(title: "Format", identifier: .format, children: menus), afterMenu: .edit)
    }

    private static func command(_ sender: UICommand) -> BlockCommand? {
        guard let index = sender.propertyList as? Int, entries.indices.contains(index) else { return nil }
        return entries[index].command
    }

    static func validate(_ sender: UICommand) {
        guard let command = command(sender) else { return }
        guard let state = AppState.shared.writing?.state, command != .toggleDone || state.kind == .todo else { return sender.attributes = .disabled }
        sender.attributes = []
        sender.state = switch command {
        case .turnInto(let kind): state.kind == kind ? .on : .off
        case .style(let style): state.styles.contains(style) ? .on : .off
        default: .off
        }
    }

    static func run(_ sender: UICommand) { if let command = command(sender) { AppState.shared.writing?.run(command) } }
}
