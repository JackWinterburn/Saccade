import GameController
import SwiftUI
import UIKit

/// Keys that do something, and how they're written.
struct Shortcut: Hashable {
    let input: String
    private let flags: Int

    var modifiers: UIKeyModifierFlags { UIKeyModifierFlags(rawValue: flags) }

    init(_ input: String, _ modifiers: UIKeyModifierFlags = []) {
        self.input = input
        flags = modifiers.rawValue
    }

    /// Without ⌘ or ⌃ a key is also something people type, so it only works while there's nowhere to type.
    var isPlain: Bool { modifiers.isDisjoint(with: [.command, .control]) }

    /// In the order Apple writes them.
    var label: String {
        let marks: [(UIKeyModifierFlags, String)] = [(.control, "⌃"), (.alternate, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return marks.filter { modifiers.contains($0.0) }.map(\.1).joined() + (Self.names[input] ?? input.uppercased())
    }

    private static let names = [
        UIKeyCommand.inputUpArrow: "↑", UIKeyCommand.inputDownArrow: "↓", UIKeyCommand.inputLeftArrow: "←", UIKeyCommand.inputRightArrow: "→",
        UIKeyCommand.inputEscape: "Esc", UIKeyCommand.inputDelete: "⌫", " ": "Space", "\r": "↩", "\t": "Tab", "=": "+",
    ]

    /// Whether there are keys to press, so nobody on a phone is shown shortcuts they can't use.
    @MainActor static var hasKeyboard: Bool { EditorModel.isMac || GCKeyboard.coalesced != nil }
}

/// A shortcut, drawn as it's written on the keys.
struct KeyCaps: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.quiet)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 22)
            .background(Color(UIColor.tertiarySystemFill), in: .rect(cornerRadius: 6))
    }
}
