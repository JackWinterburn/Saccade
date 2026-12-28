import SwiftUI

extension EnvironmentValues {
    /// Shows and hides the list of notes beside the open one. Nil where there's no room for it.
    @Entry var notesSidebar: Binding<Bool>?
}

/// Every note, in its folders, beside the one that's open. In order of name, because the most recent first would shuffle
/// the list with every word typed.
struct NotesSidebar: View {
    let library: Library
    let open: Note
    let actions: LibraryActions
    @State private var query = ""
    @State private var expanded: Set<UUID> = []

    private enum Row: Identifiable {
        case folder(Folder, depth: Int), note(Note, depth: Int)

        var id: UUID {
            switch self {
            case .folder(let folder, _): folder.id
            case .note(let note, _): note.id
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            List {
                if query.isEmpty {
                    ForEach(rows(in: nil, depth: 0)) { row in
                        switch row {
                        case .folder(let folder, let depth): folderRow(folder, depth)
                        case .note(let note, let depth): noteRow(note, depth)
                        }
                    }
                } else {
                    ForEach(Self.inOrder(library.search(query))) { noteRow($0, 0) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 36)
            .overlay { if !query.isEmpty, library.search(query).isEmpty { ContentUnavailableView.search(text: query) } }
        }
        .background(Theme.desk)
        .overlay(alignment: .trailing) { Theme.hairline.frame(width: 0.5).ignoresSafeArea() }
        .onChange(of: open.id, initial: true) { reveal() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notes")
    }

    private var header: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.quiet)
                TextField("Search notes", text: $query).textFieldStyle(.plain).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.quiet) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Color(UIColor.tertiarySystemFill), in: .capsule)
            Menu { NewNoteButtons(actions: actions) } label: { BarIcon(symbol: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("New")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
    }

    // MARK: Rows

    private static func inOrder(_ notes: [Note]) -> [Note] {
        notes.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.createdAt < $1.createdAt : order == .orderedAscending
        }
    }

    private func rows(in folder: UUID?, depth: Int) -> [Row] {
        library.tree.children(of: folder).flatMap { child in
            [Row.folder(child, depth: depth)] + (expanded.contains(child.id) ? rows(in: child.id, depth: depth + 1) : [])
        } + Self.inOrder(folder.map { library.notes(in: .folder($0)) } ?? library.notes(in: .unsorted)).map { .note($0, depth: depth) }
    }

    private func folderRow(_ folder: Folder, _ depth: Int) -> some View {
        let isOpen = expanded.contains(folder.id)
        return Button { withAnimation(.snappy(duration: 0.2)) { expanded.formSymmetricDifference([folder.id]) } } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(folder.color.color).frame(width: 20)
                Text(folder.name).lineLimit(1).foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.quiet)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .modifier(SidebarRow(depth: depth))
        }
        .modifier(SidebarCell(isOn: false))
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }

    private func noteRow(_ note: Note, _ depth: Int) -> some View {
        let isOn = note.id == open.id
        return Button { if !isOn { actions.open(note) } } label: {
            HStack(spacing: 8) {
                Image(systemName: note.kind.symbol).font(.footnote).foregroundStyle(isOn ? Theme.accent : Theme.quiet).frame(width: 20)
                Text(note.title).lineLimit(1).foregroundStyle(Theme.ink).fontWeight(isOn ? .semibold : .regular)
                Spacer(minLength: 0)
            }
            .modifier(SidebarRow(depth: depth))
        }
        .modifier(SidebarCell(isOn: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Opens the folders around the open note.
    private func reveal() { if let folder = open.folder { expanded.formUnion(library.tree.path(to: folder).map(\.id)) } }
}

private struct SidebarRow: ViewModifier {
    let depth: Int

    func body(content: Content) -> some View {
        content
            .font(.subheadline)
            .padding(.leading, CGFloat(min(depth, 6)) * 16 + 10)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(.rect)
    }
}

/// Goes on the outside of a row; a list ignores these set any deeper.
private struct SidebarCell: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .listRowSeparator(.hidden)
            .listRowBackground(RoundedRectangle(cornerRadius: 9).fill(isOn ? Theme.accent.opacity(0.15) : .clear).padding(.horizontal, 8))
    }
}
