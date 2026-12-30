import Forme
import Foundation

/// The address of a note, or of a page or a highlight in one, `saccade://note/<id>?page=<id>&mark=<id>`, or of a block in a
/// document, `saccade://note/<id>#<block id>`.
struct NoteLink: Hashable {
    static let scheme = "saccade"

    var note: UUID
    var page: UUID?
    var mark: UUID?
    var block: UUID?

    init(note: UUID, page: UUID? = nil, mark: UUID? = nil, block: UUID? = nil) { (self.note, self.page, self.mark, self.block) = (note, page, mark, block) }

    init?(_ address: String) {
        guard let parts = URLComponents(string: address), parts.scheme?.lowercased() == Self.scheme, parts.host == "note",
              let note = UUID(uuidString: (parts.path as NSString).lastPathComponent) else { return nil }
        func id(_ name: String) -> UUID? { parts.queryItems?.first { $0.name == name }?.value.flatMap(UUID.init(uuidString:)) }
        self.init(note: note, page: id("page"), mark: id("mark"), block: parts.fragment.flatMap(UUID.init(uuidString:)))
    }

    var address: String {
        let place = [("page", page), ("mark", mark)].compactMap { name, id in id.map { "\(name)=\($0.uuidString)" } }
        return "\(Self.scheme)://note/\(note.uuidString)" + (place.isEmpty ? "" : "?" + place.joined(separator: "&")) + (block.map { "#\($0.uuidString)" } ?? "")
    }
}

/// The address of a database, or of an item in one, `saccade://database/<id>?item=<id>`.
struct DatabaseLink: Hashable {
    var database: UUID
    var item: UUID?

    init(database: UUID, item: UUID? = nil) { (self.database, self.item) = (database, item) }

    init?(_ address: String) {
        guard let parts = URLComponents(string: address), parts.scheme?.lowercased() == NoteLink.scheme, parts.host == "database",
              let database = UUID(uuidString: (parts.path as NSString).lastPathComponent) else { return nil }
        self.init(database: database, item: parts.queryItems?.first { $0.name == "item" }?.value.flatMap(UUID.init(uuidString:)))
    }

    var address: String { "\(NoteLink.scheme)://database/\(database.uuidString)" + (item.map { "?item=\($0.uuidString)" } ?? "") }
}

extension BlockDocument {
    /// The notes this links to.
    var noteLinks: [NoteLink] { blocks.flatMap(\.texts).flatMap(\.runs).compactMap(\.link).compactMap(NoteLink.init) }
    /// The databases its words link to, leaving out those it shows.
    var databaseLinks: [DatabaseLink] { blocks.flatMap(\.texts).flatMap(\.runs).compactMap(\.link).compactMap(DatabaseLink.init) }
}

// MARK: - Highlights

struct Highlight {
    var page: UUID
    /// As people count them.
    var number: Int
    var mark: Mark

    /// The words, what was noted about them, and the way back.
    func blocks(from note: UUID) -> [Block] {
        // A PDF breaks its text wherever the line happened to end.
        let words = mark.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let link = NoteLink(note: note, page: page, mark: mark.id).address
        let quote = Block(.quote, RichText([.init(words + "\n"), .init("Page \(number)", link: link)]))
        return [quote] + (mark.note.isEmpty ? [] : [Block(.paragraph, RichText(mark.note))])
    }
}

extension NoteDocument {
    /// In the order they're read.
    var highlights: [Highlight] {
        note.pages.enumerated().flatMap { index, page in
            content(page.id).marks.sorted { ($0.rects.first?.minY ?? 0) < ($1.rects.first?.minY ?? 0) }.map { Highlight(page: page.id, number: index + 1, mark: $0) }
        }
    }
}

extension Library {
    /// Adds a PDF's highlights to the end of a document, leaving out any that are there already.
    /// - Returns: How many were added.
    func add(_ highlights: [Highlight], from source: Note, to target: Note) async throws -> Int {
        let document = try await disk.document(target.id) ?? BlockDocument()
        let links = document.noteLinks, there = Set(links.compactMap(\.mark))
        let new = highlights.filter { !there.contains($0.mark.id) }
        guard !new.isEmpty else { return 0 }
        var blocks: [Block] = []
        // In a document about other things too, say where these are from.
        if document.blocks.contains(where: { !$0.isBlank }), !links.contains(where: { $0.note == source.id }) {
            blocks.append(Block(.heading2, RichText([.init(source.title, link: NoteLink(note: source.id).address)])))
        }
        try await append(blocks + new.flatMap { $0.blocks(from: source.id) }, to: target)
        return new.count
    }

    /// Adds blocks to the end of a document that isn't open.
    func append(_ new: [Block], to target: Note) async throws {
        var document = try await disk.document(target.id) ?? BlockDocument()
        var blocks = document.blocks
        // One in a column keeps the column open.
        while let last = blocks.last, last.isBlank, last.place == nil { blocks.removeLast() }
        document.update(to: blocks + new, by: device)
        let saved = try await disk.save(document, for: target.id)
        var note = notes.first { $0.id == target.id } ?? target
        note.modifiedAt = Date()
        note.editedAt = note.modifiedAt
        index(saved, for: note)
        await save(note).value
    }
}

private extension Block {
    var isBlank: Bool { kind == .paragraph && text.isEmpty }
}
