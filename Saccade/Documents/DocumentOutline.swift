import Forme
import SwiftUI

/// A document's headings, to jump to and to fold, and the other places they can be listed.
struct DocumentOutline: View {
    let editor: BlockEditor
    @State private var headings: [BlockEditor.Heading] = []
    @State private var folded: Set<UUID> = []
    /// The headings, and the toggles, which aren't listed.
    @State private var foldable: Set<UUID> = []
    @State private var isFloating = true
    /// The heading the caret is under.
    @State private var current: UUID?
    @Environment(\.dismiss) private var dismiss

    /// The biggest heading used, so a document without a heading 1 isn't all indented.
    private var top: Int { headings.map(\.level).min() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if headings.isEmpty {
                Text("Headings in this document are listed here.")
                    .kitText(.description, color: Theme.inkTwo)
                    .padding(20)
            } else {
                ScrollView {
                    VStack(spacing: 0) { ForEach(headings) { row($0) } }.padding(6)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: headings.count < 10)
            }
            if !foldable.isEmpty {
                line
                HStack {
                    Button("Fold all") { fold(foldable) }.disabled(folded.count == foldable.count)
                    Spacer()
                    Button("Unfold all") { fold([]) }.disabled(folded.isEmpty)
                }
                .buttonStyle(.kit(.quiet))
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
            }
            line
            places.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 300)
        .background(Theme.card)
        .onAppear {
            isFloating = editor.settings.floatingContents ?? editor.floatsContents
            (headings, foldable) = (editor.headings, editor.foldable)
            current = heading(over: editor.caretBlock)
            folded = editor.folded.intersection(foldable)
        }
    }

    private var places: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !editor.hasContents {
                Button("Insert a table of contents") {
                    dismiss()
                    Self.insertContents(in: editor)
                }
                .buttonStyle(.kit(.plain, fills: true))
            }
            Toggle(isOn: Binding { isFloating } set: { float($0) }) {
                Text("Contents at the side")
                Text("Shown when the window is wide enough")
            }
            .toggleStyle(.kit)
        }
    }

    private var line: some View { Theme.hairline.frame(height: 1).accessibilityHidden(true) }

    /// The last heading at or before a block.
    private func heading(over block: UUID) -> UUID? {
        let order = editor.document.blocks.map(\.id)
        guard let caret = order.firstIndex(of: block) else { return nil }
        let above = Set(order[...caret])
        return editor.headings.last { above.contains($0.id) }?.id
    }

    /// Where the caret is, or was.
    static func insertContents(in editor: BlockEditor) { editor.insert([Block(.contents)]) }

    private func float(_ isOn: Bool) {
        isFloating = isOn
        editor.floatContents(isOn)
    }

    private func row(_ heading: BlockEditor.Heading) -> some View {
        let isCurrent = heading.id == current
        return Button {
            dismiss()
            editor.reveal(heading.id)
        } label: {
            Text(heading.title.isEmpty ? "Untitled" : heading.title)
                .font(.kit(.body, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(heading.title.isEmpty ? Theme.inkThree : Theme.ink)
                .lineLimit(1)
                .padding(.leading, CGFloat(heading.level - top) * 14 + 10)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(isCurrent ? Theme.selected : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func fold(_ ids: Set<UUID>) {
        editor.folded = ids
        editor.onFold?()
        folded = ids
    }
}

extension BlockEditor {
    /// Lists the headings beside this document or doesn't. What's already the default isn't kept in the document.
    func floatContents(_ isOn: Bool) {
        set(DocumentSettings.floatingContentsKey, to: isOn == floatsContents ? nil : .bool(isOn), name: "Contents")
    }
}
