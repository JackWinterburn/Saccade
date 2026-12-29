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
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.quiet)
                    TextField("Search, or name a new document", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .focused($isSearching)
                        .onSubmit { if !typed.isEmpty { pickFirst() } }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color(UIColor.tertiarySystemFill), in: .capsule)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                List {
                    if typed.isEmpty { create }
                    ForEach(found) { note in
                        row(note.title, NoteIcon(note: note, library: library), library.tree[note.folder]?.name) { onPick(note) }
                    }
                    if !typed.isEmpty { create }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(Theme.desk)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { isSearching = true }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var create: some View {
        if let newName { row("New document “\(newName)”", Image(systemName: "plus"), nil) { onCreate(newName) } }
    }

    private func pickFirst() {
        if let first = found.first { onPick(first) } else if let newName { onCreate(newName) }
        dismiss()
    }

    private func row(_ title: String, _ icon: some View, _ folder: String?, action: @escaping () -> Void) -> some View {
        Button { action(); dismiss() } label: {
            HStack(spacing: 12) {
                icon.font(.subheadline).foregroundStyle(Theme.quiet).frame(width: 22)
                Text(title).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                if let folder { Text(folder).font(.subheadline).foregroundStyle(Theme.quiet).lineLimit(1) }
            }
            .frame(minHeight: 30)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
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
        LinkedFrom(library: library, note: note)
    }
}

/// The notes that link to this one.
private struct LinkedFrom: View {
    let library: Library
    let note: Note

    var body: some View {
        let notes = library.linking(to: note.id)
        if !notes.isEmpty {
            Menu("Linked from", systemImage: "link") {
                ForEach(notes) { note in
                    Button { AppState.shared.actions.open(note) } label: {
                        Label { Text(note.title) } icon: {
                            if let emoji = library.icon(of: note).flatMap(UIImage.init(emoji:)) { Image(uiImage: emoji).renderingMode(.original) } else { Image(systemName: note.kind.symbol) }
                        }
                    }
                }
            }
        }
    }
}
