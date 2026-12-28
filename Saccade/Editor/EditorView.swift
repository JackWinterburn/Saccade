import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    let onClose: () -> Void
    @State private var showsPages = false
    @State private var photoSource: PhotoSource?
    @State private var exporting = false
    @State private var showsPaper = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notesSidebar) private var sidebar

    var body: some View {
        ZStack {
            CanvasView(model: model, besideNotes: besideNotes).ignoresSafeArea()
            if besideNotes, model.stage == nil, model.topIsDark != (colorScheme == .dark) {
                // The clock and battery can only be one colour, and it has to suit the list of notes too.
                Color.clear.frame(height: 0).background(Theme.desk, ignoresSafeAreaEdges: .top).frame(maxHeight: .infinity, alignment: .top)
            }
            VStack(spacing: 0) {
                topBar
                    .opacity(isFollowingAlong ? 0 : 1)
                    .allowsHitTesting(!isFollowingAlong)
                    .accessibilityHidden(isFollowingAlong)
                    .animation(.easeOut(duration: 0.2), value: isFollowingAlong)
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityHidden(model.stage != nil)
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
            if model.stage != nil { RSVPStage(model: model) }
        }
        .animation(.snappy(duration: 0.2), value: model.notice)
        .sheet(isPresented: $showsPages) { PagesSheet(model: model) }
        .sheet(item: $model.noteEditor, onDismiss: model.noteEditorClosed) { MarkNoteEditor(model: model, reference: $0) }
        .picksPhotos(from: $photoSource) { await model.addPhoto($0) } onError: { model.errorMessage = $0 }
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

    private var besideNotes: Bool { sidebar?.wrappedValue == true }

    /// The marker is moving, so there should be nothing on the page but the page.
    private var isFollowingAlong: Bool { model.isFollowing && !model.isPaused }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            TitleBar(title: model.doc.note.title, rename: model.doc.rename, onDone: { model.canvas?.becomeFirstResponder() }, onBack: onClose)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                BarButton("Undo", "arrow.uturn.backward") { model.undo() }
                if sizeClass == .regular { BarButton("Redo", "arrow.uturn.forward") { model.redo() } }
                PhotoMenu(source: $photoSource)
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
                Button("Paper and line spacing", systemImage: "squareshape.split.3x3") { showsPaper = true }
                Toggle("Dark paper", systemImage: "moon", isOn: Binding { model.usesDarkPaper } set: { model.setDarkPaper($0) })
            }
            Divider()
            LinkedFrom(library: model.library, note: model.doc.note)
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
            .popover(isPresented: $showsPaper) { PaperSettings(model: model, library: model.library).presentationCompactAdaptation(.popover) }
    }

    // MARK: Bottom bar

    /// One place for whatever is in hand: the tools, a selection, a highlight, or a photo or text box.
    @ViewBuilder private var bottomBar: some View {
        let stacked = sizeClass != .regular && model.selection != nil
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: sizeClass == .regular ? 12 : 8))
        layout {
            if model.canRead, !model.isFollowing, model.editingItem == nil, model.shapes == nil, model.activeMark == nil { ReadButton(model: model) }
            Group {
                if model.isFollowing {
                    FollowBar(model: model)
                } else if let item = model.editingItem {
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

struct Swatch: View {
    let hex: String
    var isOn = false

    var body: some View {
        Circle().fill(Color(UIColor(hex: hex)))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(Color.gray.opacity(0.4), lineWidth: 1))
            .padding(4)
            .overlay(Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2))
            .frame(width: 40, height: 40)
            .contentShape(.circle)
    }
}
