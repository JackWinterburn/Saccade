import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Where the library is open at, and what is being done there. Outlives the library screen, so closing a note comes
/// back to the same folder.
@MainActor @Observable
final class LibraryBrowser {
    var place: Place {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(place), forKey: "place") }
    }
    var sheet: LibrarySheet?
    var renaming: Note?
    var deleting: Folder?
    var columns = NavigationSplitViewVisibility.automatic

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

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.jackwinterburn.saccade.library-item"))
    }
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
        case .favourites: "Favourites"
        case .unsorted: "Unsorted"
        case .trash: "Recently deleted"
        case .folder(let id): library.tree[id]?.name ?? "Folder"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .favourites: "star"
        case .unsorted: "tray"
        case .trash: "trash"
        case .folder: "folder.fill"
        }
    }
}

extension FolderColor {
    var color: Color {
        switch self {
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .gray: .gray
        }
    }
}
