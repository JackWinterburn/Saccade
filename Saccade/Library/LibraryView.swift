import SwiftUI
import UniformTypeIdentifiers

enum LibraryFilter: String, CaseIterable {
    case all = "All", pdf = "PDFs", notebook = "Notebooks", whiteboard = "Whiteboards", favourites = "Favourites"

    func includes(_ note: Note) -> Bool {
        switch self {
        case .all: true
        case .pdf: note.kind == .pdf
        case .notebook: note.kind == .notebook
        case .whiteboard: note.kind == .whiteboard
        case .favourites: note.favourite
        }
    }
}

struct LibraryView: View {
    let library: Library
    let actions: LibraryActions
    @State private var filter = LibraryFilter.all
    @State private var query = ""
    @State private var showsTrash = false
    @State private var renaming: Note?
    @State private var newTitle = ""

    private var notes: [Note] {
        library.active
            .filter { filter.includes($0) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.loaded, library.active.isEmpty { welcome } else { shelf }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.desk)
            .navigationTitle("Saccade")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Sync between devices", systemImage: "arrow.triangle.2.circlepath.icloud") { actions.showSync() }
                        Button("Recently deleted", systemImage: "trash") { showsTrash = true }
                    }
                    Menu("New", systemImage: "plus") { createButtons }
                }
            }
        }
        .sheet(isPresented: $showsTrash) { TrashSheet(library: library) }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Title", text: $newTitle)
            Button("Rename") { if let renaming { library.rename(renaming.id, to: newTitle) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private var createButtons: some View {
        Button("Import PDF", systemImage: "doc.richtext") { actions.importPDF() }
        Button("Notebook", systemImage: "book.closed") { actions.newNotebook() }
        Button("Whiteboard", systemImage: "scribble.variable") { actions.newWhiteboard() }
    }

    private var shelf: some View {
        ScrollView {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LibraryFilter.allCases, id: \.self) { option in
                        Button { filter = option } label: {
                            Text(option.rawValue)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(filter == option ? Color.white : Theme.ink)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(filter == option ? Theme.accentFill : Theme.surface, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == option ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 22, alignment: .top)], spacing: 28) {
                ForEach(notes) { note in
                    Button { actions.open(note) } label: { NoteCard(note: note, library: library) }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: note) }
                }
            }
            .padding(20)
            if library.loaded, notes.isEmpty {
                ContentUnavailableView(query.isEmpty ? "Nothing here yet" : "No notes match “\(query)”", systemImage: "tray")
                    .padding(.top, 60)
            }
        }
        .searchable(text: $query, prompt: "Search titles")
    }

    @ViewBuilder private func menu(for note: Note) -> some View {
        Button("Rename", systemImage: "pencil") {
            newTitle = note.title
            renaming = note
        }
        Button(note.favourite ? "Remove from favourites" : "Add to favourites", systemImage: note.favourite ? "star.slash" : "star") { library.toggleFavourite(note.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { library.trash(note.id) }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Text("Read without moving your eyes")
                        .font(.title2.weight(.semibold))
                    Text("Import a PDF and read it one word at a time. Stop on any word to highlight, draw or write, then carry on from the same place.")
                        .foregroundStyle(Theme.quiet)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button { actions.importPDF() } label: { Text("Import a PDF").frame(maxWidth: .infinity).frame(height: 30) }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accentFill)
                    Button { actions.openGuide() } label: { Text("Try the two-minute guide").frame(maxWidth: .infinity).frame(height: 30) }
                        .buttonStyle(.bordered)
                    HStack(spacing: 10) {
                        Button { actions.newNotebook() } label: { Text("New notebook").frame(maxWidth: .infinity).frame(height: 30) }
                        Button { actions.newWhiteboard() } label: { Text("New whiteboard").frame(maxWidth: .infinity).frame(height: 30) }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: 340)
            }
            .frame(maxWidth: 440)
            .padding(28)
            .padding(.top, 70)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct NoteCard: View {
    let note: Note
    let library: Library
    @State private var cover: CGImage?

    private var progress: Double? {
        guard note.kind == .pdf, note.pages.count > 1, let reading = library.readings[note.id],
              let page = note.pages.firstIndex(where: { $0.id == reading.pageID }) else { return nil }
        return Double(page + 1) / Double(note.pages.count)
    }

    private var detail: String {
        switch note.kind {
        case .whiteboard: "Whiteboard"
        case .notebook, .pdf: note.pages.count == 1 ? "1 page" : "\(note.pages.count) pages"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.white)
                .aspectRatio(0.76, contentMode: .fit)
                .overlay(alignment: .top) {
                    if let cover { Image(decorative: cover, scale: 1).resizable().scaledToFill() }
                }
                .clipShape(.rect(cornerRadius: 4))
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        GeometryReader { box in Theme.fixation.frame(width: box.size.width * progress) }.frame(height: 3)
                    }
                }
                .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(note.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if note.favourite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.accent).accessibilityLabel("Favourite") }
                }
                Text("\(detail), \(note.modifiedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(Theme.quiet)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: note.modifiedAt) { cover = await Thumbnails.shared.cover(note, in: library.disk) ?? cover }
    }
}

private struct TrashSheet: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Note?

    var body: some View {
        NavigationStack {
            Group {
                if library.trashed.isEmpty {
                    ContentUnavailableView("No deleted notes", systemImage: "trash", description: Text("Notes you delete stay here until you remove them for good."))
                } else {
                    List(library.trashed) { note in
                        HStack {
                            Text(note.title)
                            Spacer()
                            Button("Restore") { library.restore(note.id) }
                            Button("Delete", role: .destructive) { deleting = note }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("Recently deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")” for good?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete for good", role: .destructive) { if let deleting { Task { await library.deleteForever(deleting.id) } } }
        } message: { Text("It’s removed from every device that shares this library. This can’t be undone.") }
    }
}

struct SyncSheet: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Notes are stored", value: library.usesChosenFolder ? "In your sync folder" : "On this device only")
                    if library.usesChosenFolder {
                        LabeledContent("Folder", value: library.folderName)
                    }
                }
                Section {
                    Button(library.usesChosenFolder ? "Choose a different folder" : "Choose a sync folder") { picking = true }
                    if library.usesChosenFolder { Button("Stop syncing on this device") { run { await library.useThisDevice() } } }
                } footer: {
                    Text("Pick iCloud Drive on each of your devices. Your notes are copied into a Saccade folder there and stay in step. Originals are left where they are.")
                }
                if working { ProgressView("Copying notes") }
            }
            .disabled(working)
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { run { await library.useFolder(url) } }
            }
            .libraryErrors(library)
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}
