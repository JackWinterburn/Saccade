import Forme
import SwiftUI
import UniformTypeIdentifiers

@main
struct SaccadeApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    private let app = AppState.shared

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .tint(Theme.accent)
                .onOpenURL { url in if let link = NoteLink(url.absoluteString) { app.actions.follow(link) } else if url.isFileURL { app.actions.receive(url) } }
        }
    }
}

/// Builds the menu bar. SwiftUI's `commands` don't reach it on Mac Catalyst, so this uses UIKit directly.
final class AppDelegate: UIResponder, UIApplicationDelegate {
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        // Added by macOS for apps that open PDFs. Notes save themselves, so none of them apply.
        for menu in [UIMenu.Identifier.open, .openRecent, .document, .newScene] { builder.remove(menu: menu) }
        let create = UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "New Notebook", action: #selector(newNotebook), input: "n", modifierFlags: .command),
            UIKeyCommand(title: "New Document", action: #selector(newDocument), input: "n", modifierFlags: [.command, .control]),
            UIKeyCommand(title: "New Whiteboard", action: #selector(newWhiteboard), input: "n", modifierFlags: [.command, .shift]),
            UIKeyCommand(title: "New Folder", action: #selector(newFolder), input: "n", modifierFlags: [.command, .alternate]),
            UIKeyCommand(title: "Import…", action: #selector(importFile), input: "o", modifierFlags: .command),
        ])
        let sync = UIMenu(options: .displayInline, children: [UICommand(title: "Sync Between Devices…", action: #selector(showSync))])
        builder.insertChild(sync, atStartOfMenu: .file)
        builder.insertChild(create, atStartOfMenu: .file)
        // Some versions of the system have this already.
        if builder.menu(for: .sidebar) == nil {
            let sidebar = UIKeyCommand(title: "Show or Hide Sidebar", action: #selector(toggleSidebar(_:)), input: "s", modifierFlags: [.command, .control])
            builder.insertChild(UIMenu(identifier: .sidebar, options: .displayInline, children: [sidebar]), atStartOfMenu: .view)
        }
        BlockMenu.install(in: builder)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let app = AppState.shared
        switch action {
        // These belong to the library, so they wait until the open note is closed.
        case #selector(newFolder), #selector(showSync): return app.open == nil
        case #selector(toggleSidebar(_:)): return app.fitsSidebar
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    override func toggleSidebar(_ sender: Any?) { AppState.shared.toggleSidebar() }

    @objc private func newNotebook() { AppState.shared.actions.newNotebook() }
    @objc private func newDocument() { AppState.shared.actions.newDocument() }
    @objc private func newWhiteboard() { AppState.shared.actions.newWhiteboard() }
    @objc private func newFolder() { AppState.shared.actions.newFolder() }
    @objc private func importFile() { AppState.shared.actions.importFile() }
    @objc private func showSync() { AppState.shared.actions.showSync() }
}

/// The note on screen.
@MainActor
enum OpenNote {
    case pages(EditorModel)
    case text(TextNote)

    var note: Note {
        switch self {
        case .pages(let model): model.doc.note
        case .text(let text): text.note
        }
    }

    var id: ObjectIdentifier {
        switch self {
        case .pages(let model): ObjectIdentifier(model)
        case .text(let text): ObjectIdentifier(text)
        }
    }

    /// What the note is written on.
    var paper: Color {
        switch self {
        case .pages(let model): Color(model.doc.note.pages.last?.paperColor ?? .systemBackground)
        case .text: Color(.systemBackground)
        }
    }

    /// Waits until there's something to see, but never for long.
    func drawn() async {
        for turn in 0..<18 {
            try? await Task.sleep(for: .milliseconds(16))
            switch self {
            case .pages(let model): if model.isDrawn { return }
            // Laid out the first time round, and on screen the next.
            case .text: if turn > 1 { return }
            }
        }
    }

    /// Takes in changes from other devices from here on.
    func listen() {
        switch self {
        case .pages(let model): model.listen()
        case .text(let text): text.listen()
        }
    }

    func file(like other: Note) {
        switch self {
        case .pages(let model): model.doc.file(like: other)
        case .text(let text): text.file(like: other)
        }
    }

    /// Goes to the place a link is to.
    func show(_ link: NoteLink) { if case .pages(let model) = self { model.show(link) } }

    /// Saves everything.
    func close() async {
        switch self {
        case .pages(let model): await model.close()
        case .text(let text): await text.close()
        }
    }
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    let library = Library()
    let browser = LibraryBrowser()
    var open: OpenNote?
    var isOpening = false {
        didSet {
            slowTask?.cancel()
            guard isOpening else { return isSlow = false }
            // Most open at once, and a spinner that comes and goes would only flicker.
            slowTask = Task {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { withAnimation { isSlow = open == nil } }
            }
        }
    }
    private(set) var isSlow = false
    @ObservationIgnored private var slowTask: Task<Void, Never>?
    var picksFile = false
    var showsSync = false
    /// A file that arrived from another app while a note was open.
    var addedTitle: String?
    /// The list of notes would leave the open one no more room than on a phone.
    var fitsSidebar: Bool { browser.width >= 700 }

    /// What's drawn over the library: the open note, and for a moment the one before it.
    private(set) var screens: [Screen] = []
    /// The last note closed, on its way to disk.
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// One note on screen.
    struct Screen: Identifiable {
        let content: OpenNote
        /// Where it opens out of and closes into. Nil when there's another note under it.
        var anchor: UnitPoint?
        var isShown = false
        let id: ObjectIdentifier

        @MainActor init(_ content: OpenNote) { (self.content, id) = (content, content.id) }
    }

    /// Nothing of the library can be seen but its sidebar.
    var isCovered: Bool { open != nil && screens.last?.isShown == true && settled }
    private var settled = false

    /// Puts a note on screen, in place of any that's open already.
    fileprivate func show(_ next: OpenNote) async {
        let last = open
        var screen = Screen(next)
        if last == nil {
            let left = fitsSidebar && browser.showsSidebar ? browser.sidebarWidth : 0
            screen.anchor = browser.tapped.map { UnitPoint(x: max($0.x - left, 0) / max(browser.width - left, 1), y: $0.y / max(height, 1)) } ?? .center
        }
        browser.tapped = nil
        screens.append(screen)
        open = next
        // Built and drawn before it's seen, so it never appears blank and the animation has nothing to wait for.
        await next.drawn()
        isSlow = false
        withAnimation(.smooth(duration: 0.36)) {
            change(next) { $0.isShown = true }
            browser.unfold(around: next.note, in: library.tree)
        } completion: { [self] in
            screens.removeAll { $0.id != open?.id && $0.isShown }
            if open?.id == next.id { settled = true }
        }
        await last?.close()
        next.listen()
    }

    /// Back to the library, at once. What was written is saved on the way.
    func close() {
        guard !isOpening, let last = open else { return }
        settled = false
        saving = Task { await last.close() }
        open = nil
        withAnimation(.smooth(duration: 0.3)) { change(last) { $0.isShown = false } } completion: { [self] in screens.removeAll { $0.id == last.id } }
    }

    private func change(_ note: OpenNote, _ edit: (inout Screen) -> Void) { if let index = screens.firstIndex(where: { $0.id == note.id }) { edit(&screens[index]) } }

    /// Waits for what was last written to be on disk, where opening a note reads from.
    fileprivate func saved() async { await saving?.value }

    var height: CGFloat = 0

    /// Beside the library or an open note.
    func toggleSidebar() { withAnimation { browser.showsSidebar.toggle() } }

    var actions: LibraryActions { LibraryActions(app: self) }

    /// Where new notes go: beside the open note, or else in the folder on screen, or Unsorted.
    var currentFolder: UUID? {
        if let open { return library.tree[open.note.folder]?.id }
        if case .folder(let id) = browser.place { return library.tree[id]?.id }
        return nil
    }
}

/// Everything that creates or opens a note, shared by the library, the menu bar and files opened from elsewhere.
@MainActor
struct LibraryActions {
    let app: AppState

    func newNotebook() { run { try await app.library.createNotebook(in: app.currentFolder) } }
    func newDocument() { run { try await app.library.createDocument(in: app.currentFolder) } }
    func newWhiteboard() { run { try await app.library.createWhiteboard(in: app.currentFolder) } }
    func newFolder() { if app.open == nil { app.browser.sheet = .folder(nil, parent: app.currentFolder) } }
    func importFile() { app.picksFile = true }
    func importFile(_ url: URL, into folder: UUID?) { run { try await app.library.importFile(url, in: folder) } }
    /// Files sent from other apps go to Unsorted, because the folder on screen then is only there by chance.
    func receive(_ url: URL) {
        guard app.open != nil else { return importFile(url, into: nil) }
        // Another note is open: add this one to the library without taking the page away.
        Task {
            do { app.addedTitle = try await app.library.importFile(url).title } catch { app.library.errorMessage = error.localizedDescription }
        }
    }
    func open(_ note: Note) { run { note } }

    func canDrop(_ item: LibraryItem, on target: DropTarget) -> Bool {
        // The open note can be moved, but not deleted from under someone.
        if case .note(let id) = item, id == app.open?.note.id, target == .place(.trash) { return false }
        return app.library.canDrop(item, on: target)
    }

    /// Moves something dropped in the sidebar.
    func drop(_ item: LibraryItem, on target: DropTarget) {
        let library = app.library
        switch (item, target) {
        case (.note(let id), .place(.favourites)): library.toggleFavourite(id)
        case (.note(let id), .place(.trash)): library.trash(id)
        case (.folder(let id), .place(.trash)): if let folder = library.tree[id] { app.browser.delete(folder, from: library) }
        case (_, .place(.folder(let id))): _ = library.drop([item], into: id)
        default: _ = library.drop([item], into: nil)
        }
        guard case .note(let id) = item, let open = app.open, open.note.id == id, let note = library.notes.first(where: { $0.id == id }) else { return }
        open.file(like: note)
        app.browser.unfold(around: note, in: library.tree)
    }

    func follow(_ link: NoteLink) {
        let library = app.library
        run(to: link) {
            // The app may have been started by the link.
            for _ in 0..<50 where !library.loaded { try await Task.sleep(for: .milliseconds(100)) }
            guard let note = library.notes.first(where: { $0.id == link.note }) else { throw LibraryError.missingNote }
            guard note.deletedAt == nil else { throw LibraryError.trashedNote(note.title) }
            return note
        }
    }

    func showSync() { if app.open == nil { app.showsSync = true } }

    func openGuide() {
        guard let url = Bundle.main.url(forResource: "Reading with Saccade", withExtension: "pdf") else { return }
        importFile(url, into: nil)
    }

    /// Back to the library.
    func close() { app.close() }

    /// Opens a note, in place of any that's open already.
    private func run(to link: NoteLink? = nil, _ make: @escaping () async throws -> Note) {
        guard !app.isOpening else { return }
        app.isOpening = true
        Task {
            do {
                await app.saved()
                let note = try await make()
                if note.id != app.open?.note.id {
                    let next: OpenNote = note.kind.isText ? .text(try await TextNote.open(note, in: app.library))
                        : .pages(EditorModel(doc: try await NoteDocument.open(note, in: app.library), library: app.library))
                    await app.show(next)
                }
                if let link { app.open?.show(link) }
            } catch {
                app.library.errorMessage = error.localizedDescription
            }
            app.isOpening = false
        }
    }
}

private struct RootView: View {
    @Bindable var app: AppState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var canShowSidebar: Bool { app.fitsSidebar && sizeClass == .regular }
    private var showsSidebar: Bool { canShowSidebar && app.browser.showsSidebar }

    var body: some View {
        ZStack {
            // Always here, so a note can come and go without anything under it moving.
            LibraryView(library: app.library, browser: app.browser, actions: app.actions, open: app.open?.note, isCovered: app.isCovered)
            ForEach(app.screens) { screen in
                ZStack {
                    // Fills the edges while the note is still growing towards them.
                    screen.content.paper.ignoresSafeArea()
                    editor(screen.content)
                        // Ignored by layout, or the note would keep clear of the screen's edges until it stopped, then jump out to them.
                        .modifier(Growth(scale: screen.isShown || screen.anchor == nil || reducesMotion ? 1 : 0.94, anchor: screen.anchor ?? .center).ignoredByLayout())
                }
                    // Quicker than it grows, so the words of one screen aren't read through those of the other.
                    .animation(.easeOut(duration: 0.18)) { $0.opacity(screen.isShown ? 1 : 0) }
                    .allowsHitTesting(screen.id == app.open?.id)
                    .accessibilityHidden(screen.id != app.open?.id)
            }
            .padding(.leading, showsSidebar ? app.browser.sidebarWidth : 0)
            .environment(\.notesSidebar, canShowSidebar ? Binding { app.browser.showsSidebar } set: { _ in app.toggleSidebar() } : nil)
            if app.isSlow { ProgressView().controlSize(.large).padding(28).background(.regularMaterial, in: .rect(cornerRadius: 16)).transition(.opacity) }
        }
        .background(ScrollHandover(isSettled: app.open == nil ? app.screens.isEmpty : app.isCovered))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { (app.browser.width, app.height) = ($0.width, $0.height) }
        .sheet(isPresented: $app.showsSync) { SyncSheet(library: app.library) }
        .fileImporter(isPresented: $app.picksFile, allowedContentTypes: [.pdf] + MarkdownImport.types) { result in
            if case .success(let url) = result { app.actions.importFile(url, into: app.currentFolder) }
        }
        .libraryErrors(app.library, shown: !app.showsSync)
        .alert("Added to your library", isPresented: Binding { app.addedTitle != nil } set: { if !$0 { app.addedTitle = nil } }) {
            Button("OK") {}
        } message: { Text("“\(app.addedTitle ?? "")” is in Unsorted, ready when you close this note.") }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // On Mac the window is often inactive but still in view, so only a true background stops the watch.
            if phase == .background { app.library.stopWatching() } else { app.library.startWatching() }
        }
    }

    @ViewBuilder private func editor(_ open: OpenNote) -> some View {
        switch open {
        case .pages(let model): EditorView(model: model, onClose: app.actions.close)
        case .text(let note): TextNoteView(note: note, onClose: app.actions.close)
        }
    }
}

private struct Growth: GeometryEffect {
    var scale: CGFloat
    let anchor: UnitPoint
    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = size.width * anchor.x, y = size.height * anchor.y
        return ProjectionTransform(CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale).translatedBy(x: -x, y: -y))
    }
}

extension View {
    /// Alerts can't appear from behind a sheet, so a sheet that can cause errors shows them itself.
    func libraryErrors(_ library: Library, shown: Bool = true) -> some View {
        alert("Something went wrong", isPresented: Binding { shown && library.errorMessage != nil } set: { if !$0 { library.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(library.errorMessage ?? "") }
    }
}
