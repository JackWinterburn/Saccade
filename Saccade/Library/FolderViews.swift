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
            // Over the top, as what takes a drop has a fill of its own.
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 12).fill(Theme.selected.opacity(0.5))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink, lineWidth: 2))
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: LibraryItem.self) { items, _ in library.drop(items, into: folder) } isTargeted: { targeted = $0 }
    }
}

/// What can be done to a folder, wherever it appears.
struct FolderMenu: View {
    let folder: Folder
    let library: Library
    let browser: LibraryBrowser

    var body: some View {
        Button("Name and colour", kit: "pencil") { browser.sheet = .folder(folder, parent: folder.parent) }
        Button("New folder inside", kit: "folder.badge.plus") { browser.sheet = .folder(nil, parent: folder.id) }
        Button("Move to…", kit: "folder") { browser.sheet = .moveFolder(folder) }
        Divider()
        Button("Delete folder", kit: "trash", role: .destructive) { browser.delete(folder, from: library) }
    }
}

struct FolderTile: View {
    let folder: Folder
    let library: Library
    /// With the … button over it, the count makes way.
    var hidesCount = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private var detail: String {
        let notes = library.notes(in: .folder(folder.id)).count, folders = library.tree.children(of: folder.id).count
        let parts = [folders == 0 ? nil : folders == 1 ? "1 folder" : "\(folders) folders",
                     notes == 0 && folders > 0 ? nil : notes == 1 ? "1 note" : "\(notes) notes"]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        // Where it's narrow the count goes under the name.
        let isStacked = sizeClass == .compact || textSize.isAccessibilitySize
        HStack(spacing: 12) {
            KitIcon("folder.fill", size: 22).foregroundStyle(folder.color.color)
            VStack(alignment: .leading, spacing: 0) {
                Text(folder.name).kitText(.body).multilineTextAlignment(.leading).lineLimit(2)
                if isStacked { count }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isStacked { count.opacity(hidesCount ? 0 : 1) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56)
        .kitCard(radius: 12)
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.name), \(detail)")
    }

    private var count: some View {
        Text("\(library.notes(in: .folder(folder.id)).count)").kitText(.description, color: Theme.inkThree).monospacedDigit()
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

    private var footer: LocalizedStringKey? {
        guard folder == nil, let parent = library.tree[parent] else { return nil }
        return "Inside “\(parent.name)”."
    }

    var body: some View {
        KitSheet(folder == nil ? "New folder" : "Edit folder", cancel: { dismiss() },
                 done: (title: folder == nil ? "Create" : "Save", isEnabled: !trimmed.isEmpty, action: { save() })) {
            KitForm {
                KitSection(footer: footer) {
                    HStack(alignment: .bottom, spacing: 14) {
                        KitIcon("folder.fill", size: 32).foregroundStyle(color.color).padding(.bottom, 6)
                        KitField("Folder name", text: $name)
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit { save() }
                    }
                }
                KitSection("Colour") {
                    KitColorDots(selection: Binding<FolderColor?> { color } set: { if let new = $0 { color = new } },
                                 options: FolderColor.allCases, color: { $0.color }, name: { $0.rawValue.capitalized })
                        .frame(maxWidth: .infinity)
                }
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
    var onMove: () -> Void = {}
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
        KitSheet(title, cancel: { dismiss() }) {
            ScrollView {
                VStack(spacing: 0) {
                    switch moving {
                    case .notes: target(nil, "Unsorted", symbol: "tray", color: Theme.ink, depth: 0)
                    case .folder: target(nil, "Top level", symbol: "square.grid.2x2", color: Theme.ink, depth: 0)
                    }
                    ForEach(library.tree.rows()) { row in
                        target(row.id, row.folder.name, symbol: "folder.fill", color: row.folder.color.color, depth: row.depth)
                    }
                    Button { creating = true } label: {
                        HStack(spacing: 12) {
                            KitIcon("folder.badge.plus")
                            Text("New folder").kitText(.body)
                        }
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(KitBareStyle(radius: 10))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .sheet(isPresented: $creating) {
            FolderEditor(library: library, folder: nil, parent: nil) { move(to: $0.id) }
        }
    }

    private func target(_ id: UUID?, _ name: String, symbol: String, color: Color, depth: Int) -> some View {
        let isHere = current == .some(id), allowed = isAllowed(id)
        return VStack(spacing: 0) {
            Button { move(to: id) } label: {
                HStack(spacing: 12) {
                    KitIcon(symbol).foregroundStyle(color)
                    Text(name).kitText(.body).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    if isHere {
                        KitIcon("checkmark").foregroundStyle(Theme.ink).accessibilityElement().accessibilityLabel("It’s here now")
                    }
                }
                .padding(.leading, CGFloat(depth) * 22)
                .padding(.vertical, 6)
                .frame(minHeight: 52)
                .contentShape(.rect)
                .opacity(allowed ? 1 : 0.45)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            .disabled(isHere || !allowed)
            Theme.hairline.frame(height: 1).accessibilityHidden(true)
        }
    }

    private func move(to target: UUID?) {
        switch moving {
        case .notes(let ids): library.move(ids, to: target)
        case .folder(let folder): library.moveFolder(folder.id, to: target)
        }
        onMove()
        dismiss()
    }
}
