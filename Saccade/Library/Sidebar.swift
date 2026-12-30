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

    @Environment(\.sidebarIsBeside) private var isBeside
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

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
            row(.all)
            row(.graph)
            unfolding(.favourites)
            unfolding(.unsorted)
            heading("Folders")
                .background(DropMark(drops: browser.drops, target: .top))
                .sidebarLine()
            ForEach(contents(of: nil, depth: 0)) { row in
                switch row {
                case .folder(let folder, let depth): folderRow(folder, depth)
                case .note(let note, let depth): noteRow(note, depth, in: .folder(note.folder ?? note.id))
                }
            }
            quietRow("New folder", icon: "plus") { browser.sheet = .folder(nil, parent: nil) }
                .modifier(SidebarRow(target: .top, drops: browser.drops))
            databases
            Color.clear.frame(height: 16).accessibilityHidden(true).sidebarLine()
            row(.trash)
            quietRow("Settings", icon: "gearshape") { AppState.shared.showSettings() }
                .accessibilityIdentifier("settings")
                .modifier(SidebarRow(drops: browser.drops))
        }
        // Plain, and none of its look. It stays a list because dropping relies on the collection view behind it.
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear {
            browser.drops.dragging = { [browser] in browser.dragging }
            browser.drops.canDrop = actions.canDrop
            browser.drops.drop = actions.drop
        }
        .sensoryFeedback(.selection, trigger: browser.drops.target) { $1 != nil }
        .task(id: browser.drops.target) { await unfoldUnderDrag() }
        .navigationTitle("Saccade")
        // Its button to hide the sidebar goes with the bar, so ours is in the header.
        .toolbar(removing: .sidebarToggle)
        .kitHidesBar()
        .onChange(of: browser.place, initial: true) { reveal() }
        // Only on the way to one, so that they stay folded away when the app opens again.
        .onChange(of: browser.place) { _, place in if case .database = place { browser.showsDatabases = true } }
        .onChange(of: library.tree) { reveal() }
    }

    /// Beside the notes there's a button to put the sidebar away. On its own screen it has a title.
    @ViewBuilder private var top: some View {
        if isBeside {
            HStack {
                Spacer()
                SidebarToggle(shows: true) { actions.app.toggleSidebar() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Theme.paper)
        } else {
            KitHeader("Saccade")
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.paper)
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .kitText(.label, color: Theme.inkThree)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 40)
            .padding(.trailing, 22)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var databases: some View {
        databasesHeading.sidebarLine()
        if browser.showsDatabases {
            ForEach(library.databases.active) { database in row(.database(database.id)).contextMenu { DatabaseMenu(id: database.id) } }
            quietRow("New database", icon: "plus") { actions.newDatabase() }
                .modifier(SidebarRow(drops: browser.drops))
        }
    }

    /// Folds the databases away, as there can be many.
    private var databasesHeading: some View {
        let isOpen = browser.showsDatabases, count = library.databases.active.count
        return Button { withAnimation(reducesMotion ? nil : .snappy(duration: 0.2)) { browser.showsDatabases.toggle() } } label: {
            HStack(spacing: 0) {
                KitIcon("chevron.right", size: 20)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(Theme.inkThree)
                    .frame(width: 26)
                Text("Databases").kitText(.label, color: Theme.inkThree)
                Spacer(minLength: 8)
                if !isOpen, count > 0 { Text("\(count)").kitText(.description, color: Theme.inkThree).monospacedDigit() }
            }
            .padding(.leading, 14)
            .padding(.trailing, 22)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .padding(.top, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Databases")
        .accessibilityValue(isOpen ? "Open" : "Closed, \(count)")
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityAction { browser.showsDatabases.toggle() }
    }

    /// Something to do rather than somewhere to go. Its words line up with the places' names.
    private func quietRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            noChevron
            Button(action: action) {
                SidebarLabel(name: title) { KitIcon(icon).foregroundStyle(Theme.ink) }
            }
            .buttonStyle(KitBareStyle(radius: 10))
        }
    }

    // MARK: Places

    private func row(_ place: Place, unfolds: Bool = false) -> some View {
        let name = place.title(in: library)
        return HStack(spacing: 0) {
            if unfolds, !library.notes(in: place).isEmpty { chevron(place, name) } else { noChevron }
            PlaceRow(name: name, count: library.count(in: place), isOn: isOn(place)) { actions.go(to: place) } icon: {
                KitIcon(place.symbol).foregroundStyle(Theme.ink)
            }
        }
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
        return HStack(spacing: 0) {
            if !library.tree.children(of: folder.id).isEmpty || !library.notes(in: place).isEmpty { chevron(place, folder.name) } else { noChevron }
            PlaceRow(name: folder.name, count: library.count(in: place), isOn: isOn(place)) { actions.go(to: place) } icon: {
                KitIcon("folder.fill").foregroundStyle(folder.color.color)
            }
        }
        .padding(.leading, Self.indent(depth))
        .contextMenu { FolderMenu(folder: folder, library: library, browser: browser) }
        .libraryDrag(.folder(folder.id), browser)
        .modifier(SidebarRow(isOn: isOn(place), target: .place(place), drops: browser.drops))
    }

    /// Drawn small, with a full-sized target that reaches over what's beside it.
    private func chevron(_ place: Place, _ name: String) -> some View {
        let isOpen = browser.unfolded.contains(place)
        return Button { withAnimation(reducesMotion ? nil : .snappy(duration: 0.2)) { browser.unfolded.formSymmetricDifference([place]) } } label: {
            KitIcon("chevron.right", size: 20)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(Theme.inkThree)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
        .padding(.horizontal, -8)
        .zIndex(1)
    }

    /// Kept empty, so names line up.
    private var noChevron: some View { Color.clear.frame(width: 28, height: 1).accessibilityHidden(true) }

    // MARK: Notes

    /// Something dropped on a note goes where that note is.
    private func noteRow(_ note: Note, _ depth: Int, in place: Place) -> some View {
        let isOn = note.id == open?.id
        return HStack(spacing: 0) {
            noChevron
            Button { if !isOn { actions.open(note) } } label: {
                SidebarLabel(name: note.title, isOn: isOn) { NoteIcon(note: note, library: library).foregroundStyle(Theme.ink) }
            }
            .buttonStyle(KitBareStyle(radius: 10))
        }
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

    private static func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 6)) * 14 }

    // MARK: Going places

    private func isOn(_ place: Place) -> Bool { open == nil && browser.place == place }

    /// Holding something over a closed folder opens it, to get to what's inside.
    private func unfoldUnderDrag() async {
        guard case .place(let place) = browser.drops.target, case .folder(let id) = place, !browser.unfolded.contains(place),
              !library.tree.children(of: id).isEmpty || !library.notes(in: place).isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(700))
        if !Task.isCancelled { withAnimation(.snappy(duration: 0.2)) { _ = browser.unfolded.insert(place) } }
    }

    /// Unfolds the folders around the one on screen, or the databases, so it can always be seen.
    private func reveal() {
        if case .folder(let id) = browser.place { browser.unfolded.formUnion(library.tree.path(to: id).dropLast().map { .folder($0.id) }) }
    }
}

/// Shows or hides the sidebar, from the top of whichever side of it is in view.
struct SidebarToggle: View {
    /// Whether the sidebar is there now.
    let shows: Bool
    let action: () -> Void

    var body: some View { KitIconButton(shows ? "Hide sidebar" : "Show sidebar", "sidebar.left", action: action) }
}

private extension View {
    /// A row of the list with none of the list's look.
    func sidebarLine() -> some View { listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear) }
}

/// Everything about a row but what's in it: the room around it, the colour behind it, and where it is for anything dropped on
/// it. Goes on the outside, as a list ignores backgrounds set any deeper.
private struct SidebarRow: ViewModifier {
    var isOn = false
    var target: DropTarget?
    let drops: SidebarDrops
    /// On iPhone the sidebar is a screen of its own, so nothing in it is open yet.
    @Environment(\.sidebarIsBeside) private var isBeside
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let isTarget = target != nil && drops.target == target
        let fill: Color = isTarget || isHovered || isOn && isBeside ? Theme.selected : .clear
        content
            .padding(.leading, 14)
            .padding(.trailing, 22)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background { if let target { DropMark(drops: drops, target: target) } }
            .onHover { isHovered = $0 }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(RoundedRectangle(cornerRadius: 10).fill(fill)
                .overlay { if isTarget { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink, lineWidth: 2) } }
                .padding(.horizontal, 10))
    }
}

/// The icon, name and count of a row.
private struct SidebarLabel<Icon: View>: View {
    let name: String
    var count = 0
    var isOn = false
    @ViewBuilder let icon: Icon
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 19
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(minWidth: iconWidth)
            Text(name)
                .font(.kit(.body, weight: isOn ? .semibold : nil))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if count > 0 { Text("\(count)").kitText(.description, color: Theme.inkThree).monospacedDigit() }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// `List(selection:)` would do this, but a split view empties the notes side's stack of folders whenever that changes.
private struct PlaceRow<Icon: View>: View {
    let name: String
    let count: Int
    let isOn: Bool
    let go: () -> Void
    @ViewBuilder let icon: Icon
    @Environment(\.sidebarIsBeside) private var isBeside

    var body: some View {
        let isOn = isOn && isBeside
        Button(action: go) {
            SidebarLabel(name: name, count: count, isOn: isOn) { icon }
        }
        .buttonStyle(KitBareStyle(radius: 10))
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
        Button("Rename", kit: "pencil") {
            AppState.shared.browser.namingDatabase = id
            AppState.shared.actions.go(to: .database(id))
        }
        Divider()
        Button("Delete", kit: "trash", role: .destructive) { AppState.shared.actions.delete(database: id) }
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
        if !isOpen { Button("Rename", kit: "pencil") { browser.renaming = note } }
        Button("Move to…", kit: "folder") { browser.sheet = .moveNotes([note.id]) }
        Button(note.favourite ? "Remove from favourites" : "Add to favourites", kit: note.favourite ? "star.slash" : "star", action: favourite)
        if !isOpen {
            Divider()
            Button("Delete", kit: "trash", role: .destructive, action: delete)
        }
    }
}
