import SwiftUI

/// The sidebar of places and folders, and the notes in whichever one is open. On iPhone the two become a single stack
/// of screens, with the folder list one step back from the notes.
struct LibraryView: View {
    let library: Library
    @Bindable var browser: LibraryBrowser
    let actions: LibraryActions
    /// The note on top of all this, if one is open.
    let open: Note?
    /// The note has finished appearing, and nothing here but the sidebar can be seen.
    let isCovered: Bool
    @State private var newTitle = ""
    /// The first notes screen, and the folders opened on top of it. They follow `browser.place`, and Back changes it.
    @State private var root = Place.all
    @State private var path: [UUID] = []
    @State private var hasAppeared = false
    @State private var tabsHeight: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationSplitView(columnVisibility: columns, preferredCompactColumn: $browser.column) {
            Sidebar(library: library, browser: browser, actions: actions, open: open)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 >= 200 { browser.sidebarWidth = $0 } }
                .modifier(TabBarRoom(height: tabRoom))
                .background(BarStyle())
                // Both sides are paper, so only this says where one ends.
                .overlay(alignment: .trailing) { if sizeClass == .regular { SidebarEdge() } }
                // At the largest text sizes a 250 point column cuts "All notes" short.
                .navigationSplitViewColumnWidth(min: 240, ideal: textSize.isAccessibilitySize ? 400 : 250, max: textSize.isAccessibilitySize ? 440 : 360)
                .environment(\.sidebarIsBeside, sizeClass == .regular)
                .accessibilityHidden(isCovered && sizeClass != .regular)
        } detail: {
            NavigationStack(path: folders) {
                Group {
                    switch root {
                    case .database(let id): DatabaseScreen(id: id, library: library, browser: browser)
                    case .graph: GraphScreen(library: library, browser: browser, actions: actions, model: actions.app.graph)
                    default: PlaceView(place: root, library: library, browser: browser, actions: actions)
                    }
                }
                    .modifier(TabBarRoom(height: tabRoom))
                    .id(root)
                    .background(BarStyle(isHidden: isCovered))
                    .navigationDestination(for: UUID.self) { id in
                        PlaceView(place: .folder(id), library: library, browser: browser, actions: actions)
                            .modifier(TabBarRoom(height: tabRoom))
                    }
            }
            .environment(\.sidebarIsBeside, sizeClass == .regular)
            .environment(\.libraryIsCovered, isCovered)
            // Out of sight, so nothing in it is drawn or tabbed to.
            .opacity(isCovered ? 0 : 1)
            .disabled(isCovered)
            // More of the sidebar, for when its edge and the note's part for a moment as they move.
            .background { if isCovered { Theme.paper.ignoresSafeArea() } }
        }
        .navigationSplitViewStyle(.balanced)
        // Over the split view, so it's there for both of its screens on iPhone. A note is drawn over it.
        .overlay(alignment: .bottom) {
            if sizeClass == .compact {
                LibraryTabs(browser: browser, actions: actions)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabsHeight = $0 }
                    .opacity(isCovered ? 0 : 1)
                    .disabled(isCovered)
                    .accessibilityHidden(open != nil)
                    // Stays at the foot, under the keyboard. It takes the whole height to do it, since the bar by itself
                    // can't go below the space it was offered.
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        .sheet(item: $browser.sheet) { sheet in
            switch sheet {
            case .folder(let folder, let parent): FolderEditor(library: library, folder: folder, parent: parent)
            case .moveNotes(let ids): MoveSheet(library: library, moving: .notes(ids)) { actions.refile(ids) }
            case .moveFolder(let folder): MoveSheet(library: library, moving: .folder(folder))
            }
        }
        .kitDialog("Rename", isPresented: Binding { browser.renaming != nil } set: { if !$0 { browser.renaming = nil } }, presenting: browser.renaming) { note in
            TextField("Title", text: $newTitle)
            Button("Rename") { if let open = actions.app.open, open.note.id == note.id { open.rename(newTitle) } else { library.rename(note.id, to: newTitle) } }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: browser.renaming) { _, note in if let note { newTitle = note.title } }
        .kitDialog("Delete “\(browser.deleting?.name ?? "")”?", isPresented: Binding { browser.deleting != nil } set: { if !$0 { browser.deleting = nil } }, presenting: browser.deleting) { folder in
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
        .onChange(of: library.databases.active.map(\.id)) { follow() }
        .onChange(of: path) { _, path in
            if let last = path.last { browser.place = .folder(last) } else if case .folder = browser.place { browser.place = .all }
        }
    }

    /// The folders on screen, as the stack sees them. Only someone going back writes to it, and a swipe from the very
    /// edge leaves the split view thinking it went to the folder list, which lights Browse under the notes.
    private var folders: Binding<[UUID]> {
        Binding { path } set: {
            if $0.count < path.count { browser.column = .detail }
            path = $0
        }
    }

    /// What the tab bar covers at the foot of each screen.
    private var tabRoom: CGFloat { sizeClass == .compact ? tabsHeight : 0 }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding { browser.showsSidebar ? .all : .detailOnly } set: { if sizeClass == .regular { actions.app.showSidebar($0 != .detailOnly) } }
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
        if case .database(let id) = browser.place, library.databases.isLoaded, library.databases[id]?.isDeleted != false { return browser.place = .all }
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

extension EnvironmentValues {
    /// A note is on top of the library, so there's no need to keep its pictures up to date.
    @Entry var libraryIsCovered = false
}

/// Keeps the foot of a screen clear of the tab bar.
private struct TabBarRoom: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: height).accessibilityHidden(true) }
    }
}

/// The ways around on iPhone, where the sidebar is a screen of its own.
private struct LibraryTabs: View {
    let browser: LibraryBrowser
    let actions: LibraryActions

    var body: some View {
        let isBrowsing = browser.column == .sidebar
        HStack(spacing: 0) {
            tab("Notes", "doc.text", isOn: !isBrowsing) {
                browser.place = .all
                browser.column = .detail
            }
            tab("Browse", "folder", isOn: isBrowsing) { browser.column = .sidebar }
            tab("Search", "magnifyingglass") {
                browser.place = .all
                browser.column = .detail
                browser.request = .search
            }
            tab("Settings", "slider.horizontal.3") { AppState.shared.showSettings() }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.card.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.hairline.frame(height: 1).accessibilityHidden(true) }
    }

    private func tab(_ title: String, _ icon: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                KitIcon(icon, size: 23)
                Text(title).font(.kit(.detail, weight: isOn ? .semibold : nil))
            }
            .foregroundStyle(isOn ? Theme.ink : Theme.inkThree)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 12))
        // Bars stop growing before they run off the screen, and holding a button shows it large instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer {
            KitIcon(icon, size: 22)
            Text(title)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What SwiftUI can't say about the navigation bar this is under.
private struct BarStyle: UIViewControllerRepresentable {
    /// Whether to hide it and the screens below it from VoiceOver. Hiding a navigation stack in SwiftUI doesn't.
    var isHidden = false

    final class Controller: UIViewController {
        var isHidden = false { didSet { apply() } }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        #if targetEnvironment(macCatalyst)
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            // The app's name would be written over the bar, and over an open page.
            view.window?.windowScene?.titlebar?.titleVisibility = .hidden
        }
        #endif

        private func apply() {
            guard let navigationController else { return }
            navigationController.view.accessibilityElementsHidden = isHidden
            #if targetEnvironment(macCatalyst)
            // Keeps the bar in the window. Otherwise it becomes the window's own toolbar, and everything below jumps whenever
            // one comes or goes.
            navigationController.navigationBar.preferredBehavioralStyle = .pad
            #endif
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.isHidden = isHidden }
}
