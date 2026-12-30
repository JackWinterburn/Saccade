import Forme
import SwiftUI
import UniformTypeIdentifiers

@main
struct SaccadeApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    private let app = AppState.shared

    var body: some Scene {
        WindowGroup {
            screen
                .font(.kit(.body))
                .tint(Theme.ink)
        }
    }

    @ViewBuilder private var screen: some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "kitGallery") { KitGallery() } else { root }
        #else
        root
        #endif
    }

    private var root: some View {
        RootView(app: app)
            .onOpenURL { url in if let link = NoteLink(url.absoluteString) { app.actions.follow(link) } else if let link = DatabaseLink(url.absoluteString) { app.actions.follow(link) } else if url.isFileURL { app.actions.receive(url) } }
    }
}

/// The end of the responder chain, where the menu bar's items and their shortcuts arrive.
final class AppDelegate: UIResponder, UIApplicationDelegate {
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .main { MenuBar.build(with: builder) }
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        if command.action == #selector(runFormat(_:)) { FormatMenu.validate(command) } else if command.action == #selector(runAction(_:)) { MenuBar.validate(command) }
    }

    /// What ⌘F looks through when nothing with the keyboard has its own: the document on screen, or the library.
    private var search: AppAction? { [.find, .search].first { ($0 == .find || AppState.shared.open == nil) && AppState.shared.canPerform($0) } }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(find(_:)) ? search != nil : super.canPerformAction(action, withSender: sender)
    }

    override func find(_ sender: Any?) { if let search { AppState.shared.perform(search) } }

    @objc func runFormat(_ sender: UICommand) { FormatMenu.run(sender) }
    @objc func runAction(_ sender: UICommand) { if let action = MenuBar.action(of: sender) { AppState.shared.perform(action) } }
}

/// The note on screen.
@MainActor
enum OpenNote {
    case pages(EditorModel)
    case text(TextNote)

    var note: Note {
        switch self {
        case .pages(let model): model.doc.note
        case .text(let text): text.note
        }
    }

    var id: ObjectIdentifier {
        switch self {
        case .pages(let model): ObjectIdentifier(model)
        case .text(let text): ObjectIdentifier(text)
        }
    }

    /// What the note is written on.
    var paper: Color {
        switch self {
        case .pages(let model): Color(model.doc.note.pages.last?.paperColor ?? .systemBackground)
        case .text: Theme.paper
        }
    }

    /// Waits until there's something to see, but never for long.
    func drawn() async {
        for turn in 0..<18 {
            try? await Task.sleep(for: .milliseconds(16))
            switch self {
            case .pages(let model): if model.isDrawn { return }
            // Laid out the first time round, and on screen the next.
            case .text: if turn > 1 { return }
            }
        }
    }

    /// Takes in changes from other devices from here on.
    func listen() {
        switch self {
        case .pages(let model): model.listen()
        case .text(let text): text.listen()
        }
    }

    func file(like other: Note) {
        switch self {
        case .pages(let model): model.doc.file(like: other)
        case .text(let text): text.file(like: other)
        }
    }

    func rename(_ title: String) {
        switch self {
        case .pages(let model): model.doc.rename(title)
        case .text(let text): text.rename(title)
        }
    }

    /// Goes to the place a link is to.
    func show(_ link: NoteLink) {
        switch self {
        case .pages(let model): model.show(link)
        case .text(let text): text.show(link)
        }
    }

    /// Saves everything.
    func close() async {
        switch self {
        case .pages(let model): await model.close()
        case .text(let text): await text.close()
        }
    }
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    let library = Library()
    let browser = LibraryBrowser()
    let preferences = Preferences()
    @ObservationIgnored private(set) lazy var assistant = Assistant(history: AssistantHistory(.applicationSupportDirectory.appending(path: "Assistant/changes.json"))) { [unowned self] access, name, history in
        LibraryTools(library: library, access: access, by: name, history: history, openDocument: { [weak self] in self?.document }, openNote: { [weak self] in self?.open?.note.id })
    }
    var open: OpenNote?
    var isOpening = false {
        didSet {
            slowTask?.cancel()
            guard isOpening else { return isSlow = false }
            // Most open at once, and a spinner that comes and goes would only flicker.
            slowTask = Task {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { withAnimation { isSlow = open == nil } }
            }
        }
    }
    private(set) var isSlow = false
    @ObservationIgnored private var slowTask: Task<Void, Never>?
    var picksFile = false
    private(set) var showsPalette = false
    var showsSettings = false
    var settingsTab: SettingsTab?
    /// The caret was in a document when the palette opened, so that's where its commands should act.
    private(set) var wasTyping = false
    /// A file that arrived from another app while a note was open.
    var addedTitle: String?
    /// The list of notes would leave the open one no more room than on a phone.
    var fitsSidebar: Bool { browser.width >= 700 }

    /// What's drawn over the library: the open note, and for a moment the one before it.
    private(set) var screens: [Screen] = []
    /// The last note closed, on its way to disk.
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// One note on screen.
    struct Screen: Identifiable {
        let content: OpenNote
        /// Where it opens out of and closes into. Nil when there's another note under it.
        var anchor: UnitPoint?
        var isShown = false
        let id: ObjectIdentifier

        @MainActor init(_ content: OpenNote) { (self.content, id) = (content, content.id) }
    }

    /// Nothing of the library can be seen but its sidebar.
    var isCovered: Bool { open != nil && screens.last?.isShown == true && settled }
    private var settled = false

    /// Puts a note on screen, in place of any that's open already.
    fileprivate func show(_ next: OpenNote) async {
        let last = open
        var screen = Screen(next)
        if last == nil {
            let left = fitsSidebar && browser.showsSidebar ? browser.sidebarWidth : 0
            screen.anchor = browser.tapped.map { UnitPoint(x: max($0.x - left, 0) / max(browser.width - left, 1), y: $0.y / max(height, 1)) } ?? .center
        }
        browser.tapped = nil
        screens.append(screen)
        open = next
        // Built and drawn before it's seen, so it never appears blank and the animation has nothing to wait for.
        await next.drawn()
        isSlow = false
        withAnimation(.smooth(duration: 0.36)) {
            change(next) { $0.isShown = true }
            if next.note.database == nil { browser.unfold(around: next.note, in: library.tree) }
        } completion: { [self] in
            screens.removeAll { $0.id != open?.id && $0.isShown }
            if open?.id == next.id { settled = true }
        }
        await last?.close()
        next.listen()
    }

    /// Back to the library, at once. What was written is saved on the way.
    func close() {
        guard !isOpening, let last = open else { return }
        settled = false
        saving = Task { await last.close() }
        open = nil
        withAnimation(.smooth(duration: 0.3)) { change(last) { $0.isShown = false } } completion: { [self] in screens.removeAll { $0.id == last.id } }
    }

    private func change(_ note: OpenNote, _ edit: (inout Screen) -> Void) { if let index = screens.firstIndex(where: { $0.id == note.id }) { edit(&screens[index]) } }

    /// Waits for what was last written to be on disk, where opening a note reads from.
    fileprivate func saved() async { await saving?.value }

    var height: CGFloat = 0

    private init() {
        library.appIsDark = { [weak self] in self?.window?.traitCollection.userInterfaceStyle == .dark }
        assistant.putAway = { [weak self] in self?.close(); await self?.saved() }
        assistant.update()
    }

    var model: EditorModel? { if case .pages(let model) = open { model } else { nil } }
    var document: TextNote? { if case .text(let text) = open { text } else { nil } }

    /// The tools in use: those of a page, or of a drawing in a document.
    var inkTools: ToolState? { model?.tools ?? document.flatMap { $0.drawings.active == nil ? nil : $0.drawings.tools } }

    /// The document with the caret in it.
    var writing: BlockEditor? { document.flatMap { $0.editor.state.isEditing ? $0.editor : nil } }

    /// Where to go back to from an item's page that was opened from a document.
    @ObservationIgnored fileprivate var cameFrom: UUID?
    /// What can be undone on the screen of each database.
    @ObservationIgnored private var histories: [UUID: StepHistory] = [:]
    func history(of database: UUID) -> StepHistory {
        let history = histories[database] ?? StepHistory()
        histories[database] = history
        return history
    }
    /// The graph as it was left: what's chosen in it, and where it was looked at from.
    @ObservationIgnored private(set) lazy var graph = GraphModel(library: library)
    /// Whether the graph is what's on screen.
    var isOnGraph: Bool { open == nil && browser.place == .graph }

    /// That of the database or graph on screen.
    var history: StepHistory? {
        guard open == nil else { return nil }
        return switch browser.place {
        case .database(let id): history(of: id)
        case .graph: graph.history
        default: nil
        }
    }

    /// The library knows about stars and folders before the open note does.
    var openIsFavourite: Bool { open.map { open in library.notes.first { $0.id == open.note.id }?.favourite ?? open.note.favourite } ?? false }

    // MARK: Commands

    private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

    /// Whatever is over the window has to be dealt with first.
    func canPerform(_ action: AppAction) -> Bool { window?.rootViewController?.presentedViewController == nil && action.isAvailable(in: self) }

    /// Does what a shortcut or the menu bar asks.
    func perform(_ action: AppAction) {
        guard canPerform(action) else { return }
        if action != .palette, action != .search || open == nil { closePalette() }
        action.run(in: self)
    }

    func togglePalette() {
        guard !showsPalette else { return closePalette() }
        wasTyping = writing != nil
        model?.hold()
        showsPalette = true
    }

    func closePalette() {
        guard showsPalette else { return }
        showsPalette = false
        returnFocus()
    }

    func showSettings(_ tab: SettingsTab? = nil) {
        wasTyping = writing != nil
        model?.hold()
        settingsTab = tab
        showsSettings = true
    }

    func settingsClosed() {
        model?.settingsChanged()
        returnFocus()
    }

    /// Gives the keyboard back to the note, and carries on reading if that's what was going on.
    private func returnFocus() {
        if let model {
            model.canvas?.becomeFirstResponder()
            model.release()
        } else if wasTyping {
            document?.editor.focus()
        }
    }

    /// How far an open note is from where it belongs, while the sidebar comes and goes beside it.
    private(set) var slide: CGFloat = 0
    /// Whether an open note makes room for the sidebar. A moment behind the sidebar itself.
    var makesRoom: Bool { hadRoom ?? browser.showsSidebar }
    private var hadRoom: Bool?
    private static let slideSpring = Spring(duration: 0.3)
    /// Where the last slide began, and when.
    @ObservationIgnored private var slideStart: (from: CGFloat, at: Date) = (0, .distantPast)

    func toggleSidebar() { withAnimation { showSidebar(!browser.showsSidebar) } }

    /// Beside the library or an open note. The system's own button and swipe end up here too.
    ///
    /// The note takes its new width at once and slides there from where its edge was, or its words would wrap afresh all the way.
    /// It waits for the system to have started moving the sidebar: anything changed in the middle of that is animated twice over,
    /// and a second change stops the app.
    func showSidebar(_ shows: Bool) {
        guard shows != browser.showsSidebar else { return }
        if open != nil, fitsSidebar {
            hadRoom = makesRoom
            Task {
                let width = browser.sidebarWidth, moved = makesRoom != browser.showsSidebar
                hadRoom = nil
                guard moved else { return }
                // It may still be on its way from the last time.
                let left = slideStart.from * (1 - Self.slideSpring.value(target: 1, time: min(-slideStart.at.timeIntervalSinceNow, 2)))
                let from = left + (makesRoom ? -width : width)
                slide = from
                slideStart = (from, .now)
                withAnimation(.spring(Self.slideSpring)) { slide = 0 }
            }
        }
        browser.showsSidebar = shows
    }

    var actions: LibraryActions { LibraryActions(app: self) }

    /// Where new notes go: beside the open note, or else in the folder on screen, or Unsorted.
    var currentFolder: UUID? {
        if let open { return library.tree[open.note.folder]?.id }
        if case .folder(let id) = browser.place { return library.tree[id]?.id }
        return nil
    }
}

/// Everything that creates or opens a note, shared by the library, the menu bar and files opened from elsewhere.
@MainActor
struct LibraryActions {
    let app: AppState

    func newNotebook() { run { try await app.library.createNotebook(in: app.currentFolder) } }
    func newDocument() { run { try await app.library.createDocument(in: app.currentFolder) } }
    func newWhiteboard() { run { try await app.library.createWhiteboard(in: app.currentFolder) } }
    func newDocument(titled title: String) { run { try await app.library.createDocument(titled: title, in: app.currentFolder) } }
    func newFolder() { app.browser.sheet = .folder(nil, parent: app.currentFolder) }
    func importFile() { app.picksFile = true }
    func importFile(_ url: URL, into folder: UUID?) { run { try await app.library.importFile(url, in: folder) } }
    /// Files sent from other apps go to Unsorted, because the folder on screen then is only there by chance.
    func receive(_ url: URL) {
        guard app.open != nil else { return importFile(url, into: nil) }
        // Another note is open: add this one to the library without taking the page away.
        Task {
            do { app.addedTitle = try await app.library.importFile(url).title } catch { app.library.errorMessage = error.localizedDescription }
        }
    }
    func open(_ note: Note) { run { note } }

    func newDatabase() {
        let id = UUID()
        app.library.databases.create("", id: id)
        app.browser.namingDatabase = id
        go(to: .database(id))
    }

    /// Asked about first by whoever calls this, if there's anything to lose. It can be put back either way.
    func delete(database id: UUID) {
        app.library.databases.change(id, "Delete Database") { $0.setDeleted(true) }
        if app.browser.place == .database(id) { app.browser.place = .all }
    }

    func follow(_ link: DatabaseLink) {
        let library = app.library
        Task {
            // The app may have been started by the link.
            for _ in 0..<50 where !library.databases.isLoaded { try? await Task.sleep(for: .milliseconds(100)) }
            guard library.databases[link.database]?.isDeleted == false else { return library.errorMessage = LibraryError.missingDatabase.localizedDescription }
            if let item = link.item { show(item, in: link.database) } else { go(to: .database(link.database)) }
        }
    }

    /// Shows an item in its database.
    func show(_ item: UUID, in database: UUID) {
        app.browser.showingItem = item
        go(to: .database(database))
    }

    /// Opens the page of a database's item. There's nothing on disk until something is written on it.
    func open(_ item: DatabaseItem, of database: UUID) {
        let from = app.open?.note
        run(from: from?.database == nil ? from?.id : app.cameFrom) {
            var page = app.library.page(of: item.id) ?? Note(id: item.id, title: item.title, kind: .document, pages: [])
            (page.title, page.database, page.deletedAt) = (item.title, database, nil)
            return page
        }
    }

    /// Shows a place in the library, closing any note over it.
    func go(to place: Place) {
        app.browser.place = place
        app.browser.column = .detail
        if app.open != nil { app.close() }
    }

    /// Shows a note among those it's linked to.
    func showInGraph(_ id: UUID) {
        app.graph.show(id)
        go(to: .graph)
    }

    /// The library has a search box. Over a note, the palette does the same.
    func search() {
        if app.open != nil {
            if !app.showsPalette { app.togglePalette() }
            return
        }
        // These have no search box of their own.
        if app.browser.place == .trash || app.browser.place == .graph { app.browser.place = .all }
        app.browser.column = .detail
        app.browser.request = .search
    }

    func toggleFavourite(_ id: UUID) {
        app.library.toggleFavourite(id)
        refile([id])
    }

    /// Puts the open note in Recently deleted, once what was written in it is saved.
    func deleteOpen() {
        guard let id = app.open?.note.id, !app.isOpening else { return }
        if let database = app.open?.note.database {
            close()
            app.library.databases.change(database, "Delete Item") { $0.delete([id]) }
            return
        }
        close()
        Task {
            await app.saved()
            app.library.trash(id)
        }
    }

    /// An open note has a copy of its own, which has to hear about being moved or starred.
    func refile(_ ids: Set<UUID>) {
        guard let open = app.open, ids.contains(open.note.id), let note = app.library.notes.first(where: { $0.id == open.note.id }) else { return }
        open.file(like: note)
        app.browser.unfold(around: note, in: app.library.tree)
    }

    func canDrop(_ item: LibraryItem, on target: DropTarget) -> Bool {
        // The open note can be moved, but not deleted from under someone.
        if case .note(let id) = item, id == app.open?.note.id, target == .place(.trash) { return false }
        return app.library.canDrop(item, on: target)
    }

    /// Moves something dropped in the sidebar.
    func drop(_ item: LibraryItem, on target: DropTarget) {
        let library = app.library
        switch (item, target) {
        case (.note(let id), .place(.favourites)): library.toggleFavourite(id)
        case (.note(let id), .place(.trash)): library.trash(id)
        case (.folder(let id), .place(.trash)): if let folder = library.tree[id] { app.browser.delete(folder, from: library) }
        case (_, .place(.folder(let id))): _ = library.drop([item], into: id)
        default: _ = library.drop([item], into: nil)
        }
        if case .note(let id) = item { refile([id]) }
    }

    func follow(_ link: NoteLink) {
        let library = app.library
        run(to: link) {
            // The app may have been started by the link.
            for _ in 0..<50 where !library.loaded { try await Task.sleep(for: .milliseconds(100)) }
            guard let note = library.notes.first(where: { $0.id == link.note }) else { throw LibraryError.missingNote }
            guard note.deletedAt == nil else { throw LibraryError.trashedNote(note.title) }
            return note
        }
    }

    func openGuide() {
        guard let url = Bundle.main.url(forResource: "Reading with Saccade", withExtension: "pdf") else { return }
        importFile(url, into: nil)
    }

    /// Back to the library, or from an item's page to the document it was opened from.
    func close() {
        if app.open?.note.database != nil, let from = app.cameFrom, let note = app.library.active.first(where: { $0.id == from }) { open(note) } else { app.close() }
    }

    /// Opens a note, in place of any that's open already.
    private func run(to link: NoteLink? = nil, from: UUID? = nil, _ make: @escaping () async throws -> Note) {
        guard !app.isOpening else { return }
        app.isOpening = true
        Task {
            do {
                await app.saved()
                let note = try await make()
                if note.id != app.open?.note.id {
                    let next: OpenNote = note.kind.isText ? .text(try await TextNote.open(note, in: app.library))
                        : .pages(EditorModel(doc: try await NoteDocument.open(note, in: app.library), library: app.library))
                    app.cameFrom = from
                    await app.show(next)
                }
                if let link { app.open?.show(link) }
            } catch {
                app.library.errorMessage = error.localizedDescription
            }
            app.isOpening = false
        }
    }
}

private struct RootView: View {
    @Bindable var app: AppState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.colorScheme) private var colorScheme

    private var canShowSidebar: Bool { app.fitsSidebar && sizeClass == .regular }
    /// Room for the sidebar, at the side of an open note.
    private var inset: CGFloat { canShowSidebar && app.makesRoom ? app.browser.sidebarWidth : 0 }

    var body: some View {
        ZStack {
            // Always here, so a note can come and go without anything under it moving.
            LibraryView(library: app.library, browser: app.browser, actions: app.actions, open: app.open?.note, isCovered: app.isCovered)
            ForEach(app.screens) { screen in
                ZStack {
                    // Fills the edges while the note is still growing towards them.
                    screen.content.paper.padding(.trailing, app.slide).ignoresSafeArea().environment(\.colorScheme, screen.content.note.kind.isText ? documentScheme : colorScheme)
                    editor(screen.content)
                        // Ignored by layout, or the note would keep clear of the screen's edges until it stopped, then jump out to them.
                        .modifier(Growth(scale: screen.isShown || screen.anchor == nil || reducesMotion ? 1 : 0.94, anchor: screen.anchor ?? .center).ignoredByLayout())
                }
                    // Quicker than it grows, so the words of one screen aren't read through those of the other.
                    .animation(.easeOut(duration: 0.18)) { $0.opacity(screen.isShown ? 1 : 0) }
                    .allowsHitTesting(screen.id == app.open?.id)
                    .accessibilityHidden(screen.id != app.open?.id)
            }
            #if targetEnvironment(macCatalyst)
            // Lets go of the edge, where the sidebar is dragged wider or narrower.
            .contentShape(.interaction, Rectangle().offset(x: inset > 0 ? 8 : 0))
            #else
            // The note covers the system's own. Just outside the note, so with no sidebar it's out of the window.
            .overlay(alignment: .leading) { if canShowSidebar { SidebarEdge().offset(x: -1) } }
            #endif
            .environment(\.noteSlide, app.slide)
            .offset(x: app.slide)
            .padding(.leading, inset)
            .animation(nil, value: inset)
            .environment(\.notesSidebar, canShowSidebar ? Binding { app.browser.showsSidebar } set: { _ in app.toggleSidebar() } : nil)
            .accessibilityHidden(app.showsPalette)
            if app.showsPalette { CommandPalette(app: app).transition(.opacity) }
            if app.isSlow { opening.transition(.opacity) }
        }
        .background(ScrollHandover(isSettled: app.open == nil ? app.screens.isEmpty : app.isCovered))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { (app.browser.width, app.height) = ($0.width, $0.height) }
        .background(WindowTheme(theme: app.preferences.theme))
        .animation(.easeOut(duration: 0.12), value: app.showsPalette)
        // Something chosen from a note's menu in the palette.
        .onChange(of: app.browser.sheet) { _, sheet in if sheet != nil { app.closePalette() } }
        .onChange(of: app.browser.renaming) { _, note in if note != nil { app.closePalette() } }
        .sheet(isPresented: $app.showsSettings, onDismiss: app.settingsClosed) { SettingsView(app: app) }
        .fileImporter(isPresented: $app.picksFile, allowedContentTypes: [.pdf] + MarkdownImport.types) { result in
            if case .success(let url) = result { app.actions.importFile(url, into: app.currentFolder) }
        }
        .libraryErrors(app.library, shown: !app.showsSettings)
        .kitDialog("Added to your library", isPresented: Binding { app.addedTitle != nil } set: { if !$0 { app.addedTitle = nil } }) {
            Button("OK") {}
        } message: { Text("“\(app.addedTitle ?? "")” is in Unsorted, ready when you close this note.") }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // On Mac the window is often inactive but still in view, so only a true background stops the watch.
            if phase == .background { app.library.stopWatching() } else { app.library.startWatching() }
        }
    }

    /// A note that's taking its time.
    private var opening: some View {
        HStack(spacing: 12) {
            KitBusy()
            Text("Opening").kitText(.body)
        }
        .foregroundStyle(Theme.ink)
        .padding(24)
        .kitFloating(radius: 16)
    }

    private var documentScheme: ColorScheme { app.preferences.documentTheme.isDark(appIsDark: colorScheme == .dark) ? .dark : .light }

    @ViewBuilder private func editor(_ open: OpenNote) -> some View {
        switch open {
        case .pages(let model): EditorView(model: model, onClose: app.actions.close)
        case .text(let note): TextNoteView(note: note, onClose: app.actions.close).environment(\.colorScheme, documentScheme)
        }
    }
}

/// The line where the sidebar ends.
struct SidebarEdge: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1).ignoresSafeArea(edges: .vertical).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct Growth: GeometryEffect {
    var scale: CGFloat
    let anchor: UnitPoint
    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = size.width * anchor.x, y = size.height * anchor.y
        return ProjectionTransform(CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale).translatedBy(x: -x, y: -y))
    }
}

extension View {
    /// Alerts can't appear from behind a sheet, so a sheet that can cause errors shows them itself.
    func libraryErrors(_ library: Library, shown: Bool = true) -> some View {
        kitDialog("Something went wrong", isPresented: Binding { shown && library.errorMessage != nil } set: { if !$0 { library.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(library.errorMessage ?? "") }
    }
}
