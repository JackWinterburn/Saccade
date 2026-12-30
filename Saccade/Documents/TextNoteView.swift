import Forme
import SwiftUI

/// The screen for a document: the words, with the same floating bars as other notes.
struct TextNoteView: View {
    @Bindable var note: TextNote
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.noteSlide) private var slide
    /// Of whatever floats at the bottom, so the end of the document can be scrolled clear of it.
    @State private var barHeight: CGFloat = 54

    private var editor: BlockEditor { note.editor }

    var body: some View {
        screen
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

    /// The words, with what floats over them.
    private var screen: some View {
        ZStack {
            BlockEditorView(editor, insets: UIEdgeInsets(top: 72, left: 0, bottom: barHeight + 10, right: 0))
                .picksPhotos(from: $note.replacementSource) { await note.replacePhoto($0) } onError: { note.errorMessage = $0 }
            VStack(spacing: 0) {
                DocumentHeader(note: note, onBack: onClose)
                AssistantNotice(AppState.shared.assistant, of: note.note.id).padding(.top, 8)
                if let adding = note.adding {
                    HStack(spacing: 8) {
                        KitBusy().accessibilityHidden(true)
                        Text("Adding \(adding)").kitText(.detail).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .floatingBar()
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                bottomBar.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .padding(.trailing, slide)
            .picksPhotos(from: $note.coverSource) { await note.setCover($0) } onError: { note.errorMessage = $0 }
        }
        .picksPhotos(from: $note.photoSource) { await note.addPhoto($0) } onError: { note.errorMessage = $0 }
        .kitHidesBar()
        .modifier(PromptDialog(prompts: note.prompts))
        .onAppear {
            editor.onAddImage = { note.photoSource = .library }
            note.prompts.isShown = true
            editor.prompts = note.prompts
            if editor.isEmpty { editor.focus() }
        }
        .onDisappear {
            note.prompts.isShown = false
            editor.prompts = nil
        }
    }

    /// One place for whatever is in hand: the words, a drawing's tools, or something picked up on it.
    @ViewBuilder private var bottomBar: some View {
        if let item = note.drawings.editingItem {
            ItemBar(ink: note.drawings.canvas, item: item)
        } else if let shapes = note.drawings.shapes {
            ShapeBar(ink: note.drawings.canvas, shapes: shapes, isDrawing: true, onSettings: note.drawings.choosing)
        } else if note.drawings.active != nil {
            ToolPalette(tools: note.drawings.tools, isBoard: true, isDrawing: true, onSettings: note.drawings.choosing) { note.drawings.activate(nil) }
                .fadesWhileDrawing(note.drawings.barFade)
        } else {
            FormatBar(editor).padding(5).clipShape(.rect(cornerRadius: 17)).floatingBar()
        }
    }
}

/// The way back to the folder, the document's title, which is pressed to rename it, and what can be done to the document.
private struct DocumentHeader: View {
    @Bindable var note: TextNote
    let onBack: () -> Void
    @State private var typed = ""
    @State private var isRenaming = false
    @FocusState private var isFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.notesSidebar) private var sidebar
    /// What the window, less any sidebar, gives the header.
    @State private var width: CGFloat = 0

    /// Room for the folder's name and every button. A phone hasn't, and nor has a narrow window or one beside the sidebar.
    private var isRoomy: Bool { sizeClass == .regular && width >= 640 }
    private var editor: BlockEditor { note.editor }
    private var title: String { note.note.title }
    private var folder: String { note.library.tree[note.note.folder]?.name ?? "Library" }

    var body: some View {
        VStack(spacing: 0) {
            // Offered the screen's width, whatever the bars under it would like to be.
            Color.clear.frame(height: 0).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 0)
                if note.isSaving { KitBusy().accessibilityLabel("Saving") }
                buttons
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var leading: some View {
        HStack(spacing: 2) {
            back
            // Once it's there, it has a button of its own.
            if let sidebar, !sidebar.wrappedValue { KitIconButton("Show sidebar", "sidebar.left") { sidebar.wrappedValue = true }.padding(.trailing, 6) }
            if isRenaming { field } else { name }
        }
        .padding(4)
        .floatingBar()
        .onChange(of: isFocused) { _, focused in
            guard !focused, isRenaming else { return }
            isRenaming = false
            note.rename(typed)
            typed = title
        }
        // It can also change on another device.
        .onChange(of: title, initial: true) { if !isFocused { typed = title } }
    }

    private var back: some View {
        Button {
            note.rename(typed)
            isFocused = false
            onBack()
        } label: {
            HStack(spacing: 6) {
                KitIcon("chevron.left")
                // A phone has room for the arrow only.
                if isRoomy { Text(folder).lineLimit(1) }
            }
            .frame(minWidth: 28)
        }
        .buttonStyle(.kit(.quiet))
        .accessibilityLabel("Library")
        .accessibilityValue(folder)
    }

    private var name: some View {
        TitleWidth(hugs: sizeClass == .regular) {
            Button {
                typed = title
                isRenaming = true
            } label: {
                Text(title)
                    .kitText(.section)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityHint("Renames the note")
        }
    }

    private var field: some View {
        TitleWidth(hugs: sizeClass == .regular) {
            TextField("Title", text: $typed)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { isFocused = false }
                .kitFieldLook(isFocused: isFocused)
                .onAppear { isFocused = true }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            KitIconButton("Undo", "arrow.uturn.backward") { note.undo() }.disabled(!editor.state.canUndo)
            if isRoomy { KitIconButton("Redo", "arrow.uturn.forward") { note.redo() }.disabled(!editor.state.canRedo) }
            if isRoomy { KitIconButton("Add a drawing", "scribble") { note.drawings.insert() } }
            KitIconButton("Contents", "list.bullet.indent") { note.showsOutline = true }
                .popover(isPresented: $note.showsOutline) {
                    DocumentOutline(editor: editor).presentationCompactAdaptation(.popover).presentationBackground(Theme.card)
                }
            PhotoMenu(source: $note.photoSource)
            more
        }
        .padding(4)
        .floatingBar()
    }

    private var more: some View {
        KitMenu { menuItems } label: { KitIconFace(icon: "ellipsis") }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityLabel("More")
            .help("More")
            // The paper choice comes from the same button, on a view of its own as the menu has a popover too.
            .background {
                Color.clear.popover(isPresented: Binding { note.drawings.choosesPaper } set: { note.drawings.choosesPaper = $0 }) {
                    DrawingPaper(drawings: note.drawings, library: note.library).presentationCompactAdaptation(.popover).presentationBackground(Theme.card)
                }
            }
            .onChange(of: note.drawings.choosesPaper) { _, chooses in note.drawings.choosing(chooses) }
    }

    @ViewBuilder private var menuItems: some View {
        if !isRoomy {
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
        KitSubmenu("Export", icon: "square.and.arrow.up") {
            ActionButton(.exportPDF, "PDF")
            ActionButton(.exportMarkdown, "Markdown")
        }
        ActionButton(.palette, "Commands")
        Divider()
        WordCountLine(editor: editor)
    }
}
