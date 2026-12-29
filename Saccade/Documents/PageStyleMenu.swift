import Forme
import SwiftUI

/// The open document's font, size and width, for its More menu.
struct PageStyleMenu: View {
    let editor: BlockEditor
    /// A phone's lines are always as wide as they can be.
    let offersWidth: Bool

    var body: some View {
        @Bindable var editor = editor
        let style = $editor.pageStyle
        KitSubmenu("Page style", icon: "textformat") {
            KitMenuChoice("Font", selection: style.font, options: DocumentFont.allCases, name: { $0.title })
            Toggle(AppAction.smallText.title, isOn: style.isSmall)
            if offersWidth { Toggle(AppAction.fullWidth.title, isOn: style.isWide) }
        }
    }
}

/// How much is written, or selected, as a line in a menu.
struct WordCountLine: View {
    let editor: BlockEditor

    var body: some View {
        // Without this the menu shows what it did the last time. It's only worked out when the menu opens, however much is typed.
        let _ = editor.revision
        let text = Self.text(editor)
        Button {} label: {
            Text(text.title)
            Text(text.detail)
        }
        .disabled(true)
    }

    static func text(_ editor: BlockEditor) -> (title: String, detail: String) {
        let selected = editor.selectionWordCount, count = selected ?? editor.wordCount
        func number(_ count: Int, _ unit: String) -> String { "\(count.formatted()) \(unit)\(count == 1 ? "" : "s")" }
        return (number(count.words, "word") + (selected == nil ? "" : " selected"),
                number(count.characters, "character") + (count.minutes == 0 ? "" : ", \(count.minutes.formatted()) min read"))
    }
}
