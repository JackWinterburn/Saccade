import SwiftUI

/// Chooses a note, or makes a document with the name typed.
struct NotePicker: View {
    let library: Library
    let title: LocalizedStringKey
    /// Shown while nothing is typed, as the name for a new document.
    var suggestion: String?
    let includes: (Note) -> Bool
    let onPick: (Note) -> Void
    let onCreate: (String) -> Void
    @State private var query = ""
    @FocusState private var isSearching: Bool
    @Environment(\.dismiss) private var dismiss

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var found: [Note] {
        let all = library.active.filter(includes)
        guard !typed.isEmpty else { return all.sorted { $0.lastEdited > $1.lastEdited } }
        // Names that start with what's typed come first.
        return all.filter { $0.title.localizedCaseInsensitiveContains(typed) }.sorted {
            let a = starts($0), b = starts($1)
            return a == b ? $0.lastEdited > $1.lastEdited : a
        }
    }

    private func starts(_ note: Note) -> Bool { note.title.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }

    private var newName: String? {
        guard !typed.isEmpty else { return suggestion }
        return found.contains { $0.title.localizedCaseInsensitiveCompare(typed) == .orderedSame } ? nil : typed
    }

    var body: some View {
        KitSheet(title, cancel: { dismiss() }) {
            VStack(spacing: 0) {
                KitSearchField("Search, or name a new document", text: $query, focused: $isSearching)
                    .autocorrectionDisabled()
                    .onSubmit { if !typed.isEmpty { pickFirst() } }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if typed.isEmpty { create }
                        ForEach(found) { note in
                            row(note.title, NoteIcon(note: note, library: library), library.tree[note.folder]?.name) { onPick(note) }
                        }
                        if !typed.isEmpty { create }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
        .onAppear { isSearching = true }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var create: some View {
        if let newName { row("New document “\(newName)”", KitIcon("plus"), nil) { onCreate(newName) } }
    }

    private func pickFirst() {
        if let first = found.first { onPick(first) } else if let newName { onCreate(newName) }
        dismiss()
    }

    private func row(_ title: String, _ icon: some View, _ folder: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button { action(); dismiss() } label: {
                HStack(spacing: 12) {
                    icon.foregroundStyle(Theme.ink).frame(minWidth: 22)
                    Text(title).kitText(.body).multilineTextAlignment(.leading).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if let folder { Text(folder).kitText(.detail, color: Theme.inkThree).lineLimit(1) }
                }
                .padding(.vertical, 6)
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            Theme.hairline.frame(height: 1).accessibilityHidden(true)
        }
    }
}

/// The part of the More menu that's the same for every kind of note.
struct NoteSection: View {
    let library: Library
    let note: Note

    var body: some View {
        Divider()
        ActionButton(.favourite)
        ActionButton(.move)
        ActionButton(.showInGraph)
        LinkedFrom(library: library, note: note)
    }
}

/// The notes that link to this one.
private struct LinkedFrom: View {
    let library: Library
    let note: Note
    /// Set in the kit's menu, where a system submenu would do nothing.
    @Environment(KitMenuModel.self) private var menu: KitMenuModel?

    var body: some View {
        let notes = library.linking(to: note.id)
        if !notes.isEmpty {
            if menu != nil {
                KitSubmenu("Linked from", icon: "link") { buttons(notes) }
            } else {
                Menu { buttons(notes) } label: { Label("Linked from", kit: "link") }
            }
        }
    }

    private func buttons(_ notes: [Note]) -> some View {
        ForEach(notes) { note in
            Button { AppState.shared.actions.open(note) } label: {
                if let emoji = library.icon(of: note).flatMap(UIImage.init(emoji:)) {
                    Label { Text(note.title) } icon: { Image(uiImage: emoji).renderingMode(.original) }
                } else {
                    Label(note.title, kit: note.kind.symbol)
                }
            }
        }
    }
}
