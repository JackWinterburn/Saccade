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
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView(columnVisibility: columns, preferredCompactColumn: $browser.column) {
            Sidebar(library: library, browser: browser, actions: actions, open: open)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 >= 200 { browser.sidebarWidth = $0 } }
                .background(BarStyle())
                #if targetEnvironment(macCatalyst)
                // A Mac draws no line there, and what's beside it can be the same colour.
                .overlay(alignment: .trailing) { SidebarEdge() }
                #endif
                .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 360)
                .environment(\.sidebarIsBeside, sizeClass == .regular)
                .accessibilityHidden(isCovered && sizeClass != .regular)
        } detail: {
            NavigationStack(path: $path) {
                Group {
                    if case .database(let id) = root { DatabaseScreen(id: id, library: library, browser: browser) } else { PlaceView(place: root, library: library, browser: browser, actions: actions) }
                }
                    .id(root)
                    .background(BarStyle(isHidden: isCovered))
                    .navigationDestination(for: UUID.self) { id in
                        PlaceView(place: .folder(id), library: library, browser: browser, actions: actions)
                    }
            }
            .environment(\.libraryIsCovered, isCovered)
            // Out of sight, so nothing in it is drawn or tabbed to.
            .opacity(isCovered ? 0 : 1)
            .disabled(isCovered)
            // More of the sidebar, for when its edge and the note's part for a moment as they move.
            .background { if isCovered { Color(.secondarySystemBackground).ignoresSafeArea() } }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: $browser.sheet) { sheet in
            switch sheet {
            case .folder(let folder, let parent): FolderEditor(library: library, folder: folder, parent: parent)
            case .moveNotes(let ids): MoveSheet(library: library, moving: .notes(ids)) { actions.refile(ids) }
            case .moveFolder(let folder): MoveSheet(library: library, moving: .folder(folder))
            }
        }
        .alert("Rename", isPresented: Binding { browser.renaming != nil } set: { if !$0 { browser.renaming = nil } }, presenting: browser.renaming) { note in
            TextField("Title", text: $newTitle)
            Button("Rename") { if let open = actions.app.open, open.note.id == note.id { open.rename(newTitle) } else { library.rename(note.id, to: newTitle) } }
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
        .onChange(of: library.databases.active.map(\.id)) { follow() }
        .onChange(of: path) { _, path in
            if let last = path.last { browser.place = .folder(last) } else if case .folder = browser.place { browser.place = .all }
        }
    }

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

/// What SwiftUI can't say about the navigation bar this is under.
private struct BarStyle: UIViewControllerRepresentable {
    /// Whether to hide the bar, and it and the screens below it from VoiceOver. Hiding a navigation stack in SwiftUI does neither.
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
            // It's drawn over everything else on this side.
            navigationController.navigationBar.alpha = isHidden ? 0 : 1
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
