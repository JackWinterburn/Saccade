import Forme
import SwiftUI

/// A document's headings, to jump to and to fold.
struct DocumentOutline: View {
    let editor: BlockEditor
    @State private var headings: [BlockEditor.Heading] = []
    @State private var folded: Set<UUID> = []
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
                Divider()
                HStack {
                    Button("Fold all") { fold(Set(headings.map(\.id))) }.disabled(folded.count == headings.count)
                    Spacer()
                    Button("Unfold all") { fold([]) }.disabled(folded.isEmpty)
                }
                .font(.subheadline)
                .padding(.horizontal, 20)
                .frame(height: 44)
            }
        }
        .frame(width: 300)
        .onAppear { (headings, folded) = (editor.headings, editor.folded.intersection(editor.headings.map(\.id))) }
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
