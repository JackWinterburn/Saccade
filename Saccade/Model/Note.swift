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
    /// Black paper. Notes from before it existed don't say.
    var dark: Bool?
    /// Between ruled lines. Kept with the page, so a new default never moves the lines under handwriting.
    /// Pages from before it was kept don't say, and have the closer lines of the time.
    var lineHeight: CGFloat?

    /// Pages of a PDF always keep their own colours.
    var isDark: Bool { dark == true && pdfIndex == nil }
    var size: CGSize { CGSize(width: width, height: height) }

    static let a4 = CGSize(width: 595, height: 842)
    static let board = CGSize(width: 10_000, height: 10_000)

    /// What grids and dots are spaced by, and ruled lines once were.
    static let spacing: CGFloat = 24
    /// About as far apart as wide-ruled paper, on an 11-inch iPad held upright. Pages fill the screen whatever their
    /// size, so it goes by width. A whiteboard doesn't, so its lines are those of an A4 page.
    static func lineHeight(for size: CGSize) -> CGFloat { size == board ? 32 : 32 * size.width / a4.width }

    static func blank(_ paper: Paper, size: CGSize = Page.a4, dark: Bool = false) -> Page {
        Page(width: size.width, height: size.height, paper: paper, dark: dark ? true : nil, lineHeight: lineHeight(for: size))
    }

    var spacing: CGFloat { paper == .ruled ? lineHeight ?? Self.spacing : Self.spacing }

    mutating func setPaper(_ new: Paper) {
        if new == .ruled, paper != .ruled { lineHeight = Self.lineHeight(for: size) }
        paper = new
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

/// What makes a stroke a shape. The ink itself is an ordinary stroke, so it can be erased, lassoed and exported like
/// any other; this remembers the points behind it.
struct Shape: Codable, Identifiable, Hashable, Sendable {
    /// When the stroke was made, in milliseconds, which is how a stroke is told from others.
    let id: Int64
    /// In the stroke's own coordinates, so moving the stroke moves the shape.
    var geometry: ShapeGeometry
    /// Touching shapes with the same group are handled as one.
    var group = UUID()

    var drawnAt: Date { Self.date(id) }
    static func date(_ id: Int64) -> Date { Date(timeIntervalSinceReferenceDate: Double(id) / 1000) }
}

struct PageContent: Codable, Hashable, Sendable {
    var items: [Item] = []
    var marks: [Mark] = []
    var shapes: [Shape] = []

    init(items: [Item] = [], marks: [Mark] = [], shapes: [Shape] = []) {
        self.items = items
        self.marks = marks
        self.shapes = shapes
    }

    /// Pages saved before shapes existed don't have them.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        items = try values.decodeIfPresent([Item].self, forKey: .items) ?? []
        marks = try values.decodeIfPresent([Mark].self, forKey: .marks) ?? []
        shapes = try values.decodeIfPresent([Shape].self, forKey: .shapes) ?? []
    }
}

struct LastSeen: Codable {
    var page: UUID
    /// How far down the page the top of the screen was, in page points.
    var down: CGFloat
    var date: Date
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
