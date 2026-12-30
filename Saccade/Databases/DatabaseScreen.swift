import Observation
import SwiftUI

/// What can be undone somewhere that has no document to keep it.
@MainActor @Observable
final class StepHistory {
    private struct Step { let undo: () -> Void, redo: () -> Void }
    private var done: [Step] = []
    private var undone: [Step] = []

    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    func record(undo: @escaping () -> Void, redo: @escaping () -> Void) {
        done = done.suffix(99) + [Step(undo: undo, redo: redo)]
        undone = []
    }

    func undo() {
        guard let step = done.popLast() else { return }
        step.undo()
        undone.append(step)
    }

    func redo() {
        guard let step = undone.popLast() else { return }
        step.redo()
        done.append(step)
    }
}

/// A database on a screen of its own.
struct DatabaseScreen: View {
    let id: UUID
    let library: Library
    let browser: LibraryBrowser
    @State private var place: DatabasePlace
    @State private var name = ""
    @State private var deleting = false
    @State private var adding = false
    @FocusState private var isNaming: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    init(id: UUID, library: Library, browser: LibraryBrowser) {
        (self.id, self.library, self.browser) = (id, library, browser)
        _place = State(initialValue: DatabasePlace(id, in: library))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
            .navigationTitle("")
            .kitHidesBar()
            .kitDialog("Delete “\(library.databases[id]?.title ?? "")”?", isPresented: $deleting) {
                Button("Delete", role: .destructive) { AppState.shared.actions.delete(database: id) }
                Button("Cancel", role: .cancel) {}
            } message: { Text(warning) }
    }

    @ViewBuilder private var content: some View {
        if let database = library.databases[id], !database.isDeleted {
            VStack(alignment: .leading, spacing: 0) {
                heading(database)
                AssistantNotice(AppState.shared.assistant, of: id).padding(.horizontal, 20).padding(.bottom, 8)
                DatabaseContents(place: place).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { place.width = $0 }
            .modifier(DatabaseSheets(place: place))
            .onAppear(perform: appear)
            .onChange(of: database.view) { follow() }
            .onChange(of: browser.showingItem) { showItem() }
        } else {
            VStack(spacing: 0) {
                wayBack.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8)
                missing.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var missing: some View {
        if library.databases.isLoaded {
            KitEmpty("This database isn’t here", icon: "cylinder.split.1x2", text: "It may have been deleted, or still be on its way from another device.")
        } else {
            KitBusy().foregroundStyle(Theme.ink)
        }
    }

    /// To the sidebar, which has no button of the system's with the bar hidden.
    @ViewBuilder private var wayBack: some View {
        if sizeClass == .compact {
            KitIconButton("Back", "chevron.left") { browser.column = .sidebar }
        } else if !browser.showsSidebar {
            KitIconButton("Show sidebar", "sidebar.left") { AppState.shared.toggleSidebar() }
        }
    }

    private var warning: String {
        let notes = library.showing(database: id)
        return (notes.isEmpty ? "" : "It’s in \(notes.count == 1 ? "“\(notes[0].title)”" : "\(notes.count) documents"), which will show that it has been deleted. ") + "It goes to Recently deleted, where it can be put back."
    }

    // MARK: Heading

    /// The buttons sit beside the name where there's room, and wrap underneath where there isn't. The layouts change and the
    /// views don't, so the name keeps the keyboard when the screen is resized.
    private func heading(_ database: Database) -> some View {
        let isWide = place.width >= 900 && !textSize.isAccessibilitySize
        let outer = isWide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        let inner = isWide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(FlowRow(spacing: 8))
        return outer {
            HStack(spacing: 4) {
                wayBack
                nameField(database)
            }
            inner { buttons(database) }.fixedSize(horizontal: isWide, vertical: false)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private func nameField(_ database: Database) -> some View {
        TextField("Name", text: $name, prompt: Text(Database.untitled).foregroundStyle(Theme.inkThree))
            .font(.kit(.screen))
            .foregroundStyle(Theme.ink)
            .textFieldStyle(.plain)
            .focused($isNaming)
            .submitLabel(.done)
            .onSubmit(rename)
            .onChange(of: isNaming) { _, isNaming in if !isNaming { rename() } }
            .onChange(of: database.name.value) { _, new in if !isNaming { name = new } }
            .frame(minHeight: 44)
            .overlay { if isNaming { KitRing(radius: 8) } }
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func buttons(_ database: Database) -> some View {
        LayoutPicker(place: place)
        FilterButton(place: place, part: .filters)
        FilterButton(place: place, part: .order)
        Button { adding = true } label: {
            HStack(spacing: 8) {
                KitIcon("plus")
                Text("Add")
            }
        }
        .buttonStyle(.kit(.main))
        .accessibilityLabel("Add an item")
        .popover(isPresented: $adding) { AddPopover(place: place, database: database) { adding = false } }
        // Together, so that they wrap as one and take less room.
        HStack(spacing: 0) {
            historyButton(.undo, "Undo", keys: "⌘Z")
            historyButton(.redo, "Redo", keys: "⇧⌘Z")
            more
        }
    }

    private func historyButton(_ action: AppAction, _ title: LocalizedStringKey, keys: String) -> some View {
        let app = AppState.shared
        return KitIconButton(title, action.symbol(in: app), shortcut: keys) { action.run(in: app) }
            .disabled(!action.isAvailable(in: app))
    }

    private var more: some View {
        KitMenu {
            Button("Fields…", kit: "slider.horizontal.3") { place.sheet = .fields }
            let notes = library.showing(database: id)
            if !notes.isEmpty {
                let title: LocalizedStringKey = notes.count == 1 ? "In 1 document" : "In \(notes.count) documents"
                KitSubmenu(title, icon: "doc.text") { ForEach(notes) { note in Button(note.title) { AppState.shared.actions.open(note) } } }
            }
            Divider()
            Button("Delete database", kit: "trash", role: .destructive) { deleting = true }
            Divider()
            ActionButton(.palette, "Commands")
            ActionButton(.settings)
        } label: {
            KitIconFace(icon: "ellipsis")
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel("More")
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if new.isEmpty { name = library.databases[id]?.name.value ?? "" } else { place.change("Rename Database") { $0.rename(new) } }
    }

    // MARK: Setting up

    private func appear() {
        guard let database = library.databases[id] else { return }
        name = database.name.value
        follow()
        let databases = library.databases, id = id, history = AppState.shared.history(of: id)
        place.keep = { view in databases.change(id, "Change View") { $0.setView(view) } }
        place.recordUndo = { _, undo, redo in history.record(undo: undo, redo: redo) }
        if browser.namingDatabase == id {
            browser.namingDatabase = nil
            name = ""
            DispatchQueue.main.async { isNaming = true }
        }
        showItem()
    }

    /// Another device may show it another way now.
    private func follow() {
        guard let view = library.databases[id]?.view, view.at != .distantPast, view.value != place.chosen else { return }
        place.chosen = view.value
    }

    private func showItem() {
        guard let item = browser.showingItem, library.databases.item(item, in: id) != nil else { return }
        browser.showingItem = nil
        place.sheet = .item(item)
    }
}
