import Forme
import SwiftUI

/// The screen for a document: the words, with the same floating bars as other notes.
struct TextNoteView: View {
    @Bindable var note: TextNote
    let onClose: () -> Void
    @State private var photoSource: PhotoSource?
    @State private var exporting = false
    @State private var showsOutline = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var editor: BlockEditor { note.editor }

    var body: some View {
        ZStack {
            // Not the keyboard, which the words have to stay above.
            BlockEditorView(editor, insets: UIEdgeInsets(top: 72, left: 0, bottom: 64, right: 0)).ignoresSafeArea(.container)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if note.drawings.active != nil {
                    ToolPalette(tools: note.drawings.tools, isBoard: false, isDrawing: true) { note.drawings.activate(nil) }
                } else {
                    FormatBar(editor).padding(4).clipShape(.capsule).floatingBar()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .picksPhotos(from: $photoSource) { await note.addPhoto($0) } onError: { note.errorMessage = $0 }
        .onAppear {
            editor.onAddImage = { photoSource = .library }
            if editor.isEmpty { editor.focus() }
        }
        .sheet(isPresented: $note.isLinking) { editor.focus() } content: {
            NotePicker(library: note.library, title: "Link to note") { $0.id != note.note.id } onPick: { note.link(to: $0) } onCreate: { note.link(toNew: $0) }
        }
        // Back to the words.
        .onChange(of: editor.state.isEditing) { _, isEditing in if isEditing { note.drawings.activate(nil) } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { note.suspend() } }
        .alert("Something went wrong", isPresented: Binding { note.errorMessage != nil } set: { if !$0 { note.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(note.errorMessage ?? "") }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            TitleBar(title: note.note.title, rename: note.rename, onDone: {}, onBack: onClose)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                BarButton("Undo", "arrow.uturn.backward") { editor.run(.undo) }.disabled(!editor.state.canUndo)
                if sizeClass == .regular { BarButton("Redo", "arrow.uturn.forward") { editor.run(.redo) }.disabled(!editor.state.canRedo) }
                PhotoMenu(source: $photoSource)
                if sizeClass == .regular { BarButton("Add a drawing", "scribble") { note.drawings.insert() } }
                BarButton("Outline", "list.bullet.indent") { showsOutline = true }
                    .popover(isPresented: $showsOutline) { DocumentOutline(editor: editor).presentationCompactAdaptation(.popover) }
                Menu {
                    if sizeClass != .regular {
                        Button("Redo", systemImage: "arrow.uturn.forward") { editor.run(.redo) }.disabled(!editor.state.canRedo)
                        Button("Add a drawing", systemImage: "scribble") { note.drawings.insert() }
                        Divider()
                    }
                    LinkedFrom(library: note.library, note: note.note)
                    Button("Export as PDF", systemImage: "square.and.arrow.up") { export { try await note.exportPDF() } }
                    Button("Export as Markdown", systemImage: "arrow.down.doc") { export { try await note.exportMarkdown() } }
                } label: { BarIcon(symbol: "ellipsis") }
                    .accessibilityLabel("More")
                    .disabled(exporting)
            }
            .buttonStyle(.plain)
            .padding(4)
            .floatingBar()
        }
    }

    private func export(_ make: @escaping () async throws -> URL) {
        editor.endEditing()
        exporting = true
        Task {
            do { Exporter.present(try await make()) } catch { note.errorMessage = "The document couldn’t be exported. \(error.localizedDescription)" }
            exporting = false
        }
    }
}
