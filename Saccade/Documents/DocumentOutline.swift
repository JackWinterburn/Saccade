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
    @Environment(\.dismiss) private var dismiss

    /// The biggest heading used, so a document without a heading 1 isn't all indented.
    private var top: Int { headings.map(\.level).min() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if headings.isEmpty {
                Text("Headings in this document are listed here.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .padding(20)
            } else {
                ScrollView {
                    VStack(spacing: 0) { ForEach(headings) { row($0) } }.padding(.vertical, 8)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: headings.count < 10)
            }
            if !foldable.isEmpty {
                Divider()
                HStack {
                    Button("Fold all") { fold(foldable) }.disabled(folded.count == foldable.count)
                    Spacer()
                    Button("Unfold all") { fold([]) }.disabled(folded.isEmpty)
                }
                .font(.subheadline)
                .padding(.horizontal, 20)
                .frame(height: 44)
            }
            Divider()
            places.font(.subheadline).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 300)
        .onAppear {
            isFloating = editor.settings.floatingContents ?? editor.floatsContents
            (headings, foldable) = (editor.headings, editor.foldable)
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
            }
            Toggle(isOn: Binding { isFloating } set: { float($0) }) {
                Text("Contents at the side")
                Text("Shown when the window is wide enough").font(.caption).foregroundStyle(Theme.quiet)
            }
        }
    }

    /// Where the caret is, or was.
    static func insertContents(in editor: BlockEditor) { editor.insert([Block(.contents)]) }

    private func float(_ isOn: Bool) {
        isFloating = isOn
        editor.floatContents(isOn)
    }

    private func row(_ heading: BlockEditor.Heading) -> some View {
        Button {
            dismiss()
            editor.reveal(heading.id)
        } label: {
            Text(heading.title.isEmpty ? "Untitled" : heading.title)
                .font(.subheadline)
                .fontWeight(heading.level == top ? .semibold : .regular)
                .foregroundStyle(heading.title.isEmpty ? Theme.quiet : Theme.ink)
                .lineLimit(1)
                .padding(.leading, CGFloat(heading.level - top) * 16 + 20)
                .padding(.trailing, 20)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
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
