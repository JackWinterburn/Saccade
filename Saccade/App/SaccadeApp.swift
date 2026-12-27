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
                .onOpenURL { app.actions.importFile($0) }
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
            UIKeyCommand(title: "Import PDF…", action: #selector(importPDF), input: "o", modifierFlags: .command),
        ])
        let sync = UIMenu(options: .displayInline, children: [UICommand(title: "Sync Between Devices…", action: #selector(showSync))])
        builder.insertChild(sync, atStartOfMenu: .file)
        builder.insertChild(create, atStartOfMenu: .file)
        BlockMenu.install(in: builder)
    }

    /// These all start from the library, so they wait until the open note is closed.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let ours = [#selector(newNotebook), #selector(newDocument), #selector(newWhiteboard), #selector(newFolder), #selector(importPDF), #selector(showSync)]
        return ours.contains(action) ? AppState.shared.open == nil : super.canPerformAction(action, withSender: sender)
    }

    @objc private func newNotebook() { AppState.shared.actions.newNotebook() }
    @objc private func newDocument() { AppState.shared.actions.newDocument() }
    @objc private func newWhiteboard() { AppState.shared.actions.newWhiteboard() }
    @objc private func newFolder() { AppState.shared.actions.newFolder() }
    @objc private func importPDF() { AppState.shared.actions.importPDF() }
    @objc private func showSync() { AppState.shared.actions.showSync() }
}

/// The note on screen.
enum OpenNote {
    case pages(NoteDocument)
    case text(TextNote)
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    let library = Library()
    let browser = LibraryBrowser()
    var open: OpenNote?
    var isOpening = false
    var picksPDF = false
    var showsSync = false
    /// A PDF that arrived from another app while a note was open.
    var addedTitle: String?

    var actions: LibraryActions { LibraryActions(app: self) }

    /// Where new notes go: the folder on screen, or Unsorted.
    var currentFolder: UUID? {
        if case .folder(let id) = browser.place { library.tree[id]?.id } else { nil }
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
    func importPDF() { if app.open == nil { app.picksPDF = true } }
    /// Files sent from other apps go to Unsorted, because the folder on screen then is only there by chance.
    func importFile(_ url: URL, into folder: UUID? = nil) {
        guard app.open != nil else { return run { try await app.library.importPDF(url, in: folder) } }
        // Another note is open: add this one to the library without taking the page away.
        Task {
            do { app.addedTitle = try await app.library.importPDF(url).title } catch { app.library.errorMessage = error.localizedDescription }
        }
    }
    func open(_ note: Note) { run { note } }

    func showSync() { if app.open == nil { app.showsSync = true } }

    func openGuide() {
        guard let url = Bundle.main.url(forResource: "Reading with Saccade", withExtension: "pdf") else { return }
        importFile(url)
    }

    private func run(_ make: @escaping () async throws -> Note) {
        guard app.open == nil, !app.isOpening else { return }
        app.isOpening = true
        Task {
            do {
                let note = try await make()
                app.open = note.kind.isText ? .text(try await TextNote.open(note, in: app.library)) : .pages(try await NoteDocument.open(note, in: app.library))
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

    var body: some View {
        ZStack {
            switch app.open {
            case .pages(let doc):
                EditorView(doc: doc, library: app.library) { app.open = nil }
                    .id(ObjectIdentifier(doc))
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            case .text(let note):
                TextNoteView(note: note) { app.open = nil }
                    .id(ObjectIdentifier(note))
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            case nil:
                LibraryView(library: app.library, browser: app.browser, actions: app.actions).transition(.opacity)
            }
            if app.isOpening { ProgressView().controlSize(.large).padding(28).background(.regularMaterial, in: .rect(cornerRadius: 16)) }
        }
        .sheet(isPresented: $app.showsSync) { SyncSheet(library: app.library) }
        .animation(.easeOut(duration: 0.18), value: app.open == nil)
        .fileImporter(isPresented: $app.picksPDF, allowedContentTypes: [.pdf]) { result in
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
}

extension View {
    /// Alerts can't appear from behind a sheet, so a sheet that can cause errors shows them itself.
    func libraryErrors(_ library: Library, shown: Bool = true) -> some View {
        alert("Something went wrong", isPresented: Binding { shown && library.errorMessage != nil } set: { if !$0 { library.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(library.errorMessage ?? "") }
    }
}
