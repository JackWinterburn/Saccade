import SwiftUI

#if targetEnvironment(macCatalyst)
private struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        // No buttons: the toolbar would make the whole thing into one.
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.quiet).accessibilityHidden(true)
            TextField("Search all notes", text: $text)
                .textFieldStyle(.plain)
                .focused(focused)
                .autocorrectionDisabled()
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(Theme.quiet)
                .opacity(text.isEmpty ? 0 : 1)
                .onTapGesture { text = "" }
                .accessibilityLabel("Clear search")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(text.isEmpty)
        }
        .padding(.horizontal, 10)
        .frame(width: 230, height: 32)
    }
}
#endif

/// The notes and folders in one place.
struct PlaceView: View {
    let place: Place
    let library: Library
    let browser: LibraryBrowser
    let actions: LibraryActions
    @State private var query = ""
    @FocusState private var searches: Bool
    @State private var showsSearch = false
    /// The notes ticked so far, while choosing several.
    @State private var chosen: Set<UUID>?
    /// Shrinking away, before the rest close up around the gap.
    @State private var leaving: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var isSearching: Bool { !query.isEmpty }
    private var kind: NoteKind? { browser.kind }

    private var folder: Folder? { if case .folder(let id) = place { library.tree[id] } else { nil } }

    private var folders: [Folder] {
        if isSearching { return library.tree.rows().map(\.folder).filter { $0.name.localizedCaseInsensitiveContains(query) } }
        // The sidebar is out of sight on iPhone and on an iPad held upright, so the main screen leads into folders too.
        return place == .all ? library.tree.children(of: nil) : folder.map { library.tree.children(of: $0.id) } ?? []
    }

    /// Searching looks everywhere, because the usual reason to search is not knowing where something is.
    private var notes: [Note] {
        AppState.shared.preferences.sort.sorted((isSearching ? library.search(query) : library.notes(in: place)).filter { kind == nil || $0.kind == kind })
    }

    var body: some View {
        Group {
            if place == .trash {
                TrashList(library: library)
            } else if library.loaded, library.active.isEmpty, library.tree.isEmpty {
                Welcome(actions: actions)
            } else {
                #if targetEnvironment(macCatalyst)
                shelf.background {
                    Group {
                        Button("Search") { searches = true }.keyboardShortcut("f")
                        // Left to the field, Esc would give up the keyboard but keep the search.
                        if searches { Button("Clear search") { (query, searches) = ("", false) }.keyboardShortcut(.escape, modifiers: []) }
                    }
                    .opacity(0).accessibilityHidden(true)
                } // the system's search field is drawn wrongly in a bar that's part of the window, so the toolbar has our own
                #else
                shelf.searchable(text: $query, isPresented: $showsSearch, prompt: "Search all notes")
                    .background { Button("Search") { showsSearch = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.desk)
        .navigationTitle(chosen.map { $0.isEmpty ? "Select notes" : "\($0.count) selected" } ?? place.title(in: library))
        .navigationBarTitleDisplayMode(chosen == nil ? .automatic : .inline)
        .toolbar { if place != .trash { toolbar } else { ToolbarItem(placement: .primaryAction) { ActionButton(.settings) } } }
        .onChange(of: browser.request, initial: true) { _, request in
            guard let request, place == browser.place else { return }
            browser.request = nil
            switch request {
            case .select: chosen = []
            case .search: (searches, showsSearch) = (true, true)
            }
        }
    }

    // MARK: Bars

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let chosen {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { self.chosen = nil } }
            ToolbarItemGroup(placement: .bottomBar) {
                // Words, because the bar drops them when there's a symbol to show instead.
                Button("Move to…") { browser.sheet = .moveNotes(chosen); self.chosen = nil }
                    .disabled(chosen.isEmpty)
                Spacer()
                Button("Delete", role: .destructive) {
                    self.chosen = nil
                    takeAway(chosen) { chosen.forEach(library.trash) }
                }
                    .disabled(chosen.isEmpty)
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis") { more }
                Menu("New", systemImage: "plus") { NewButtons() }
            }
            #if targetEnvironment(macCatalyst)
            if !library.active.isEmpty || !library.tree.isEmpty { ToolbarItem(placement: .primaryAction) { SearchField(text: $query, focused: $searches) } }
            #endif
        }
    }

    /// How the notes are shown, then the folder they're in, then the rest of the app.
    @ViewBuilder private var more: some View {
        @Bindable var browser = browser
        @Bindable var preferences = AppState.shared.preferences
        ActionButton(.selectNotes)
        Picker("Show", systemImage: "line.3.horizontal.decrease", selection: $browser.kind) {
            Text("Every kind").tag(NoteKind?.none)
            ForEach(NoteKind.allCases, id: \.self) { Text($0.plural).tag(Optional($0)) }
        }
        .pickerStyle(.menu)
        Picker("Sort by", systemImage: "arrow.up.arrow.down", selection: $preferences.sort) { ForEach(NoteSort.allCases, id: \.self) { Text($0.label) } }
            .pickerStyle(.menu)
        if let folder {
            Menu("This folder", systemImage: "folder") { FolderMenu(folder: folder, library: library, browser: browser) }
        }
        Divider()
        ActionButton(.palette, "Commands")
        ActionButton(.settings)
    }

    // MARK: Contents

    private var shelf: some View {
        let notes = notes, folders = folders
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let kind {
                    Button { browser.kind = nil } label: {
                        Label("\(kind.plural) only", systemImage: "xmark.circle.fill").font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .accessibilityHint("Shows every kind again")
                }
                if !folders.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 12)], spacing: 12) {
                        ForEach(folders) { folder in
                            Button { browser.place = .folder(folder.id) } label: { FolderTile(folder: folder, library: library) }
                                .buttonStyle(.plain)
                                .contextMenu { FolderMenu(folder: folder, library: library, browser: browser) }
                                .libraryDrag(.folder(folder.id), browser)
                                .libraryDrop(library, into: folder.id)
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 22, alignment: .top)], spacing: 28) {
                    ForEach(notes) { note in
                        ZStack { card(note) }.transition(.opacity)
                    }
                }
            }
            .padding(20)
            // Only when something arrives or leaves. Searching and loading should be instant.
            .animation(.smooth(duration: 0.35), value: library.loaded ? library.notes(in: place).count + library.tree.rows().count * 10_000 : -1)
            if library.loaded, notes.isEmpty, folders.isEmpty { empty.padding(.top, 60) }
        }
    }

    @ViewBuilder private func card(_ note: Note) -> some View {
        let home = folder == nil || isSearching ? library.tree[note.folder] : nil
        if let chosen {
            let isOn = chosen.contains(note.id)
            Button { self.chosen?.formSymmetricDifference([note.id]) } label: {
                NoteCard(note: note, folder: home, library: library)
                    .opacity(isOn ? 1 : 0.6)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(isOn ? .white : Theme.accent, Theme.accent)
                            .padding(8)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        } else {
            let isLeaving = leaving.contains(note.id)
            Button { actions.open(note) } label: {
                // Here and not as a transition, which would act on the menu's container and leave the picture behind.
                NoteCard(note: note, folder: home, library: library)
                    .scaleEffect(isLeaving && !reducesMotion ? 0.8 : 1)
                    .opacity(isLeaving ? 0 : 1)
            }
                .buttonStyle(.plain)
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { browser.tapped = $0.location })
                .contextMenu { menu(for: note) }
                .libraryDrag(.note(note.id), browser)
        }
    }

    /// Shows notes going before they go. A touch-and-hold menu lifts its note off the page, and has to put it down first
    /// or the note would vanish in mid-air.
    private func takeAway(_ ids: Set<UUID>, fromMenu: Bool = false, then change: @escaping () -> Void) {
        Task {
            if fromMenu { try? await Task.sleep(for: .milliseconds(300)) }
            withAnimation(.easeOut(duration: 0.2)) { leaving = ids }
            try? await Task.sleep(for: .milliseconds(190))
            change()
            try? await Task.sleep(for: .milliseconds(400))
            leaving.subtract(ids)
        }
    }

    private func menu(for note: Note) -> some View {
        NoteMenu(note: note, library: library, browser: browser) {
            if place == .favourites { takeAway([note.id], fromMenu: true) { library.toggleFavourite(note.id) } } else { library.toggleFavourite(note.id) }
        } delete: { takeAway([note.id], fromMenu: true) { library.trash(note.id) } }
    }

    @ViewBuilder private var empty: some View {
        if isSearching {
            ContentUnavailableView.search(text: query)
        } else if let kind {
            ContentUnavailableView("No \(kind.plural.lowercased()) here", systemImage: place.symbol)
        } else {
            switch place {
            case .favourites: ContentUnavailableView("No favourites yet", systemImage: "star", description: Text("Press and hold a note to add it."))
            case .unsorted: ContentUnavailableView("Nothing to sort", systemImage: "tray", description: Text("Notes that aren’t in a folder appear here."))
            default:
                ContentUnavailableView {
                    Label("Nothing here yet", systemImage: place.symbol)
                } description: {
                    Text("Notes you make here stay in this folder.")
                } actions: {
                    Menu("New") { NewButtons() }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

extension NoteKind {
    var plural: String {
        switch self {
        case .notebook: "Notebooks"
        case .document: "Documents"
        case .whiteboard: "Whiteboards"
        case .pdf: "PDFs"
        }
    }
}

struct NewButtons: View {
    var body: some View {
        ActionButton(.newNotebook, "Notebook")
        ActionButton(.newDocument, "Document")
        ActionButton(.newWhiteboard, "Whiteboard")
        ActionButton(.newFolder, "Folder")
        ActionButton(.newDatabase, "Database")
        Divider()
        ActionButton(.importFile)
    }
}

private struct Welcome: View {
    let actions: LibraryActions

    var body: some View {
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
                    Button { actions.importFile() } label: { Text("Import a file").frame(maxWidth: .infinity).frame(height: 30) }
                        .buttonStyle(.borderedProminent)
                    Button { actions.openGuide() } label: { Text("Try the two-minute guide").frame(maxWidth: .infinity).frame(height: 30) }
                        .buttonStyle(.bordered)
                    HStack(spacing: 10) {
                        Button { actions.newNotebook() } label: { Text("Notebook").frame(maxWidth: .infinity).frame(height: 30) }
                            .accessibilityLabel("New notebook")
                        Button { actions.newDocument() } label: { Text("Document").frame(maxWidth: .infinity).frame(height: 30) }
                            .accessibilityLabel("New document")
                        Button { actions.newWhiteboard() } label: { Text("Whiteboard").frame(maxWidth: .infinity).frame(height: 30) }
                            .accessibilityLabel("New whiteboard")
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: 340)
            }
            .frame(maxWidth: 440)
            .padding(28)
            .padding(.top, 40)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct NoteCard: View {
    let note: Note
    /// Named under the note where that isn't already obvious.
    let folder: Folder?
    let library: Library
    @State private var cover: CGImage?
    @Environment(\.libraryIsCovered) private var isCovered

    private var progress: Double? { library.progress(through: note) }

    private var detail: String {
        switch note.kind {
        case .whiteboard: "Whiteboard"
        case .document: "Document"
        case .notebook, .pdf: note.pages.count == 1 ? "1 page" : "\(note.pages.count) pages"
        }
    }

    /// When a cover has to be drawn again.
    private struct Version: Hashable { let edited: Date, showsDatabases: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.white)
                .aspectRatio(0.76, contentMode: .fit)
                .overlay(alignment: .top) {
                    if let cover = cover ?? Thumbnails.lastShown(note.id) { Image(decorative: cover, scale: 1).resizable().scaledToFill() }
                }
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline, lineWidth: 0.5))
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        GeometryReader { box in Theme.fixation.frame(width: box.size.width * progress) }.frame(height: 3)
                    }
                }
                .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if let icon = library.icon(of: note) { Text(icon).font(.subheadline).accessibilityHidden(true) }
                    Text(note.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if note.favourite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.accent).accessibilityLabel("Favourite") }
                }
                Text("\(detail), \(note.lastEdited.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(Theme.quiet)
                if let folder {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.fill").foregroundStyle(folder.color.color)
                        Text(folder.name).foregroundStyle(Theme.quiet).lineLimit(1)
                    }
                    .font(.caption)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("In \(folder.name)")
                }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: isCovered ? nil : Version(edited: note.lastEdited, showsDatabases: library.databases.isLoaded && library.showsDatabases(note))) {
            if !isCovered { cover = await Thumbnails.shared.cover(note, in: library.disk, keeps: !library.showsDatabases(note)) ?? cover }
        }
    }
}

private struct TrashList: View {
    let library: Library
    @State private var deleting: Deleted?

    /// Anything that can be put back.
    private struct Deleted: Identifiable {
        let id: UUID
        let title: String
        let home: String
        let at: Date
        let restore: () -> Void
        let erase: () async -> Void
    }

    private var all: [Deleted] {
        let databases = library.databases
        let notes = library.trashed.map { note in
            Deleted(id: note.id, title: [library.icon(of: note), note.title].compactMap(\.self).joined(separator: " "), home: "Goes back to \(library.tree[note.folder]?.name ?? "Unsorted")", at: note.deletedAt ?? note.modifiedAt) { library.restore(note.id) } erase: { await library.deleteForever(note.id) }
        }
        let whole = databases.deleted.map { database in
            Deleted(id: database.id, title: database.title, home: "Goes back to Databases", at: database.deletedAt.value ?? .distantPast) { databases.change(database.id, "Restore") { $0.setDeleted(false) } } erase: { await library.erase(database: database.id) }
        }
        let items = databases.deletedItems.map { found in
            Deleted(id: found.item.id, title: found.item.title, home: "Goes back to \(found.database.title)", at: found.at) { databases.change(found.database.id, "Restore") { $0.restore([found.item.id]) } } erase: { await library.erase(database: found.database.id, items: [found.item.id]) }
        }
        return (notes + whole + items).sorted { $0.at > $1.at }
    }

    var body: some View {
        let all = all
        Group {
            if all.isEmpty {
                ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("What you delete stays here until you remove it for good."))
            } else {
                List(all) { one in
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.title)
                            Text(one.home).font(.caption).foregroundStyle(Theme.quiet)
                        }
                        Spacer()
                        Button("Restore", action: one.restore)
                        Button("Delete", role: .destructive) { deleting = one }
                    }
                    .buttonStyle(.borderless)
                }
                .animation(.smooth(duration: 0.35), value: all.count)
            }
        }
        .alert("Delete “\(deleting?.title ?? "")” for good?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { one in
            Button("Delete for good", role: .destructive) { Task { await one.erase() } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It’s removed from every device that shares this library. This can’t be undone.") }
    }
}
