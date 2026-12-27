import Forme
import SwiftUI

/// The screen for a document: the words, with the same floating bars as other notes.
struct TextNoteView: View {
    @State var note: TextNote
    let onClose: () -> Void
    @State private var photoSource: PhotoSource?
    @State private var exporting = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var editor: BlockEditor { note.editor }

    var body: some View {
        ZStack {
            // Not the keyboard, which the words have to stay above.
            BlockEditorView(editor, insets: UIEdgeInsets(top: 60, left: 0, bottom: 64, right: 0)).ignoresSafeArea(.container)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                FormatBar(editor).padding(4).clipShape(.capsule).floatingBar()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .picksPhotos(from: $photoSource) { await note.addPhoto($0) } onError: { note.errorMessage = $0 }
        .onAppear {
            editor.onAddImage = { photoSource = .library }
            if editor.isEmpty { editor.focus() }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { note.suspend() } }
        .alert("Something went wrong", isPresented: Binding { note.errorMessage != nil } set: { if !$0 { note.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(note.errorMessage ?? "") }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            TitleBar(title: note.note.title, rename: note.rename) {} onBack: {
                Task {
                    await note.close()
                    onClose()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                BarButton("Undo", "arrow.uturn.backward") { editor.run(.undo) }.disabled(!editor.state.canUndo)
                if sizeClass == .regular { BarButton("Redo", "arrow.uturn.forward") { editor.run(.redo) }.disabled(!editor.state.canRedo) }
                PhotoMenu(source: $photoSource)
                Menu {
                    if sizeClass != .regular {
                        Button("Redo", systemImage: "arrow.uturn.forward") { editor.run(.redo) }.disabled(!editor.state.canRedo)
                        Divider()
                    }
                    Button("Export as PDF", systemImage: "square.and.arrow.up") { export { try note.exportPDF() } }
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
