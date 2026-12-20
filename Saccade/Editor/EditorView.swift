import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @State private var model: EditorModel
    private let onClose: () -> Void
    @State private var title: String
    @FocusState private var titleFocused: Bool
    @State private var showsPages = false
    @State private var showsPhotoPicker = false
    @State private var showsFilePicker = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var exporting = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(doc: NoteDocument, library: Library, onClose: @escaping () -> Void) {
        _model = State(initialValue: EditorModel(doc: doc, library: library))
        _title = State(initialValue: doc.note.title)
        self.onClose = onClose
    }

    var body: some View {
        ZStack {
            CanvasView(model: model).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityHidden(model.isReading)
            if let notice = model.notice {
                Label(notice.text, systemImage: notice.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .floatingBar()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 72)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if model.isReading { RSVPStage(model: model) }
        }
        .animation(.snappy(duration: 0.2), value: model.notice)
        .sheet(isPresented: $showsPages) { PagesSheet(model: model) }
        .sheet(item: $model.noteEditor, onDismiss: model.noteEditorClosed) { MarkNoteEditor(model: model, reference: $0) }
        .photosPicker(isPresented: $showsPhotoPicker, selection: $pickedPhoto, matching: .images)
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { await addPhoto(from: url) }
        }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await model.addPhoto(data)
                } else {
                    model.errorMessage = "That photo couldn’t be loaded. If it’s stored in iCloud, check your connection and try again."
                }
            }
        }
        .dropDestination(for: Data.self) { items, _ in
            guard let data = items.first else { return false }
            Task { await model.addPhoto(data) }
            return true
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { model.suspend() } }
        .alert("Something went wrong", isPresented: Binding { model.errorMessage != nil } set: { if !$0 { model.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
        .persistentSystemOverlays(model.isReading ? .hidden : .automatic)
    }

    private func addPhoto(from url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Check the size first, so a huge file is never read into memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > PhotoLimit.bytes {
            model.errorMessage = LibraryError.photoTooLarge(size).localizedDescription
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            model.errorMessage = LibraryError.notAPhoto.localizedDescription
            return
        }
        await model.addPhoto(data)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                BarButton("Library", "chevron.left") {
                    titleFocused = false
                    model.doc.rename(title)
                    Task {
                        await model.close()
                        onClose()
                    }
                }
                TextField("Title", text: $title)
                    .textFieldStyle(.plain)
                    .font(.subheadline.weight(.semibold))
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .onChange(of: titleFocused) { _, focused in
                        guard !focused else { return }
                        model.doc.rename(title)
                        title = model.doc.note.title
                        model.canvas?.becomeFirstResponder()
                    }
                    .frame(maxWidth: 260)
                    .fixedSize(horizontal: sizeClass == .regular, vertical: false)
                    .padding(.trailing, 14)
            }
            .padding(4)
            .floatingBar()
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                BarButton("Undo", "arrow.uturn.backward") { model.undo() }
                if sizeClass == .regular { BarButton("Redo", "arrow.uturn.forward") { model.redo() } }
                Menu {
                    Button("Photo library", systemImage: "photo.on.rectangle") { showsPhotoPicker = true }
                    Button("Choose a file", systemImage: "folder") { showsFilePicker = true }
                } label: { BarIcon(symbol: "photo.badge.plus") }
                    .accessibilityLabel("Add a photo")
                if model.doc.note.kind != .whiteboard {
                    BarButton("Pages and highlights", "square.grid.2x2") { showsPages = true }
                }
                moreMenu
            }
            .buttonStyle(.plain)
            .padding(4)
            .floatingBar()
        }
    }

    private var moreMenu: some View {
        Menu {
            if sizeClass != .regular {
                Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                Divider()
            }
            if model.doc.note.kind != .whiteboard {
                Button(model.doc.note.kind == .pdf ? "Add note page after this one" : "Add page after this one", systemImage: "doc.badge.plus") { model.addPage() }
            }
            if model.doc.note.pages.contains(where: { $0.pdfIndex == nil }) {
                Picker("Paper", selection: Binding { model.doc.note.pages.first { $0.pdfIndex == nil }?.paper ?? .plain } set: { model.setPaper($0) }) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            Button("Export as PDF", systemImage: "square.and.arrow.up") {
                model.canvas?.endEditing()
                model.canvas?.commitInk()
                exporting = true
                Task {
                    do { try await Exporter.share(model.doc) } catch { model.errorMessage = "The PDF couldn’t be exported. \(error.localizedDescription)" }
                    exporting = false
                }
            }
            .disabled(exporting)
        } label: { BarIcon(symbol: "ellipsis") }
            .accessibilityLabel("More")
    }

    // MARK: Bottom bar

    /// One place for whatever is in hand: the tools, a selection, a highlight, or a photo or text box.
    @ViewBuilder private var bottomBar: some View {
        let stacked = sizeClass != .regular
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if model.canRead, model.editingItem == nil, model.shapes == nil { ReadButton(model: model) }
            Group {
                if let item = model.editingItem {
                    ItemBar(model: model, item: item)
                } else if let shapes = model.shapes {
                    ShapeBar(model: model, shapes: shapes)
                } else if let mark = model.activeMark {
                    MarkBar(model: model, reference: mark)
                } else if model.selection != nil {
                    SelectionBar(model: model)
                } else {
                    ToolPalette(tools: model.tools, isBoard: model.doc.note.kind == .whiteboard)
                }
            }
        }
        .animation(.snappy(duration: 0.2), value: model.selection != nil)
        .animation(.snappy(duration: 0.2), value: model.activeMark)
    }
}

/// Starts speed reading, and says from where.
private struct ReadButton: View {
    let model: EditorModel

    private var label: LocalizedStringKey {
        switch model.startPoint {
        case .selection: "Read from here"
        case .marker: "Resume reading"
        case .page: "Speed read"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { model.toggleReading() } label: {
                Label(label, systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(Theme.accent, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("speedRead")
            if let marker = model.marker, !model.markerIsVisible, model.selection == nil {
                Button { Task { await model.resume() } } label: {
                    Text("Resume p. \(marker.page + 1)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .floatingBar()
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct SelectionBar: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MarkColor.allCases, id: \.self) { color in
                Button { model.highlightSelection(color) } label: { Swatch(hex: color.hex) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Highlight \(color.rawValue)")
            }
            Divider().frame(height: 22).padding(.horizontal, 4)
            BarButton("Add a note", "note.text.badge.plus") { model.noteOnSelection() }
            BarButton("Copy", "doc.on.doc") { model.copySelection() }
            BarButton("Clear selection", "xmark") { model.canvas?.clearSelection() }
        }
        .padding(4)
        .floatingBar()
    }
}

private struct MarkBar: View {
    let model: EditorModel
    let reference: MarkReference

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MarkColor.allCases, id: \.self) { color in
                Button { model.update(reference) { $0.color = color } } label: { Swatch(hex: color.hex, isOn: reference.mark.color == color) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Make \(color.rawValue)")
            }
            Divider().frame(height: 22).padding(.horizontal, 4)
            Button { model.noteEditor = reference } label: {
                Label(reference.mark.note.isEmpty ? "Add note" : reference.mark.note, systemImage: "note.text")
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: 180)
                    .frame(height: 40)
                    .padding(.horizontal, 8)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .fixedSize()
            BarButton("Delete highlight", "trash") { model.delete(reference) }
        }
        .padding(4)
        .floatingBar()
    }
}

private struct ItemBar: View {
    let model: EditorModel
    let item: Item

    var body: some View {
        HStack(spacing: 2) {
            if item.kind == .text {
                BarButton("Smaller text", "textformat.size.smaller") { model.canvas?.changeFontSize(by: -2) }
                BarButton("Larger text", "textformat.size.larger") { model.canvas?.changeFontSize(by: 2) }
            }
            BarButton(item.kind == .text ? "Delete text box" : "Delete photo", "trash") { model.canvas?.deleteEditedItem() }
            Button { model.canvas?.endEditing() } label: {
                Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).padding(.horizontal, 14).frame(height: 40).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .floatingBar()
    }
}

private struct ShapeBar: View {
    let model: EditorModel
    let shapes: ShapeSelection

    var body: some View {
        HStack(spacing: 2) {
            if shapes.count > 1 { labelled("Separate", "square.on.square.dashed") { model.canvas?.separateShapes() } }
            if shapes.canJoin { labelled("Join", "link") { model.canvas?.joinShapes() } }
            BarButton("Duplicate", "plus.square.on.square") { model.canvas?.duplicateShapes() }
            BarButton("Delete", "trash") { model.canvas?.deleteShapes() }
            Button { model.canvas?.endEditing() } label: {
                Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).padding(.horizontal, 14).frame(height: 40).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .floatingBar()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(shapes.name) selected")
    }

    private func labelled(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .frame(height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct Swatch: View {
    let hex: String
    var isOn = false

    var body: some View {
        Circle().fill(Color(UIColor(hex: hex)))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 1))
            .padding(4)
            .overlay(Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2))
            .frame(width: 40, height: 40)
            .contentShape(.circle)
    }
}
