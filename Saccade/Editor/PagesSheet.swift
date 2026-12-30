import SwiftUI

/// Jump to a page, a chapter, or anything highlighted.
struct PagesSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.pages
    @State private var deleting: Int?
    @State private var choosesDocument = false
    @State private var added: (note: Note, count: Int)?

    enum Tab: String { case pages = "Pages", contents = "Contents", highlights = "Highlights" }

    private var tabs: [Tab] {
        model.canRead ? [.pages] + (model.doc.outline.isEmpty ? [] : [.contents]) + [.highlights] : [.pages]
    }

    private var marks: [(page: Int, mark: Mark)] { model.doc.highlights.map { ($0.number - 1, $0.mark) } }

    var body: some View {
        panel
            .sheet(isPresented: $choosesDocument) {
                NotePicker(library: model.library, title: "Add highlights to", suggestion: "Notes on \(model.doc.note.title)") { $0.kind.isText } onPick: { note in
                    send { note }
                } onCreate: { title in
                    send { try await model.library.createDocument(titled: title, in: model.doc.note.folder) }
                }
            }
            .kitDialog(addedTitle, isPresented: Binding { added != nil } set: { if !$0 { added = nil } }, presenting: added) { added in
                Button("Open document") {
                    dismiss()
                    AppState.shared.actions.open(added.note)
                }
                Button("Done", role: .cancel) {}
            } message: { added in
                Text(message(count: added.count, title: added.note.title))
            }
            .kitDialog("Delete page \((deleting ?? 0) + 1)?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { index in
                Button("Delete page", role: .destructive) { model.deletePage(index) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Everything on it goes too. This can’t be undone.")
            }
    }

    private var panel: some View {
        KitSheet(tab.rawValue, done: ("Done", true, { dismiss() })) {
            VStack(spacing: 8) {
                if tabs.count > 1 || (tab == .highlights && !marks.isEmpty) { switcher }
                switch tab {
                case .pages: grid
                case .contents: contents
                case .highlights: highlights
                }
            }
        }
    }

    private var switcher: some View {
        HStack(spacing: 8) {
            if tabs.count > 1 {
                KitSegments("Show", selection: $tab, options: tabs) { $0.rawValue }.frame(maxWidth: 360)
            }
            if tab == .highlights, !marks.isEmpty {
                KitIconButton("Add to a document", "text.badge.plus") { choosesDocument = true }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    private var addedTitle: LocalizedStringKey { added?.count == 0 ? "Nothing new to add" : "Highlights added" }

    private func message(count: Int, title: String) -> String {
        count == 0 ? "“\(title)” has all of these already." : "\(count) highlight\(count == 1 ? " is" : "s are") now in “\(title)”."
    }

    private func send(to target: @escaping () async throws -> Note) {
        let highlights = model.doc.highlights, source = model.doc.note
        Task {
            do {
                let note = try await target()
                added = (note, try await model.library.add(highlights, from: source, to: note))
            } catch {
                dismiss()
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func jump(to page: Int) {
        model.canvas?.scroll(toPage: page)
        dismiss()
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 150), spacing: 18)], spacing: 18) {
                    ForEach(Array(model.doc.note.pages.enumerated()), id: \.element.id) { index, page in
                        Button { jump(to: index) } label: {
                            VStack(spacing: 6) {
                                PageThumbnail(doc: model.doc, page: page)
                                    .overlay { if index == model.currentPage { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink, lineWidth: 2).padding(-5) } }
                                Text("\(index + 1)").kitText(.detail, color: Theme.inkThree).monospacedDigit()
                            }
                        }
                        .buttonStyle(KitBareStyle(radius: 8))
                        .accessibilityLabel("Page \(index + 1)")
                        .accessibilityAddTraits(index == model.currentPage ? .isSelected : [])
                        .contextMenu {
                            // PDF pages belong to the document; only pages added here can go.
                            if page.pdfIndex == nil, model.doc.note.pages.count > 1 {
                                Button("Delete page", kit: "trash", role: .destructive) { deleting = index }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .onAppear {
                if model.doc.note.pages.indices.contains(model.currentPage) { proxy.scrollTo(model.doc.note.pages[model.currentPage].id, anchor: .center) }
            }
        }
    }

    private var contents: some View {
        List(model.doc.outline) { entry in
            Button {
                if let page = model.doc.note.pages.firstIndex(where: { $0.pdfIndex == entry.pdfIndex }) { jump(to: page) }
            } label: {
                HStack {
                    Text(entry.title).kitText(.body).padding(.leading, CGFloat(entry.depth) * 16)
                    Spacer()
                    Text("\(entry.pdfIndex + 1)").kitText(.detail, color: Theme.inkThree).monospacedDigit()
                }
                .frame(minHeight: 44)
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Theme.hairline)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var highlights: some View {
        if marks.isEmpty {
            KitEmpty("No highlights yet", icon: "highlighter", text: "Select text on a page, or use the highlighter while a reading mode is on.")
        } else {
            List(marks, id: \.mark.id) { entry in
                Button {
                    dismiss()
                    model.canvas?.reveal(page: entry.page, entry.mark.rects.first ?? .zero)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Capsule().fill(Color(UIColor(hex: entry.mark.color.hex))).frame(width: 4)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.mark.text).kitText(.body).lineLimit(5)
                            if !entry.mark.note.isEmpty { Text(entry.mark.note).kitText(.description, color: Theme.inkTwo) }
                            Text("Page \(entry.page + 1)").kitText(.detail, color: Theme.inkThree)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Theme.hairline)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct PageThumbnail: View {
    let doc: NoteDocument
    let page: Page
    @State private var image: CGImage?

    var body: some View {
        Rectangle().fill(Color(page.paperColor))
            .aspectRatio(page.width / page.height, contentMode: .fit)
            .overlay { if let image { Image(decorative: image, scale: 1).resizable() } }
            .clipShape(.rect(cornerRadius: 8))
            .kitPaper(radius: 8)
            .task(id: page) {
                let folder = doc.disk, id = doc.note.id
                image = await doc.renderer.snapshot(page, doc.content(page.id), doc.drawings[page.id], width: 300) { folder.photoURL(id, $0) }
            }
    }
}

/// Writes the note attached to a highlight.
struct MarkNoteEditor: View {
    let model: EditorModel
    let reference: MarkReference
    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: EditorModel, reference: MarkReference) {
        self.model = model
        self.reference = reference
        _text = State(initialValue: reference.mark.note)
    }

    var body: some View {
        KitSheet("Note", cancel: { dismiss() }, done: ("Save", true, { save() })) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Capsule().fill(Color(UIColor(hex: reference.mark.color.hex))).frame(width: 4)
                        Text(reference.mark.text).kitText(.description, color: Theme.inkTwo).lineLimit(4)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    TextField("Write a note", text: $text, axis: .vertical)
                        .focused($focused)
                        .kitFieldLook(isFocused: focused)
                        .accessibilityIdentifier("noteField")
                }
                .padding(20)
            }
        }
        .onAppear { focused = true }
        .presentationDetents([.medium])
    }

    private func save() {
        model.update(reference) { $0.note = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        dismiss()
    }
}
