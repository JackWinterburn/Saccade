import SwiftUI

extension View {
    /// Lets notes and folders be dropped here to move them.
    func libraryDrop(_ library: Library, into folder: UUID?) -> some View { modifier(LibraryDrop(library: library, folder: folder)) }
}

private struct LibraryDrop: ViewModifier {
    let library: Library
    let folder: UUID?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .background { if targeted { RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.2)) } }
            .dropDestination(for: LibraryItem.self) { items, _ in library.drop(items, into: folder) } isTargeted: { targeted = $0 }
    }
}

/// What can be done to a folder, wherever it appears.
struct FolderMenu: View {
    let folder: Folder
    let library: Library
    let browser: LibraryBrowser

    var body: some View {
        Button("New folder inside", systemImage: "folder.badge.plus") { browser.sheet = .folder(nil, parent: folder.id) }
        Button("Name and colour", systemImage: "pencil") { browser.sheet = .folder(folder, parent: folder.parent) }
        Button("Move to…", systemImage: "folder") { browser.sheet = .moveFolder(folder) }
        Divider()
        Button("Delete folder", systemImage: "trash", role: .destructive) {
            // Nothing to lose, nothing to ask.
            let family = library.tree.family(of: folder.id)
            if family.count == 1, library.notes(in: .folder(folder.id)).isEmpty, browser.place != .folder(folder.id) {
                library.deleteFolder(folder.id, keepingNotes: true)
            } else {
                browser.deleting = folder
            }
        }
    }
}

struct FolderTile: View {
    let folder: Folder
    let library: Library

    private var detail: String {
        let notes = library.notes(in: .folder(folder.id)).count, folders = library.tree.children(of: folder.id).count
        let parts = [folders == 0 ? nil : folders == 1 ? "1 folder" : "\(folders) folders",
                     notes == 0 && folders > 0 ? nil : notes == 1 ? "1 note" : "\(notes) notes"]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title2).foregroundStyle(folder.color.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(Theme.quiet).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
        .background(Theme.surface, in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Names and colours a folder, new or old.
struct FolderEditor: View {
    let library: Library
    let folder: Folder?
    let parent: UUID?
    var onCreate: (Folder) -> Void = { _ in }
    @State private var name: String
    @State private var color: FolderColor
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(library: Library, folder: Folder?, parent: UUID?, onCreate: @escaping (Folder) -> Void = { _ in }) {
        self.library = library
        self.folder = folder
        self.parent = parent
        self.onCreate = onCreate
        _name = State(initialValue: folder?.name ?? "")
        // A folder inside another starts out matching it.
        _color = State(initialValue: folder?.color ?? library.tree[parent]?.color ?? .blue)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(color.color).accessibilityHidden(true)
                        TextField("Folder name", text: $name)
                            .font(.title3)
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(save)
                    }
                    .padding(.vertical, 6)
                } footer: {
                    if folder == nil, let parent = library.tree[parent] { Text("Inside “\(parent.name)”.") }
                }
                Section("Colour") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                        ForEach(FolderColor.allCases, id: \.self) { option in
                            Button { color = option } label: {
                                Circle().fill(option.color)
                                    .frame(width: 30, height: 30)
                                    .padding(4)
                                    .overlay(Circle().strokeBorder(option == color ? Theme.ink : .clear, lineWidth: 2))
                                    .frame(width: 44, height: 44)
                                    .contentShape(.circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.rawValue.capitalized)
                            .accessibilityAddTraits(option == color ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(folder == nil ? "New folder" : "Edit folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(folder == nil ? "Create" : "Save", action: save).disabled(trimmed.isEmpty) }
            }
        }
        .onAppear { focused = folder == nil }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        if let folder {
            library.changeFolder(folder.id) { $0.name = trimmed; $0.color = color }
        } else {
            onCreate(library.createFolder(trimmed, color: color, in: parent))
        }
        dismiss()
    }
}

/// Picks a folder to move something into.
struct MoveSheet: View {
    enum Moving { case notes(Set<UUID>), folder(Folder) }

    let library: Library
    let moving: Moving
    @State private var creating = false
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch moving {
        case .notes(let ids): ids.count == 1 ? "Move note" : "Move \(ids.count) notes"
        case .folder(let folder): "Move “\(folder.name)”"
        }
    }

    /// Where everything being moved is now, if that's one place.
    private var current: UUID?? {
        switch moving {
        case .notes(let ids):
            let homes = Set(library.active.filter { ids.contains($0.id) }.map { library.tree[$0.folder]?.id })
            return homes.count == 1 ? homes.first : nil
        case .folder(let folder): return .some(library.tree.path(to: folder.id).dropLast().last?.id)
        }
    }

    private func isAllowed(_ target: UUID?) -> Bool {
        if case .folder(let folder) = moving { library.canMove(folder: folder.id, to: target) } else { true }
    }

    var body: some View {
        NavigationStack {
            List {
                switch moving {
                case .notes: target(nil, "Unsorted", symbol: "tray", color: Theme.accent, depth: 0)
                case .folder: target(nil, "Top level", symbol: "square.grid.2x2", color: Theme.accent, depth: 0)
                }
                ForEach(library.tree.rows()) { row in
                    target(row.id, row.folder.name, symbol: "folder.fill", color: row.folder.color.color, depth: row.depth)
                }
                Button("New folder", systemImage: "folder.badge.plus") { creating = true }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $creating) {
                FolderEditor(library: library, folder: nil, parent: nil) { move(to: $0.id) }
            }
        }
    }

    private func target(_ id: UUID?, _ name: String, symbol: String, color: Color, depth: Int) -> some View {
        let isHere = current == .some(id), allowed = isAllowed(id)
        return Button { move(to: id) } label: {
            HStack {
                Label { Text(name).foregroundStyle(Theme.ink) } icon: { Image(systemName: symbol).foregroundStyle(color) }
                Spacer()
                if isHere { Image(systemName: "checkmark").foregroundStyle(Theme.accent).accessibilityLabel("It’s here now") }
            }
            .padding(.leading, CGFloat(depth) * 22)
            .opacity(allowed ? 1 : 0.35)
        }
        .disabled(isHere || !allowed)
    }

    private func move(to target: UUID?) {
        switch moving {
        case .notes(let ids): library.move(ids, to: target)
        case .folder(let folder): library.moveFolder(folder.id, to: target)
        }
        dismiss()
    }
}
