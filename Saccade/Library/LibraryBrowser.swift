import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Where the library is open at, and what is being done there. Outlives the library screen, so closing a note comes
/// back to the same folder.
@MainActor @Observable
final class LibraryBrowser {
    var place: Place {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(place), forKey: "place")
            if place != oldValue { kind = nil }
        }
    }
    var sheet: LibrarySheet?
    var renaming: Note?
    /// Show only this kind of note.
    var kind: NoteKind?
    /// Something asked of whichever notes screen is in view, by a shortcut or the palette.
    var request: Request?
    enum Request { case search, select }
    /// An item to open once its database is on screen, and a new database that still needs a name.
    var showingItem: UUID?
    @ObservationIgnored var namingDatabase: UUID?
    /// On iPhone, whether the places or the notes are on screen.
    var column = NavigationSplitViewColumn.detail
    var deleting: Folder?
    /// What the sidebar shows the insides of.
    var unfolded: Set<Place> = []
    /// Whether the sidebar lists the databases, or only says how many there are.
    var showsDatabases = UserDefaults.standard.object(forKey: "showsDatabases") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsDatabases, forKey: "showsDatabases") }
    }
    /// Whether the sidebar is there, beside the library or an open note. Until someone chooses, it's there when there's plenty of room.
    var showsSidebar: Bool {
        get { chosenSidebar ?? (ProcessInfo.processInfo.isMacCatalystApp || width >= 1000) }
        set {
            guard newValue != showsSidebar else { return }
            chosenSidebar = newValue
            UserDefaults.standard.set(newValue, forKey: "showsNotes")
        }
    }
    private var chosenSidebar = UserDefaults.standard.object(forKey: "showsNotes") as? Bool
    /// Of the window.
    var width: CGFloat = 0
    /// Of the sidebar, when it's there.
    var sidebarWidth: CGFloat = 250
    /// What was last picked up. A drop can't read what's in it until it's let go.
    @ObservationIgnored var dragging: LibraryItem?
    let drops = SidebarDrops()
    /// Where the last tap was, for a note to open out of.
    @ObservationIgnored var tapped: CGPoint?

    /// Unfolds whatever an open note is in, so it can be seen among its neighbours.
    func unfold(around note: Note, in tree: FolderTree) {
        let path = note.folder.map(tree.path) ?? []
        unfolded.formUnion(path.isEmpty ? [.unsorted] : path.map { .folder($0.id) })
    }

    /// Asks first if there's anything to lose.
    func delete(_ folder: Folder, from library: Library) {
        let family = library.tree.family(of: folder.id)
        if family.count == 1, library.notes(in: .folder(folder.id)).isEmpty, place != .folder(folder.id) {
            library.deleteFolder(folder.id, keepingNotes: true)
        } else {
            deleting = folder
        }
    }

    init() {
        place = UserDefaults.standard.data(forKey: "place").flatMap { try? JSONDecoder().decode(Place.self, from: $0) } ?? .all
    }
}

enum LibrarySheet: Identifiable, Hashable {
    /// Makes a folder inside `parent`, or edits the one given.
    case folder(Folder?, parent: UUID?)
    case moveNotes(Set<UUID>)
    case moveFolder(Folder)

    var id: Self { self }
}

/// A note or folder being dragged.
enum LibraryItem: Codable, Transferable {
    case note(UUID), folder(UUID)

    static let type = UTType(exportedAs: "com.jackwinterburn.saccade.library-item")

    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: type) }
}

extension Library {
    func drop(_ items: [LibraryItem], into folder: UUID?) -> Bool {
        for item in items {
            switch item {
            case .note(let id): move([id], to: folder)
            case .folder(let id): moveFolder(id, to: folder)
            }
        }
        return !items.isEmpty
    }
}

extension Place {
    @MainActor func title(in library: Library) -> String {
        switch self {
        case .all: "All notes"
        case .graph: "Graph"
        case .favourites: "Favourites"
        case .unsorted: "Unsorted"
        case .trash: "Recently deleted"
        case .folder(let id): library.tree[id]?.name ?? "Folder"
        case .database(let id): library.databases[id]?.title ?? "Database"
        }
    }

    var symbol: String {
        switch self {
        case .all: "doc.text"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .favourites: "star"
        case .unsorted: "tray"
        case .trash: "trash"
        case .folder: "folder.fill"
        case .database: "cylinder.split.1x2"
        }
    }
}
