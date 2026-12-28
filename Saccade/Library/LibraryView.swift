import SwiftUI

/// The sidebar of places and folders, and the notes in whichever one is open. On iPhone the two become a single stack
/// of screens, with the folder list one step back from the notes.
struct LibraryView: View {
    let library: Library
    @Bindable var browser: LibraryBrowser
    let actions: LibraryActions
    @State private var column = NavigationSplitViewColumn.detail
    @State private var newTitle = ""
    /// The first notes screen, and the folders opened on top of it. They follow `browser.place`, and Back changes it.
    @State private var root = Place.all
    @State private var path: [UUID] = []
    @State private var hasAppeared = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView(columnVisibility: $browser.columns, preferredCompactColumn: $column) {
            Sidebar(library: library, browser: browser, column: $column)
                .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 360)
                .environment(\.sidebarIsBeside, sizeClass == .regular)
        } detail: {
            NavigationStack(path: $path) {
                PlaceView(place: root, library: library, browser: browser, actions: actions)
                    .id(root)
                    .navigationDestination(for: UUID.self) { id in
                        PlaceView(place: .folder(id), library: library, browser: browser, actions: actions)
                    }
            }
        }
        .onDisappear { browser.columns = .automatic }
        .sheet(item: $browser.sheet) { sheet in
            switch sheet {
            case .folder(let folder, let parent): FolderEditor(library: library, folder: folder, parent: parent)
            case .moveNotes(let ids): MoveSheet(library: library, moving: .notes(ids))
            case .moveFolder(let folder): MoveSheet(library: library, moving: .folder(folder))
            }
        }
        .alert("Rename", isPresented: Binding { browser.renaming != nil } set: { if !$0 { browser.renaming = nil } }, presenting: browser.renaming) { note in
            TextField("Title", text: $newTitle)
            Button("Rename") { library.rename(note.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: browser.renaming) { _, note in if let note { newTitle = note.title } }
        .alert("Delete “\(browser.deleting?.name ?? "")”?", isPresented: Binding { browser.deleting != nil } set: { if !$0 { browser.deleting = nil } }, presenting: browser.deleting) { folder in
            Button("Delete folder and notes", role: .destructive) { delete(folder, keepingNotes: false) }
            Button("Delete folder, keep notes") { delete(folder, keepingNotes: true) }
            Button("Cancel", role: .cancel) {}
        } message: { folder in
            let home = library.tree.path(to: folder.id).dropLast().last?.name ?? "Unsorted"
            Text("Notes in it, and in any folders inside it, can go to Recently deleted or move to \(home).")
        }
        .onChange(of: browser.place, initial: true) { follow() }
        .onChange(of: library.tree) { follow() }
        .onChange(of: library.loaded) { follow() }
        .onChange(of: path) { _, path in
            if let last = path.last { browser.place = .folder(last) } else if case .folder = browser.place { browser.place = .all }
        }
    }

    private func delete(_ folder: Folder, keepingNotes: Bool) {
        // Step out first, so the screen never shows a folder that has gone.
        if case .folder(let id) = browser.place, library.tree.family(of: folder.id).contains(id) {
            browser.place = library.tree.path(to: folder.id).dropLast().last.map { .folder($0.id) } ?? .all
        }
        library.deleteFolder(folder.id, keepingNotes: keepingNotes)
    }

    /// Brings the screens in line with the place. Each folder is pushed on top of the one it's in, so Back goes up a level.
    private func follow() {
        guard case .folder(let id) = browser.place else {
            root = browser.place
            path = []
            hasAppeared = true
            return
        }
        guard library.loaded else { return }
        // The folder may have been deleted, here or on another device.
        guard library.tree[id] != nil else { return browser.place = .all }
        root = .all
        let folders = library.tree.path(to: id).map(\.id)
        // Coming back to a folder, from a note or a fresh start, should look as if it was never left.
        var transaction = Transaction()
        transaction.disablesAnimations = !hasAppeared
        withTransaction(transaction) { path = folders }
        hasAppeared = true
    }
}

// MARK: - Sidebar

private extension EnvironmentValues {
    /// Whether the notes are in view beside the sidebar. Its own size class is always compact, so it can't tell.
    @Entry var sidebarIsBeside = false
}

private struct Sidebar: View {
    let library: Library
    let browser: LibraryBrowser
    @Binding var column: NavigationSplitViewColumn
    @State private var expanded: Set<UUID> = []

    var body: some View {
        List {
            Section {
                row(.all)
                row(.favourites)
                row(.unsorted)
            }
            Section("Folders") {
                ForEach(folderRows(under: nil, depth: 0), content: folderRow)
                Button("New folder", systemImage: "folder.badge.plus") { browser.sheet = .folder(nil, parent: nil) }
                    .foregroundStyle(Theme.accent)
            }
            Section { row(.trash) }
        }
        .listStyle(.sidebar)
        .navigationTitle("Saccade")
        .onChange(of: browser.place, initial: true) { reveal() }
        .onChange(of: library.tree) { reveal() }
    }

    private func row(_ place: Place) -> some View {
        PlaceRow(place: place, library: library, browser: browser, column: $column) {
            Label { Text(place.title(in: library)) } icon: { Image(systemName: place.symbol).foregroundStyle(Theme.accent) }
        }
        .modifier(UnsortedDrop(library: library, isOn: place == .unsorted))
        .modifier(RowHighlight(place: place, browser: browser))
    }

    /// The folders that aren't inside a closed one.
    private func folderRows(under id: UUID?, depth: Int) -> [FolderTree.Row] {
        library.tree.children(of: id).flatMap { folder in
            [FolderTree.Row(folder: folder, depth: depth)] + (expanded.contains(folder.id) ? folderRows(under: folder.id, depth: depth + 1) : [])
        }
    }

    private func folderRow(_ row: FolderTree.Row) -> some View {
        let folder = row.folder, isOpen = expanded.contains(folder.id)
        return HStack(spacing: 4) {
            PlaceRow(place: .folder(folder.id), library: library, browser: browser, column: $column) {
                Label { Text(folder.name).lineLimit(1) } icon: { Image(systemName: "folder.fill").foregroundStyle(folder.color.color) }
            }
            if !library.tree.children(of: folder.id).isEmpty {
                Button { withAnimation(.snappy(duration: 0.2)) { expanded.formSymmetricDifference([folder.id]) } } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .accessibilityLabel(isOpen ? "Close \(folder.name)" : "Open \(folder.name)")
            }
        }
        .buttonStyle(.borderless) // so each button in the row gets only its own taps
        .padding(.leading, CGFloat(min(row.depth, 6)) * 20)
        .contextMenu { FolderMenu(folder: folder, library: library, browser: browser) }
        .draggable(LibraryItem.folder(folder.id))
        .libraryDrop(library, into: folder.id)
        .modifier(RowHighlight(place: .folder(folder.id), browser: browser))
    }

    /// Opens the folders around the one on screen, so it can always be seen.
    private func reveal() {
        if case .folder(let id) = browser.place { expanded.formUnion(library.tree.path(to: id).dropLast().map(\.id)) }
    }
}

private struct UnsortedDrop: ViewModifier {
    let library: Library
    let isOn: Bool

    func body(content: Content) -> some View { if isOn { content.libraryDrop(library, into: nil) } else { content } }
}

/// Goes on the outside of a row; a list ignores backgrounds set any deeper.
private struct RowHighlight: ViewModifier {
    let place: Place
    let browser: LibraryBrowser
    @Environment(\.sidebarIsBeside) private var isBeside

    func body(content: Content) -> some View {
        content.listRowBackground(RoundedRectangle(cornerRadius: 10).fill(browser.place == place && isBeside ? Theme.accent.opacity(0.15) : .clear))
    }
}

/// `List(selection:)` would do this, but a split view empties the notes side's stack of folders whenever that changes.
private struct PlaceRow<Title: View>: View {
    let place: Place
    let library: Library
    let browser: LibraryBrowser
    @Binding var column: NavigationSplitViewColumn
    @ViewBuilder let title: Title
    @Environment(\.sidebarIsBeside) private var isBeside

    /// On iPhone the sidebar is a screen of its own, so nothing in it is open yet.
    private var isOn: Bool { browser.place == place && isBeside }

    var body: some View {
        let count = library.notes(in: place).count
        Button {
            browser.place = place
            column = .detail
        } label: {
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
