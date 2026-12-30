import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.noteSlide) private var slide
    @Environment(\.notesSidebar) private var sidebar
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// What's at the bottom just now, so the canvas can leave room under the page for it.
    @State private var barHeight: CGFloat = 54

    var body: some View {
        ZStack {
            GeometryReader { CanvasView(model: model, besideNotes: besideNotes, safeArea: $0.safeAreaInsets, barHeight: barHeight).ignoresSafeArea() }.ignoresSafeArea(.keyboard)
            VStack(spacing: 0) {
                topBar
                    .opacity(isFollowingAlong ? 0 : 1)
                    .allowsHitTesting(!isFollowingAlong)
                    .accessibilityHidden(isFollowingAlong)
                    .animation(.easeOut(duration: 0.2), value: isFollowingAlong)
                Spacer(minLength: 0)
                bottomBar.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .padding(.trailing, slide)
            .accessibilityHidden(model.stage != nil)
            if let notice = model.notice {
                KitNotice(notice.text, icon: notice.symbol)
                    .frame(maxWidth: 360)
                    // Another one is announced too.
                    .id(notice.id)
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 72)
                    .allowsHitTesting(false)
                    .transition(reducesMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.96)))
            }
            if model.stage != nil { RSVPStage(model: model) }
        }
        .animation(.kitOpen, value: model.notice)
        .sheet(isPresented: shows(.pages)) { PagesSheet(model: model) }
        .sheet(item: $model.noteEditor, onDismiss: model.noteEditorClosed) { MarkNoteEditor(model: model, reference: $0) }
        .picksPhotos(from: $model.photoSource) { await model.addPhoto($0) } onError: { model.errorMessage = $0 }
        .dropDestination(for: Data.self) { items, _ in
            guard let data = items.first else { return false }
            Task { await model.addPhoto(data) }
            return true
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { model.suspend() } }
        .kitDialog("Something went wrong", isPresented: Binding { model.errorMessage != nil } set: { if !$0 { model.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
        .persistentSystemOverlays(model.isReading ? .hidden : .automatic)
    }

    private func shows(_ panel: EditorModel.Panel) -> Binding<Bool> { Binding { model.panel == panel } set: { if !$0, model.panel == panel { model.panel = nil } } }

    private var besideNotes: Bool { sidebar?.wrappedValue == true }

    /// The marker is moving, so there should be nothing on the page but the page.
    private var isFollowingAlong: Bool { model.isFollowing && !model.isPaused }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            TitleBar(title: model.doc.note.title, rename: model.doc.rename, onDone: { model.canvas?.becomeFirstResponder() }, onBack: onClose)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                KitIconButton("Undo", "arrow.uturn.backward") { model.undo() }
                if sizeClass == .regular { KitIconButton("Redo", "arrow.uturn.forward") { model.redo() } }
                PhotoMenu(source: $model.photoSource)
                if model.doc.note.kind != .whiteboard {
                    KitIconButton("Pages and highlights", "square.grid.2x2") { model.panel = .pages }
                }
                moreMenu
            }
            .padding(4)
            .floatingBar()
        }
    }

    private var moreMenu: some View {
        KitMenu {
            if sizeClass != .regular { ActionButton(.redo) }
            if model.doc.note.kind != .whiteboard { ActionButton(.addPage) }
            if model.paperPage != nil { ActionButton(.paper) }
            NoteSection(library: model.library, note: model.doc.note)
            Divider()
            ActionButton(.exportPDF)
            ActionButton(.palette, "Commands")
        } label: { KitIconFace(icon: "ellipsis") }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityLabel("More")
            .help("More")
            .popover(isPresented: shows(.paper)) { PaperSettings(model: model, library: model.library).presentationCompactAdaptation(.popover) }
    }

    // MARK: Bottom bar

    /// One place for whatever is in hand: the tools, a selection, a highlight, or a photo or text box.
    @ViewBuilder private var bottomBar: some View {
        // On a narrow screen a selection, or the reading button once it has its chevron, needs a row of its own.
        let stacked = sizeClass != .regular && (model.selection != nil || model.canRead && model.readingMode != nil)
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: sizeClass == .regular ? 12 : 8))
        layout {
            if model.canRead, !model.isFollowing, model.editingItem == nil, model.shapes == nil, model.activeMark == nil { ReadButton(model: model) }
            Group {
                if model.isFollowing {
                    FollowBar(model: model)
                } else if let item = model.editingItem {
                    ItemBar(ink: model.canvas, item: item)
                } else if let shapes = model.shapes {
                    ShapeBar(ink: model.canvas, shapes: shapes)
                } else if let mark = model.activeMark {
                    MarkBar(model: model, reference: mark)
                } else if model.selection != nil {
                    SelectionBar(model: model)
                } else {
                    ToolPalette(tools: model.tools, isBoard: model.doc.note.kind == .whiteboard)
                        .fadesWhileDrawing(model.barFade)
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
        // Two rows where one doesn't fit.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                colors
                BarDivider()
                actions
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) { colors }
                HStack(spacing: 2) { actions }
            }
        }
        .padding(5)
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var colors: some View {
        ForEach(MarkColor.allCases, id: \.self) { color in
            Button { model.highlightSelection(color) } label: { Swatch(hex: color.hex) }
                .buttonStyle(KitBareStyle(radius: 22))
                .accessibilityLabel("Highlight \(color.rawValue)")
        }
    }

    @ViewBuilder private var actions: some View {
        BarWord(title: "Add note", icon: "note.text.badge.plus") { model.noteOnSelection() }
        KitIconButton("Copy", "doc.on.doc") { model.copySelection() }
        KitIconButton("Clear selection", "xmark") { model.canvas?.clearSelection() }
    }
}

private struct MarkBar: View {
    let model: EditorModel
    let reference: MarkReference

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                colors
                BarDivider()
                actions
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) { colors }
                HStack(spacing: 2) { actions }
            }
        }
        .padding(5)
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var colors: some View {
        ForEach(MarkColor.allCases, id: \.self) { color in
            Button { model.update(reference) { $0.color = color } } label: { Swatch(hex: color.hex, isOn: reference.mark.color == color) }
                .buttonStyle(KitBareStyle(radius: 22))
                .accessibilityLabel("Make \(color.rawValue)")
                .accessibilityAddTraits(reference.mark.color == color ? .isSelected : [])
        }
    }

    @ViewBuilder private var actions: some View {
        Button { model.noteEditor = reference } label: {
            HStack(spacing: 8) {
                KitIcon("note.text")
                Text(reference.mark.note.isEmpty ? "Add note" : reference.mark.note).lineLimit(1)
            }
            .frame(maxWidth: 180)
        }
        .buttonStyle(.kit(.quiet))
        .fixedSize()
        KitIconButton("Delete highlight", "trash") { model.delete(reference) }
    }
}

/// For a photo or text box in hand.
struct ItemBar: View {
    let ink: (any InkEditing)?
    let item: Item

    var body: some View {
        HStack(spacing: 2) {
            if item.kind == .text {
                KitIconButton("Smaller text", "textformat.size.smaller") { ink?.changeFontSize(by: -2) }
                KitIconButton("Larger text", "textformat.size.larger") { ink?.changeFontSize(by: 2) }
            }
            KitIconButton(item.kind == .text ? "Delete text box" : "Delete photo", "trash") { ink?.deleteEditedItem() }
            BarDone { ink?.endEditing() }
        }
        .padding(5)
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// A dot of colour in a full-sized target. The chosen one has a ring and a tick.
struct Swatch: View {
    let hex: String
    var isOn = false

    var body: some View {
        Circle().fill(Color(UIColor(hex: hex)))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(Theme.edge, lineWidth: 1))
            .overlay { if isOn { KitIcon("checkmark", size: 16).foregroundStyle(tick).dynamicTypeSize(.large) } }
            .overlay { if isOn { Circle().strokeBorder(Theme.ink, lineWidth: 2).padding(-6) } }
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }

    /// Black or white, whichever shows on this colour.
    private var tick: Color { Color(ShapeFill.textColor(on: ShapeFill(hex: hex, strength: 1), isDark: false)) }
}
