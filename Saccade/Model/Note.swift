import CoreGraphics
import Foundation

// MARK: - Note

enum NoteKind: String, Codable, CaseIterable, Sendable {
    case notebook, document, whiteboard, pdf

    /// Typed, in blocks. Everything else is pages.
    var isText: Bool { self == .document }

    var symbol: String {
        switch self {
        case .notebook: "book.closed"
        case .document: "text.alignleft"
        case .whiteboard: "scribble.variable"
        case .pdf: "doc.richtext"
        }
    }
}

enum Paper: String, Codable, CaseIterable, Sendable {
    case plain, ruled, grid, dots

    var label: String { rawValue.capitalized }

    /// Until the user chooses otherwise: how far apart lines, boxes or dots are on an A4 page, in points. Ruled lines are
    /// about as far apart as on wide-ruled paper.
    var standardSpacing: CGFloat { self == .ruled ? 32 : 24 }
}

/// What new notes start with. Spacings are those of an A4 page, in points.
struct PaperDefaults: Codable, Equatable, Sendable {
    private var spacings: [String: CGFloat] = [:]
    var notebook = Paper.ruled
    var whiteboard = Paper.dots

    func spacing(_ paper: Paper) -> CGFloat { spacings[paper.rawValue] ?? paper.standardSpacing }
    mutating func setSpacing(_ spacing: CGFloat, for paper: Paper) { spacings[paper.rawValue] = spacing }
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
    /// Between the lines of a grid, or between dots.
    var gap: CGFloat?

    /// Pages of a PDF always keep their own colours.
    var isDark: Bool { dark == true && pdfIndex == nil }
    var size: CGSize { CGSize(width: width, height: height) }

    static let a4 = CGSize(width: 595, height: 842)
    static let board = CGSize(width: 10_000, height: 10_000)

    /// What pages that don't say have.
    static let spacing: CGFloat = 24

    /// `spacing` is that of an A4 page.
    static func blank(_ paper: Paper, size: CGSize = Page.a4, dark: Bool = false, spacing: CGFloat? = nil) -> Page {
        var page = Page(width: size.width, height: size.height, paper: paper, dark: dark ? true : nil)
        page.a4Spacing = spacing ?? paper.standardSpacing
        return page
    }

    /// Another sheet of the same paper, which may be a different size.
    func blankCopy(size: CGSize) -> Page {
        var page = Page(width: size.width, height: size.height, paper: paper, dark: isDark ? true : nil)
        page.lineHeight = lineHeight.map { $0 * page.scale / scale }
        page.gap = gap.map { $0 * page.scale / scale }
        return page
    }

    /// Pages fill the screen whatever their size, so spacing goes by width. A whiteboard doesn't, so it counts as A4.
    private var scale: CGFloat { size == Self.board ? 1 : width / Self.a4.width }

    var spacing: CGFloat { (paper == .ruled ? lineHeight : gap) ?? Self.spacing }

    /// The same as it would be on an A4 page, so it can be compared between pages and shown to people.
    var a4Spacing: CGFloat {
        get { spacing / scale }
        set {
            switch paper {
            case .plain: break
            case .ruled: lineHeight = newValue * scale
            case .grid, .dots: gap = newValue * scale
            }
        }
    }

    /// Takes the usual spacing for its new paper, or its own again if it hasn't changed.
    mutating func setPaper(_ new: Paper, spacing: CGFloat? = nil) {
        guard new != paper else { return }
        paper = new
        a4Spacing = spacing ?? new.standardSpacing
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
    /// A document's emoji, copied from its settings, so a list of notes can show it before any of them have been read.
    var icon: String?
    /// Set on the page of a database's item, which has the item's id. It's opened from there, and isn't in the library's lists.
    var database: UUID?

    var lastEdited: Date { editedAt ?? modifiedAt }

    /// Takes another copy's place in the library, and nothing that's written in it.
    mutating func file(like other: Note) {
        (folder, filedAt, favourite) = (other.folder, other.filedAt, other.favourite)
        modifiedAt = max(modifiedAt, other.modifiedAt)
    }

    static let untitledDocument = "Untitled document"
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
    var id: Int64
    /// In the stroke's own coordinates, so moving the stroke moves the shape.
    var geometry: ShapeGeometry
    /// Touching shapes with the same group are handled as one.
    var group = UUID()
    var fill: ShapeFill?
    var text: String?
    var textSize: CGFloat?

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

/// What was on screen when a note was last looked at.
struct LastSeen: Codable, Hashable, Sendable {
    var page: UUID
    /// How far down the page the top of the screen was, in page points.
    var down: CGFloat
    var date: Date
    /// The page being read, which is often the one after the page at the very top. Progress goes by this.
    var reading: UUID?
}

/// Where paced reading left off.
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
