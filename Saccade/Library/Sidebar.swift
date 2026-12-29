import SwiftUI

extension EnvironmentValues {
    /// Whether the notes are in view beside the sidebar. Its own size class is always compact, so it can't tell.
    @Entry var sidebarIsBeside = false
}

/// The places and folders, and the notes inside any that are unfolded. The same one is there beside the library and beside
/// an open note.
struct Sidebar: View {
    let library: Library
    @Bindable var browser: LibraryBrowser
    let actions: LibraryActions
    /// The note on screen, if there is one.
    let open: Note?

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
        ScrollViewReader { list in
            rows
                // Once whatever it's in has unfolded. It moves only if the note is out of sight.
                .task(id: open?.id) {
                    guard let id = open?.id else { return }
                    try? await Task.sleep(for: .milliseconds(100))
                    if !Task.isCancelled { withAnimation { list.scrollTo(id) } }
                }
        }
    }

    private var rows: some View {
        List {
            Section {
                row(.all)
                unfolding(.favourites)
                unfolding(.unsorted)
            }
            Section {
                ForEach(contents(of: nil, depth: 0)) { row in
                    switch row {
                    case .folder(let folder, let depth): folderRow(folder, depth)
                    case .note(let note, let depth): noteRow(note, depth, in: .folder(note.folder ?? note.id))
                    }
                }
                Button { browser.sheet = .folder(nil, parent: nil) } label: {
                    Label { Text("New folder") } icon: { Image(systemName: "folder.badge.plus").foregroundStyle(Theme.accent) }
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SidebarRow(target: .top, drops: browser.drops))
            } header: {
                Text("Folders")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DropMark(drops: browser.drops, target: .top))
            }
            databases
            Section {
                row(.trash)
                Button { AppState.shared.showSettings() } label: {
                    Label { Text("Settings").foregroundStyle(Theme.ink) } icon: { Image(systemName: "gearshape").foregroundStyle(Theme.accent) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("settings")
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.sidebar)
        .onAppear {
            browser.drops.dragging = { [browser] in browser.dragging }
            browser.drops.canDrop = actions.canDrop
            browser.drops.drop = actions.drop
        }
        .sensoryFeedback(.selection, trigger: browser.drops.target) { $1 != nil }
        .task(id: browser.drops.target) { await unfoldUnderDrag() }
        .navigationTitle("Saccade")
        .onChange(of: browser.place, initial: true) { reveal() }
        .onChange(of: library.tree) { reveal() }
    }

    private var databases: some View {
        Section {
            ForEach(library.databases.active) { database in row(.database(database.id)).contextMenu { DatabaseMenu(id: database.id) } }
            Button { actions.newDatabase() } label: {
                Label { Text("New database") } icon: { Image(systemName: "plus").foregroundStyle(Theme.accent) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .listRowBackground(Color.clear)
        } header: { Text("Databases") }
    }

    // MARK: Places

    private func row(_ place: Place, unfolds: Bool = false) -> some View {
        HStack(spacing: 4) {
            PlaceRow(place: place, library: library, isOn: isOn(place)) { actions.go(to: place) } title: {
                Label { Text(place.title(in: library)).lineLimit(1) } icon: { Image(systemName: place.symbol).foregroundStyle(Theme.accent) }
            }
            if unfolds, !library.notes(in: place).isEmpty { chevron(place, place.title(in: library)) }
        }
        .buttonStyle(.borderless) // so each button in the row gets only its own taps
        .modifier(SidebarRow(isOn: isOn(place), target: .place(place), drops: browser.drops))
    }

    /// A place, with its notes under it if it's unfolded.
    @ViewBuilder private func unfolding(_ place: Place) -> some View {
        row(place, unfolds: true)
        if browser.unfolded.contains(place) { ForEach(Self.inOrder(library.notes(in: place))) { noteRow($0, 1, in: place) } }
    }

    /// The folders and notes that aren't inside a closed folder.
    private func contents(of id: UUID?, depth: Int) -> [Row] {
        library.tree.children(of: id).flatMap { folder -> [Row] in
            guard browser.unfolded.contains(.folder(folder.id)) else { return [.folder(folder, depth: depth)] }
            return [.folder(folder, depth: depth)] + contents(of: folder.id, depth: depth + 1)
                + Self.inOrder(library.notes(in: .folder(folder.id))).map { .note($0, depth: depth + 1) }
        }
    }

    private func folderRow(_ folder: Folder, _ depth: Int) -> some View {
        let place = Place.folder(folder.id)
        return HStack(spacing: 4) {
            PlaceRow(place: place, library: library, isOn: isOn(place)) { actions.go(to: place) } title: {
                Label { Text(folder.name).lineLimit(1) } icon: { Image(systemName: "folder.fill").foregroundStyle(folder.color.color) }
            }
            if !library.tree.children(of: folder.id).isEmpty || !library.notes(in: place).isEmpty { chevron(place, folder.name) }
        }
        .buttonStyle(.borderless)
        .padding(.leading, Self.indent(depth))
        .contextMenu { FolderMenu(folder: folder, library: library, browser: browser) }
        .libraryDrag(.folder(folder.id), browser)
        .modifier(SidebarRow(isOn: isOn(place), target: .place(place), drops: browser.drops))
    }

    private func chevron(_ place: Place, _ name: String) -> some View {
        let isOpen = browser.unfolded.contains(place)
        return Button { withAnimation(.snappy(duration: 0.2)) { browser.unfolded.formSymmetricDifference([place]) } } label: {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
    }

    // MARK: Notes

    /// Something dropped on a note goes where that note is.
    private func noteRow(_ note: Note, _ depth: Int, in place: Place) -> some View {
        let isOn = note.id == open?.id
        return Button { if !isOn { actions.open(note) } } label: {
            Label { Text(note.title).lineLimit(1) } icon: { NoteIcon(note: note, library: library).foregroundStyle(isOn ? Theme.accent : Theme.quiet) }
                .foregroundStyle(Theme.ink)
                .fontWeight(isOn ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .padding(.leading, Self.indent(depth))
        .contextMenu { NoteMenu(note: note, library: library, browser: browser, isOpen: isOn) { library.toggleFavourite(note.id) } delete: { library.trash(note.id) } }
        .libraryDrag(.note(note.id), browser)
        .modifier(SidebarRow(isOn: isOn, target: .place(place), drops: browser.drops))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// By name, because the most recent first would shuffle them with every word typed.
    private static func inOrder(_ notes: [Note]) -> [Note] {
        notes.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.createdAt < $1.createdAt : order == .orderedAscending
        }
    }

    private static func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 6)) * 20 }

    // MARK: Going places

    private func isOn(_ place: Place) -> Bool { open == nil && browser.place == place }

    /// Holding something over a closed folder opens it, to get to what's inside.
    private func unfoldUnderDrag() async {
        guard case .place(let place) = browser.drops.target, case .folder(let id) = place, !browser.unfolded.contains(place),
              !library.tree.children(of: id).isEmpty || !library.notes(in: place).isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(700))
        if !Task.isCancelled { withAnimation(.snappy(duration: 0.2)) { _ = browser.unfolded.insert(place) } }
    }

    /// Unfolds the folders around the one on screen, so it can always be seen.
    private func reveal() {
        if case .folder(let id) = browser.place { browser.unfolded.formUnion(library.tree.path(to: id).dropLast().map { .folder($0.id) }) }
    }
}

/// The colour behind a row, and where it is for anything dropped on it. Goes on the outside, as a list ignores backgrounds
/// set any deeper.
private struct SidebarRow: ViewModifier {
    var isOn = false
    let target: DropTarget
    let drops: SidebarDrops
    /// On iPhone the sidebar is a screen of its own, so nothing in it is open yet.
    @Environment(\.sidebarIsBeside) private var isBeside

    func body(content: Content) -> some View {
        content
            .background(DropMark(drops: drops, target: target))
            .listRowBackground(RoundedRectangle(cornerRadius: 10).fill(drops.target == target ? Theme.accent.opacity(0.3) : isOn && isBeside ? Theme.accent.opacity(0.15) : .clear))
    }
}

/// `List(selection:)` would do this, but a split view empties the notes side's stack of folders whenever that changes.
private struct PlaceRow<Title: View>: View {
    let place: Place
    let library: Library
    let isOn: Bool
    let go: () -> Void
    @ViewBuilder let title: Title
    @Environment(\.sidebarIsBeside) private var isBeside

    var body: some View {
        let count = library.count(in: place), isOn = isOn && isBeside
        Button(action: go) {
            HStack {
                title.foregroundStyle(Theme.ink).fontWeight(isOn ? .semibold : .regular)
                Spacer(minLength: 8)
                if count > 0 { Text("\(count)").monospacedDigit().foregroundStyle(Theme.quiet) }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private extension Library {
    func count(in place: Place) -> Int {
        switch place {
        case .database(let id): databases.items(in: id).values.count { !$0.isDeleted }
        case .trash: trashed.count + databases.deleted.count + databases.deletedItems.count
        default: notes(in: place).count
        }
    }
}

struct DatabaseMenu: View {
    let id: UUID

    var body: some View {
        Button("Rename", systemImage: "pencil") {
            AppState.shared.browser.namingDatabase = id
            AppState.shared.actions.go(to: .database(id))
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { AppState.shared.actions.delete(database: id) }
    }
}

/// What can be done to a note, wherever it appears.
struct NoteMenu: View {
    let note: Note
    let library: Library
    let browser: LibraryBrowser
    /// It has its own way of being renamed then, and can't be deleted from under someone.
    var isOpen = false
    let favourite: () -> Void
    let delete: () -> Void

    var body: some View {
        if !isOpen { Button("Rename", systemImage: "pencil") { browser.renaming = note } }
        Button("Move to…", systemImage: "folder") { browser.sheet = .moveNotes([note.id]) }
        Button(note.favourite ? "Remove from favourites" : "Add to favourites", systemImage: note.favourite ? "star.slash" : "star", action: favourite)
        if !isOpen {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
    }
}
