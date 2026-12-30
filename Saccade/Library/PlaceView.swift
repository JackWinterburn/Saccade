import SwiftUI

/// How the notes in a place are laid out.
private enum LibraryLayout: String, CaseIterable {
    case pictures, list

    var name: String { self == .pictures ? "Pictures" : "List" }
    var symbol: String { self == .pictures ? "square.grid.2x2" : "list.bullet" }
}

/// The notes and folders in one place.
struct PlaceView: View {
    let place: Place
    let library: Library
    let browser: LibraryBrowser
    let actions: LibraryActions
    @State private var query = ""
    @FocusState private var searches: Bool
    /// Where it's narrow, the search field is only there once it's asked for.
    @State private var showsSearch = false
    /// The notes ticked so far, while choosing several.
    @State private var chosen: Set<UUID>?
    /// Shrinking away, before the rest close up around the gap.
    @State private var leaving: Set<UUID> = []
    @State private var width: CGFloat = 0
    @AppStorage("libraryView") private var layout = LibraryLayout.pictures
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.sidebarIsBeside) private var sidebarIsBeside

    /// At the sides of the screen.
    private var margin: CGFloat { sizeClass == .regular ? 32 : 20 }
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

    /// Nothing at all has been made or imported yet.
    private var isWelcome: Bool { place != .trash && library.loaded && library.active.isEmpty && library.tree.isEmpty }
    private var canSearch: Bool { place != .trash && !isWelcome }
    /// Room for the search field beside the title.
    private var isWide: Bool { sizeClass == .regular && width >= 600 }
    private var offersNewFolder: Bool { !isSearching && (place == .all || folder != nil) }

    /// Only one solid button to a screen, so New steps back where the middle of the screen has one.
    private var newIsMain: Bool {
        if isWelcome { return false }
        if isSearching { return true }
        if !library.loaded || !notes.isEmpty || !folders.isEmpty { return true }
        if kind != nil { return false }
        return place == .favourites || place == .unsorted
    }

    private var title: String { chosen.map { $0.isEmpty ? "Select notes" : "\($0.count) selected" } ?? place.title(in: library) }

    /// Up a level from a folder, as the system's bar would have offered.
    private var back: (name: String, action: () -> Void)? {
        guard chosen == nil, case .folder(let id) = place, library.tree[id] != nil else { return nil }
        let parent = library.tree.path(to: id).dropLast().last
        return (name: parent?.name ?? "All notes", action: { browser.place = parent.map { Place.folder($0.id) } ?? .all })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.paper)
        .background { if canSearch { searchKeys } }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let chosen { selectionBar(chosen) } }
        .navigationTitle(title)
        .kitHidesBar()
        .onChange(of: searches) { _, searches in if !searches, query.isEmpty { showsSearch = false } }
        .onChange(of: browser.request, initial: true) { _, request in
            guard let request, place == browser.place else { return }
            browser.request = nil
            switch request {
            case .select: chosen = []
            case .search: search()
            }
        }
    }

    private func search() {
        showsSearch = true
        Task {
            // The field, or the screen it's on, may only just be on its way.
            try? await Task.sleep(for: .milliseconds(100))
            searches = true
        }
    }

    /// ⌘F and Esc.
    private var searchKeys: some View {
        Group {
            Button("Search") { search() }.keyboardShortcut("f")
            // Left to the field, Esc would give up the keyboard but keep the search.
            if searches { Button("Clear search") { (query, searches) = ("", false) }.keyboardShortcut(.escape, modifiers: []) }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Top and bottom

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if sidebarIsBeside, !browser.showsSidebar { SidebarToggle(shows: false) { actions.app.toggleSidebar() } }
                KitHeader(title, back: back) { buttons }
            }
            if canSearch, !isWide, sizeClass == .regular || showsSearch || isSearching { searchField }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 12)
    }

    private var searchField: some View {
        KitSearchField("Search all notes", text: $query, focused: $searches).autocorrectionDisabled()
    }

    @ViewBuilder private var buttons: some View {
        if chosen != nil {
            Button("Done") { chosen = nil }.buttonStyle(.kit(.plain))
        } else if place == .trash {
            KitIconButton("Settings", "gearshape") { AppState.shared.showSettings() }
        } else {
            if canSearch, isWide { searchField.frame(width: 240) }
            KitMenu { more } label: { KitIconFace(icon: "ellipsis") }
                .buttonStyle(KitBareStyle(radius: 12))
                .accessibilityLabel("More")
            KitMenu("New", icon: "plus") { NewButtons() }
                .buttonStyle(.kit(newIsMain ? .main : .plain))
        }
    }

    /// Every kind, then each on its own.
    private var kinds: [NoteKind?] { [nil] + NoteKind.allCases.map { Optional($0) } }

    /// How the notes are shown, then the folder they're in, then the rest of the app.
    @ViewBuilder private var more: some View {
        @Bindable var browser = browser
        @Bindable var preferences = AppState.shared.preferences
        ActionButton(.selectNotes)
        KitMenuChoice("View", selection: $layout, options: LibraryLayout.allCases, name: { $0.name }, icon: { $0.symbol })
        KitSubmenu("Show", icon: "line.3.horizontal.decrease") {
            KitMenuChoice("Show", selection: $browser.kind, options: kinds, name: { $0?.plural ?? "Every kind" })
        }
        KitSubmenu("Sort by", icon: "arrow.up.arrow.down") {
            KitMenuChoice("Sort by", selection: $preferences.sort, options: NoteSort.allCases, name: { $0.label })
        }
        if let folder {
            KitSubmenu("This folder", icon: "folder") { FolderMenu(folder: folder, library: library, browser: browser) }
        }
        Divider()
        ActionButton(.palette, "Commands")
        ActionButton(.settings)
    }

    private func selectionBar(_ ids: Set<UUID>) -> some View {
        HStack(spacing: 8) {
            Button("Move to…", kit: "folder") {
                browser.sheet = .moveNotes(ids)
                chosen = nil
            }
            .buttonStyle(.kit(.quiet))
            Button(role: .destructive) {
                chosen = nil
                takeAway(ids) { ids.forEach(library.trash) }
            } label: {
                Label("Delete", kit: "trash").foregroundStyle(ids.isEmpty ? Theme.inkThree : Theme.red)
            }
            .buttonStyle(.kit(.quiet))
        }
        .disabled(ids.isEmpty)
        .padding(6)
        .kitFloating(radius: 17)
        .padding(12)
    }

    // MARK: Contents

    @ViewBuilder private var content: some View {
        if place == .trash {
            TrashList(library: library)
        } else if isWelcome {
            Welcome(actions: actions)
        } else {
            shelf
        }
    }

    private var shelf: some View {
        let notes = notes, folders = folders
        let showsFolders = !folders.isEmpty || offersNewFolder && !notes.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let kind {
                    Button("\(kind.plural) only", kit: "xmark.circle.fill") { browser.kind = nil }
                        .buttonStyle(.kit(.plain))
                        .accessibilityHint("Shows every kind again")
                }
                if showsFolders { folderGrid(folders) }
                if layout == .list { list(notes) } else { grid(notes) }
            }
            .padding(.horizontal, margin)
            .padding(.top, 4)
            .padding(.bottom, 20)
            // Only when something arrives or leaves. Searching and loading should be instant.
            .animation(.smooth(duration: 0.35), value: library.loaded ? library.notes(in: place).count + library.tree.rows().count * 10_000 : -1)
            if library.loaded, notes.isEmpty, folders.isEmpty { empty.frame(maxWidth: .infinity).padding(.top, 60) }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var folderColumns: [GridItem] {
        if sizeClass == .compact { return Array(repeating: GridItem(.flexible(), spacing: 12), count: textSize.isAccessibilitySize ? 1 : 2) }
        return [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 360 : 240), spacing: 12)]
    }

    private var noteColumns: [GridItem] {
        if sizeClass == .compact { return Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2) }
        // Larger text needs wider cards, or names break in the middle of words.
        let width: ClosedRange<CGFloat> = textSize.isAccessibilitySize ? 300...380 : 152...190
        return [GridItem(.adaptive(minimum: width.lowerBound, maximum: width.upperBound), spacing: 28, alignment: .top)]
    }

    private func folderGrid(_ folders: [Folder]) -> some View {
        LazyVGrid(columns: folderColumns, alignment: .leading, spacing: 12) {
            ForEach(folders) { folder in FolderChip(folder: folder, library: library, browser: browser) }
            if offersNewFolder {
                Button("New folder", kit: "plus") { browser.sheet = .folder(nil, parent: folder?.id) }
                    .buttonStyle(.kit(.quiet))
                    .frame(minHeight: 56)
            }
        }
    }

    private func grid(_ notes: [Note]) -> some View {
        LazyVGrid(columns: noteColumns, alignment: .leading, spacing: 28) {
            ForEach(notes) { note in
                ZStack { card(note) }.transition(.opacity)
            }
        }
    }

    private func list(_ notes: [Note]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(notes) { note in
                VStack(spacing: 0) {
                    line(note)
                    Theme.hairline.frame(height: 1).accessibilityHidden(true)
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder private func card(_ note: Note) -> some View {
        let home = folder == nil || isSearching ? library.tree[note.folder] : nil
        if let chosen {
            let isOn = chosen.contains(note.id)
            Button { self.chosen?.formSymmetricDifference([note.id]) } label: {
                NoteCard(note: note, folder: home, library: library)
                    .overlay(alignment: .topTrailing) { if isOn { tick } }
                    .background { if isOn { selectedPad } }
            }
            .buttonStyle(KitBareStyle(radius: 14))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        } else {
            let isLeaving = leaving.contains(note.id)
            Button { actions.open(note) } label: {
                // Here and not as a transition, which would act on the menu's container and leave the picture behind.
                NoteCard(note: note, folder: home, library: library)
                    .scaleEffect(isLeaving && !reducesMotion ? 0.8 : 1)
                    .opacity(isLeaving ? 0 : 1)
            }
                .buttonStyle(KitBareStyle(radius: 8))
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { browser.tapped = $0.location })
                .contextMenu { menu(for: note) }
                .libraryDrag(.note(note.id), browser)
                .overlay(alignment: .top) { moreButton(note).opacity(isLeaving ? 0 : 1) }
        }
    }

    private var tick: some View {
        KitIcon("checkmark", size: 16)
            .foregroundStyle(Theme.onInk)
            .dynamicTypeSize(.large)
            .frame(width: 26, height: 26)
            .background(Theme.ink, in: .circle)
            .padding(8)
    }

    private var selectedPad: some View {
        RoundedRectangle(cornerRadius: 14).fill(Theme.selected)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.ink, lineWidth: 2))
            .padding(-8)
    }

    /// Beside the title. It isn't part of the card, which is a button itself, so a clear stand-in for the picture puts it there.
    private func moreButton(_ note: Note) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Color.clear.aspectRatio(NoteCard.ratio, contentMode: .fit).allowsHitTesting(false)
            KitMenu { menu(for: note) } label: { KitIconFace(icon: "ellipsis") }
                .buttonStyle(KitBareStyle(radius: 12))
                .accessibilityLabel("More for \(note.title)")
                .padding(.trailing, -10)
        }
    }

    @ViewBuilder private func line(_ note: Note) -> some View {
        let home = library.tree[note.folder]
        if let chosen {
            let isOn = chosen.contains(note.id)
            Button { self.chosen?.formSymmetricDifference([note.id]) } label: { NoteLine(note: note, folder: home, library: library, isChosen: isOn) }
                .buttonStyle(KitBareStyle(radius: 10))
                .background(isOn ? Theme.selected : .clear, in: .rect(cornerRadius: 10))
                .accessibilityAddTraits(isOn ? .isSelected : [])
        } else {
            let isLeaving = leaving.contains(note.id)
            HStack(spacing: 4) {
                Button { actions.open(note) } label: { NoteLine(note: note, folder: home, library: library) }
                    .buttonStyle(KitBareStyle(radius: 10))
                    .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { browser.tapped = $0.location })
                KitIconButton(note.favourite ? "Remove from favourites" : "Add to favourites", note.favourite ? "star.fill" : "star") {
                    toggleFavourite(note)
                }
            }
            .scaleEffect(isLeaving && !reducesMotion ? 0.8 : 1)
            .opacity(isLeaving ? 0 : 1)
            .contentShape(.rect)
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

    /// In Favourites, a note that stops being one leaves.
    private func toggleFavourite(_ note: Note, fromMenu: Bool = false) {
        if place == .favourites { takeAway([note.id], fromMenu: fromMenu) { library.toggleFavourite(note.id) } } else { library.toggleFavourite(note.id) }
    }

    private func menu(for note: Note) -> some View {
        NoteMenu(note: note, library: library, browser: browser) {
            toggleFavourite(note, fromMenu: true)
        } delete: { takeAway([note.id], fromMenu: true) { library.trash(note.id) } }
    }

    @ViewBuilder private var empty: some View {
        if isSearching {
            KitEmpty("No results for “\(query)”", icon: "magnifyingglass", text: "Check the spelling, or try another word.")
        } else if let kind {
            KitEmpty("No \(kind.plural.lowercased()) here", icon: place.symbol, text: "Only \(kind.plural.lowercased()) are being shown.") {
                Button("Show every kind") { browser.kind = nil }.buttonStyle(.kit(.main))
            }
        } else {
            switch place {
            case .favourites: KitEmpty("No favourites yet", icon: "star", text: "Press and hold a note to add it.")
            case .unsorted: KitEmpty("Nothing to sort", icon: "tray", text: "Notes that aren’t in a folder appear here.")
            default:
                KitEmpty("Nothing here yet", icon: place.symbol, text: "Notes you make here stay in this folder.") {
                    KitMenu("New", icon: "plus") { NewButtons() }.buttonStyle(.kit(.main))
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
            KitEmpty("Read without moving your eyes", icon: "book",
                     text: "Import a PDF and read it one word at a time. Stop on any word to highlight, draw or write, then carry on from the same place.") {
                VStack(spacing: 10) {
                    Button("Import a file") { actions.importFile() }.buttonStyle(.kit(.main, fills: true))
                    Button("Try the two-minute guide") { actions.openGuide() }.buttonStyle(.kit(.plain, fills: true))
                    // Side by side each is only as wide as its word needs, as equal thirds cut the longest in two.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { starts(fills: false) }
                        VStack(spacing: 8) { starts(fills: true) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
    }

    @ViewBuilder private func starts(fills: Bool) -> some View {
        Button("Notebook") { actions.newNotebook() }.buttonStyle(.kit(.quiet, fills: fills)).accessibilityLabel("New notebook")
        Button("Document") { actions.newDocument() }.buttonStyle(.kit(.quiet, fills: fills)).accessibilityLabel("New document")
        Button("Whiteboard") { actions.newWhiteboard() }.buttonStyle(.kit(.quiet, fills: fills)).accessibilityLabel("New whiteboard")
    }
}

/// A folder among the notes, with a … button for the pointer and the keyboard. Touch has the menu that holding opens.
private struct FolderChip: View {
    let folder: Folder
    let library: Library
    let browser: LibraryBrowser
    @State private var isHovered = false
    @FocusState private var isFocused: Bool
    @FocusState private var isMenuFocused: Bool

    var body: some View {
        let hasMore = UIDevice.current.userInterfaceIdiom != .phone
        let showsMore = hasMore && (isHovered || isFocused || isMenuFocused)
        Button { browser.place = .folder(folder.id) } label: { FolderTile(folder: folder, library: library, hidesCount: showsMore) }
            .buttonStyle(KitBareStyle(radius: 12))
            .focused($isFocused)
            .contextMenu { FolderMenu(folder: folder, library: library, browser: browser) }
            .libraryDrag(.folder(folder.id), browser)
            .libraryDrop(library, into: folder.id)
            .overlay(alignment: .trailing) {
                if hasMore {
                    KitMenu { FolderMenu(folder: folder, library: library, browser: browser) } label: { KitIconFace(icon: "ellipsis") }
                        .buttonStyle(KitBareStyle(radius: 12))
                        .focused($isMenuFocused)
                        .accessibilityLabel("More for \(folder.name)")
                        .opacity(showsMore ? 1 : 0)
                        .padding(.trailing, 4)
                }
            }
            .onHover { isHovered = $0 }
    }
}

/// What a note is and when it was last touched, in words.
private enum NoteWords {
    static func kind(_ kind: NoteKind) -> String {
        switch kind {
        case .notebook: "Notebook"
        case .document: "Document"
        case .whiteboard: "Whiteboard"
        case .pdf: "PDF"
        }
    }

    static func read(_ progress: Double) -> String { "\(Int((progress * 100).rounded()))% read" }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        if days > 0, days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) { return date.formatted(.dateTime.day().month(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

private struct NoteCard: View {
    /// A page's picture, wide to tall.
    static let ratio: CGFloat = 152.0 / 190.0

    let note: Note
    /// Named under the note where that isn't already obvious.
    let folder: Folder?
    let library: Library
    /// The picture, and whether it was drawn dark.
    @State private var cover: (image: CGImage, dark: Bool)?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.libraryIsCovered) private var isCovered
    @Environment(\.dynamicTypeSize) private var textSize

    private var progress: Double? { library.progress(through: note) }

    private var detail: String {
        "\(NoteWords.kind(note.kind)), \(progress.map { NoteWords.read($0) } ?? NoteWords.day(note.lastEdited))"
    }

    /// When a cover has to be drawn again.
    private struct Version: Hashable { let edited: Date, showsDatabases: Bool, dark: Bool }

    /// Documents follow their own setting. Paper and PDFs look as they are.
    private var isDark: Bool { note.kind.isText && AppState.shared.preferences.documentTheme.isDark(appIsDark: colorScheme == .dark) }

    /// Until the right one is drawn, the other appearance's is better than nothing.
    private var picture: CGImage? {
        if let cover, cover.dark == isDark { return cover.image }
        return Thumbnails.lastShown(note.id, dark: isDark) ?? cover?.image
    }

    private var sheet: Color { isDark ? Color(Theme.uiPaper.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))) : .white }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(sheet)
                .aspectRatio(Self.ratio, contentMode: .fit)
                .overlay(alignment: .top) {
                    if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() }
                }
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        GeometryReader { box in Theme.progress.frame(width: box.size.width * progress) }.frame(height: 4)
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
                .kitPaper(radius: 8)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    if let icon = library.icon(of: note) { Text(icon).kitText(.body).accessibilityHidden(true) }
                    Text(note.title).font(.kit(.body, weight: .medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                }
                // Down here, as beside the title it pushes a name that would fit onto two lines.
                HStack(spacing: 4) {
                    if note.favourite {
                        KitIcon("star.fill", size: 13).foregroundStyle(Theme.ink).accessibilityElement().accessibilityLabel("Favourite")
                    }
                    Text(detail).kitText(.detail, color: Theme.inkThree).multilineTextAlignment(.leading)
                }
                if let folder {
                    HStack(spacing: 4) {
                        KitIcon("folder.fill", size: 13).foregroundStyle(folder.color.color)
                        Text(folder.name).kitText(.detail, color: Theme.inkThree).lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("In \(folder.name)")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            // Room for the … button, whose dots are in its middle.
            .padding(.trailing, 28)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: isCovered ? nil : Version(edited: note.lastEdited, showsDatabases: library.databases.isLoaded && library.showsDatabases(note), dark: isDark)) {
            guard !isCovered else { return }
            let dark = isDark
            if let image = await Thumbnails.shared.cover(note, in: library.disk, dark: dark, keeps: !library.showsDatabases(note)) { cover = (image, dark) }
        }
    }
}

/// A note as a row of the list.
private struct NoteLine: View {
    let note: Note
    let folder: Folder?
    let library: Library
    /// Nil unless notes are being chosen.
    var isChosen: Bool?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private var when: String {
        if let progress = library.progress(through: note) { return NoteWords.read(progress) }
        let day = NoteWords.day(note.lastEdited)
        return day.prefix(1).uppercased() + day.dropFirst()
    }

    private var home: String { folder?.name ?? "Unsorted" }

    var body: some View {
        HStack(spacing: 12) {
            if let isChosen { KitCheck(isOn: isChosen) }
            NoteIcon(note: note, library: library).foregroundStyle(Theme.ink).frame(minWidth: 22)
            if sizeClass == .compact || textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    name
                    Text("\(home), \(when)").kitText(.detail, color: Theme.inkThree)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                name.frame(maxWidth: .infinity, alignment: .leading)
                Text(home).kitText(.description, color: Theme.inkTwo).lineLimit(1).frame(width: 160, alignment: .leading)
                Text(when).kitText(.description, color: Theme.inkTwo).lineLimit(1).frame(width: 120, alignment: .leading)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 52)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(note.title).font(.kit(.body, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(2) }
}

private struct TrashList: View {
    let library: Library
    @State private var deleting: Deleted?
    @Environment(\.horizontalSizeClass) private var sizeClass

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
                KitEmpty("Nothing deleted", icon: "trash", text: "What you delete stays here until you remove it for good.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(all) { one in row(one) }
                    }
                    .padding(.horizontal, sizeClass == .regular ? 32 : 20)
                    .padding(.bottom, 20)
                }
                .animation(.smooth(duration: 0.35), value: all.count)
            }
        }
        .kitDialog("Delete “\(deleting?.title ?? "")” for good?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { one in
            Button("Delete for good", role: .destructive) { Task { await one.erase() } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It’s removed from every device that shares this library. This can’t be undone.") }
    }

    private func row(_ one: Deleted) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    words(one)
                    Spacer(minLength: 16)
                    buttons(one)
                }
                VStack(alignment: .leading, spacing: 4) {
                    words(one)
                    HStack(spacing: 8) { buttons(one) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            Theme.hairline.frame(height: 1).accessibilityHidden(true)
        }
    }

    private func words(_ one: Deleted) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(one.title).kitText(.body)
            Text(one.home).kitText(.detail, color: Theme.inkThree)
        }
    }

    @ViewBuilder private func buttons(_ one: Deleted) -> some View {
        Button("Restore", action: one.restore).buttonStyle(.kit(.quiet))
        Button(role: .destructive) { deleting = one } label: { Text("Delete").foregroundStyle(Theme.red) }
            .buttonStyle(.kit(.quiet))
    }
}
