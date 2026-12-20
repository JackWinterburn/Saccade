import CoreGraphics
import Foundation

// MARK: - Note

enum NoteKind: String, Codable, CaseIterable, Sendable {
    case notebook, whiteboard, pdf
}

enum Paper: String, Codable, CaseIterable, Sendable {
    case plain, ruled, grid, dots

    var label: String { rawValue.capitalized }
}

/// One sheet in a note. A PDF-backed sheet points at a page of `source.pdf`; every other sheet is paper,
/// so blank note pages can sit between the pages of a PDF.
struct Page: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var width: CGFloat
    var height: CGFloat
    var paper: Paper = .plain
    var pdfIndex: Int?

    var size: CGSize { CGSize(width: width, height: height) }

    static let a4 = CGSize(width: 595, height: 842)
    static let board = CGSize(width: 10_000, height: 10_000)

    static func blank(_ paper: Paper, size: CGSize = Page.a4) -> Page {
        Page(width: size.width, height: size.height, paper: paper)
    }
}

struct Note: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var kind: NoteKind
    var createdAt = Date()
    /// Changes with every save, so devices can tell versions apart.
    var modifiedAt = Date()
    /// When its contents last changed. Filing or starring a note doesn't count, so it keeps its place in the library.
    var editedAt: Date?
    var favourite = false
    var deletedAt: Date?
    /// The folder it's in. None, or one that no longer exists, means Unsorted.
    var folder: UUID?
    /// When it was put there. Kept apart from edits, so writing on one device can't undo filing on another.
    var filedAt: Date?
    var pages: [Page]

    var lastEdited: Date { editedAt ?? modifiedAt }
}

// MARK: - Page content

struct Item: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, text }

    var id = UUID()
    var kind: Kind
    /// In page points, origin at the top left of the page.
    var frame: CGRect
    var photo: String?
    var text = ""
    var fontSize: CGFloat = 14
}

enum MarkColor: String, Codable, CaseIterable, Sendable {
    case yellow, green, blue, pink

    var hex: String {
        switch self {
        case .yellow: "FFD21F"
        case .green: "5FD38A"
        case .blue: "6FB7FF"
        case .pink: "FF8FB4"
        }
    }
}

/// A text highlight, optionally with a written note. Rectangles are stored, not text offsets, so a mark
/// survives any change in how text is extracted.
struct Mark: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var rects: [CGRect]
    var text: String
    var color: MarkColor = .yellow
    var note = ""
    var createdAt = Date()
}

struct PageContent: Codable, Hashable, Sendable {
    var items: [Item] = []
    var marks: [Mark] = []

    var isEmpty: Bool { items.isEmpty && marks.isEmpty }
}

/// Where the reader left off.
struct ReadingState: Codable, Hashable, Sendable {
    var pageID: UUID
    var word: Int
    var updatedAt = Date()
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    func scaled(_ s: CGFloat) -> CGRect {
        CGRect(x: minX * s, y: minY * s, width: width * s, height: height * s)
    }
}

extension CGSize {
    static func * (size: CGSize, s: CGFloat) -> CGSize { CGSize(width: size.width * s, height: size.height * s) }
}
