import Forme
import SwiftUI

/// The screen for a document: the words, with the same floating bars as other notes.
struct TextNoteView: View {
    @Bindable var note: TextNote
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.noteSlide) private var slide

    private var editor: BlockEditor { note.editor }

    var body: some View {
        ZStack {
            BlockEditorView(editor, insets: UIEdgeInsets(top: 72, left: 0, bottom: 64, right: 0))
                .picksPhotos(from: $note.replacementSource) { await note.replacePhoto($0) } onError: { note.errorMessage = $0 }
            VStack(spacing: 0) {
                topBar
                AssistantNotice(AppState.shared.assistant, of: note.note.id).padding(.top, 8)
                if let adding = note.adding {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Adding \(adding)").font(.footnote).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .floatingBar()
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                if let item = note.drawings.editingItem {
                    ItemBar(ink: note.drawings.canvas, item: item)
                } else if let shapes = note.drawings.shapes {
                    ShapeBar(ink: note.drawings.canvas, shapes: shapes, isDrawing: true, onSettings: note.drawings.choosing)
                } else if note.drawings.active != nil {
                    ToolPalette(tools: note.drawings.tools, isBoard: true, isDrawing: true, onSettings: note.drawings.choosing) { note.drawings.activate(nil) }
                } else {
                    FormatBar(editor).padding(4).clipShape(.capsule).floatingBar()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .padding(.trailing, slide)
            .picksPhotos(from: $note.coverSource) { await note.setCover($0) } onError: { note.errorMessage = $0 }
        }
        .picksPhotos(from: $note.photoSource) { await note.addPhoto($0) } onError: { note.errorMessage = $0 }
        .onAppear {
            editor.onAddImage = { note.photoSource = .library }
            if editor.isEmpty { editor.focus() }
        }
        .sheet(isPresented: $note.isLinking) { editor.focus() } content: {
            NotePicker(library: note.library, title: "Link to note") { $0.id != note.note.id } onPick: { note.link(to: $0) } onCreate: { note.link(toNew: $0) }
        }
        .sheet(isPresented: $note.addsDatabase) { editor.focus() } content: { DatabasePicker(library: note.library) { note.add(database: $0) } onCreate: { note.add(newDatabase: $0) } }
        .sheet(item: $note.template) { draft in
            TemplateEditor(draft)
                .picksPhotos(from: $note.templatePhotoSource) { await note.addPhoto($0, to: draft) } onError: { note.errorMessage = $0 }
                .modifier(NoteAlert(note: note))
        }
        .onChange(of: AppState.shared.preferences.floatingContents) { _, floats in editor.floatsContents = floats }
        .sheet(isPresented: Binding { note.moving != nil } set: { if !$0 { note.moving = nil } }) {
            let blocks = note.moving ?? []
            NotePicker(library: note.library, title: "Move to document") { $0.kind.isText && $0.id != note.note.id } onPick: { target in Task { await note.move(blocks, to: target) } }
                onCreate: { title in Task { await note.move(blocks, toNew: title) } }
        }
        // Back to the words.
        .onChange(of: editor.state.isEditing) { _, isEditing in if isEditing { note.drawings.activate(nil) } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { note.suspend() } }
        .modifier(NoteAlert(note: note, isCovered: note.template != nil))
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            TitleBar(title: note.note.title, rename: note.rename, onDone: {}, onBack: onClose)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                BarButton("Undo", "arrow.uturn.backward") { note.undo() }.disabled(!editor.state.canUndo)
                if sizeClass == .regular { BarButton("Redo", "arrow.uturn.forward") { note.redo() }.disabled(!editor.state.canRedo) }
                PhotoMenu(source: $note.photoSource)
                if sizeClass == .regular { BarButton("Add a drawing", "scribble") { note.drawings.insert() } }
                BarButton("Outline", "list.bullet.indent") { note.showsOutline = true }
                    .popover(isPresented: $note.showsOutline) { DocumentOutline(editor: editor).presentationCompactAdaptation(.popover) }
                Menu {
                    if sizeClass != .regular {
                        ActionButton(.redo)
                        ActionButton(.drawing)
                    }
                    ActionButton(.database)
                    if note.drawings.active != nil { ActionButton(.paper) }
                    ActionButton(.icon)
                    ActionButton(.cover)
                    PageStyleMenu(editor: editor, offersWidth: sizeClass == .regular)
                    if note.item == nil { NoteSection(library: note.library, note: note.note) }
                    Divider()
                    Menu("Export", systemImage: "square.and.arrow.up") {
                        ActionButton(.exportPDF, "PDF")
                        ActionButton(.exportMarkdown, "Markdown")
                    }
                    ActionButton(.palette, "Commands")
                    Divider()
                    WordCountLine(editor: editor)
                } label: { BarIcon(symbol: "ellipsis") }
                    .accessibilityLabel("More")
                    .popover(isPresented: Binding { note.drawings.choosesPaper } set: { note.drawings.choosesPaper = $0 }) { DrawingPaper(drawings: note.drawings, library: note.library).presentationCompactAdaptation(.popover) }
                    .onChange(of: note.drawings.choosesPaper) { _, chooses in note.drawings.choosing(chooses) }
            }
            .buttonStyle(.plain)
            .padding(4)
            .floatingBar()
        }
    }
}
