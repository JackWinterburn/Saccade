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
    @FocusState private var isNaming: Bool

    init(id: UUID, library: Library, browser: LibraryBrowser) {
        (self.id, self.library, self.browser) = (id, library, browser)
        _place = State(initialValue: DatabasePlace(id, in: library))
    }

    var body: some View {
        Group {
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
                .toolbar { toolbar(database) }
            } else if library.databases.isLoaded {
                ContentUnavailableView("This database isn’t here", systemImage: "tablecells", description: Text("It may have been deleted, or still be on its way from another device."))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete “\(library.databases[id]?.title ?? "")”?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { AppState.shared.actions.delete(database: id) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(warning) }
    }

    private var warning: String {
        let notes = library.showing(database: id)
        return (notes.isEmpty ? "" : "It’s in \(notes.count == 1 ? "“\(notes[0].title)”" : "\(notes.count) documents"), which will show that it has been deleted. ") + "It goes to Recently deleted, where it can be put back."
    }

    // MARK: Heading

    private func heading(_ database: Database) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Name", text: $name, prompt: Text(Database.untitled))
                .font(.title.weight(.bold))
                .textFieldStyle(.plain)
                .focused($isNaming)
                .submitLabel(.done)
                .onSubmit(rename)
                .onChange(of: isNaming) { _, isNaming in if !isNaming { rename() } }
                .onChange(of: database.name.value) { _, new in if !isNaming { name = new } }
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                LayoutPicker(place: place)
                Spacer()
                FilterButton(place: place)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if new.isEmpty { name = library.databases[id]?.name.value ?? "" } else { place.change("Rename Database") { $0.rename(new) } }
    }

    @ToolbarContentBuilder private func toolbar(_ database: Database) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            // Made anew when that changes, as a button in the Mac's bar stays grey otherwise.
            let history = AppState.shared.history(of: id)
            ActionButton(.undo).id("undo \(history.canUndo)")
            ActionButton(.redo).id("redo \(history.canRedo)")
            Menu("More", systemImage: "ellipsis") {
                Button("Fields…", systemImage: "slider.horizontal.3") { place.sheet = .fields }
                let notes = library.showing(database: id)
                if !notes.isEmpty {
                    Menu("In \(notes.count == 1 ? "1 document" : "\(notes.count) documents")", systemImage: "doc.text") { ForEach(notes) { note in Button(note.title) { AppState.shared.actions.open(note) } } }
                }
                Divider()
                Button("Delete database", systemImage: "trash", role: .destructive) { deleting = true }
                Divider()
                ActionButton(.palette, "Commands")
                ActionButton(.settings)
            }
        }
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
