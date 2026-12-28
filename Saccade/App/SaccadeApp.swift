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
        case #selector(toggleSidebar(_:)): return app.fitsNotes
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

    /// Takes in changes from other devices from here on.
    func listen() {
        switch self {
        case .pages(let model): model.listen()
        case .text(let text): text.listen()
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
    var isOpening = false
    var picksFile = false
    var showsSync = false
    /// A file that arrived from another app while a note was open.
    var addedTitle: String?
    /// Whether the list of notes is beside the open one. Until someone chooses, it's there when there's plenty of room.
    var showsNotes: Bool {
        get { chosenNotes ?? (width >= 1000) }
        set {
            chosenNotes = newValue
            UserDefaults.standard.set(newValue, forKey: "showsNotes")
        }
    }
    private var chosenNotes = UserDefaults.standard.object(forKey: "showsNotes") as? Bool
    /// Of the window.
    var width: CGFloat = 0
    /// With less than this, the note would be left with no more room than on a phone.
    var fitsNotes: Bool { width >= 700 }

    /// The list beside the open note, or the library's own.
    func toggleSidebar() {
        guard open == nil else { return showsNotes.toggle() }
        // Until someone chooses, the system shows it on a Mac, and on an iPad held sideways.
        let isShown = browser.columns == .automatic ? ProcessInfo.processInfo.isMacCatalystApp || width >= 1000 : browser.columns != .detailOnly
        withAnimation { browser.columns = isShown ? .detailOnly : .all }
    }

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
    func close() {
        guard !app.isOpening else { return }
        app.isOpening = true
        Task {
            await app.open?.close()
            app.open = nil
            app.isOpening = false
        }
    }

    /// Opens a note, in place of any that's open already.
    private func run(to link: NoteLink? = nil, _ make: @escaping () async throws -> Note) {
        guard !app.isOpening else { return }
        app.isOpening = true
        Task {
            do {
                let note = try await make()
                if note.id != app.open?.note.id {
                    let next: OpenNote = note.kind.isText ? .text(try await TextNote.open(note, in: app.library))
                        : .pages(EditorModel(doc: try await NoteDocument.open(note, in: app.library), library: app.library))
                    // Only once the next has opened, so one that can't be read leaves this one where it was.
                    await app.open?.close()
                    app.open = next
                    next.listen()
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

    private var canShowNotes: Bool { app.fitsNotes && sizeClass == .regular }

    var body: some View {
        ZStack {
            if let open = app.open {
                HStack(spacing: 0) {
                    if canShowNotes, app.showsNotes {
                        NotesSidebar(library: app.library, open: open.note, actions: app.actions)
                            .frame(width: 270)
                            // On top, because the edge of a page would show over it.
                            .zIndex(1)
                            .transition(.move(edge: .leading))
                    }
                    // Not clipped: that would leave what's inside with no safe area to keep out of.
                    ZStack { editor(open) }
                }
                .environment(\.notesSidebar, canShowNotes ? $app.showsNotes : nil)
                .animation(.snappy(duration: 0.25), value: app.showsNotes)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                LibraryView(library: app.library, browser: app.browser, actions: app.actions).transition(.opacity)
            }
            if app.isOpening, app.open == nil { ProgressView().controlSize(.large).padding(28).background(.regularMaterial, in: .rect(cornerRadius: 16)) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { app.width = $0 }
        .sheet(isPresented: $app.showsSync) { SyncSheet(library: app.library) }
        .animation(.easeOut(duration: 0.18), value: app.open == nil)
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
        case .pages(let model): EditorView(model: model, onClose: app.actions.close).id(ObjectIdentifier(model)).transition(.opacity)
        case .text(let note): TextNoteView(note: note, onClose: app.actions.close).id(ObjectIdentifier(note)).transition(.opacity)
        }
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
