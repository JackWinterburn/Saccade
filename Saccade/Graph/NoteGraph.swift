import Foundation

/// Why two notes are linked, with what tells most first.
enum LinkReason: Int, Comparable, Hashable, Sendable {
    /// A highlight in one was collected in the other.
    case highlight
    /// One has a link to the other in its words.
    case mention
    /// Both show the same synced block.
    case synced
    /// A document shows the database.
    case shown
    /// An item of the database has the note in one of its fields.
    case field
    /// It was made in the graph.
    case hand

    static func < (a: LinkReason, b: LinkReason) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .highlight: "Highlight"
        case .mention: "Mention"
        case .synced: "Synced"
        case .shown: "Shown in it"
        case .field: "In a field"
        case .hand: "Added by you"
        }
    }
}

/// The library's notes and databases, and which of them are linked. A link goes both ways, and there's one between any two
/// however many reasons there are for it.
struct NoteGraph: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case document, notebook, whiteboard, pdf, database

        init(_ kind: NoteKind) {
            self = switch kind {
            case .document: .document
            case .notebook: .notebook
            case .whiteboard: .whiteboard
            case .pdf: .pdf
            }
        }

        var name: String {
            switch self {
            case .document: "Document"
            case .notebook: "Notebook"
            case .whiteboard: "Whiteboard"
            case .pdf: "PDF"
            case .database: "Database"
            }
        }

        var plural: String { name + "s" }
    }

    struct Node: Identifiable, Hashable, Sendable {
        let id: UUID
        var title: String
        var kind: Kind
        /// None for Unsorted, and for databases, which aren't in folders.
        var folder: UUID?
    }

    struct Link: Sendable {
        var from: UUID
        var to: UUID
        var reason: LinkReason
    }

    /// By name.
    let nodes: [Node]
    /// In an order that depends only on what's linked.
    let lines: [Ends]
    private let reasons: [Ends: Set<LinkReason>]
    private let places: [UUID: Int]
    private let near: [UUID: [UUID]]

    static func == (a: NoteGraph, b: NoteGraph) -> Bool { a.nodes == b.nodes && a.reasons == b.reasons }

    /// Leaves out links to anything that isn't there, or to itself.
    init(_ nodes: [Node] = [], _ links: [Link] = []) {
        let nodes = nodes.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
        let places = Dictionary(nodes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        var reasons: [Ends: Set<LinkReason>] = [:]
        for link in links where link.from != link.to && places[link.from] != nil && places[link.to] != nil {
            reasons[Ends(link.from, link.to), default: []].insert(link.reason)
        }
        var near: [UUID: [UUID]] = [:]
        for ends in reasons.keys {
            near[ends.a, default: []].append(ends.b)
            near[ends.b, default: []].append(ends.a)
        }
        self.nodes = nodes
        self.places = places
        self.reasons = reasons
        self.near = near.mapValues { $0.sorted { places[$0, default: 0] < places[$1, default: 0] } }
        lines = reasons.keys.sorted { ($0.a.uuidString, $0.b.uuidString) < ($1.a.uuidString, $1.b.uuidString) }
    }

    subscript(id: UUID?) -> Node? { id.flatMap { places[$0] }.map { nodes[$0] } }

    /// What's linked to a note, by name.
    func linked(to id: UUID) -> [UUID] { near[id] ?? [] }
    func count(of id: UUID) -> Int { near[id]?.count ?? 0 }

    /// Why two notes are linked, the one that tells most first. Empty if they aren't.
    func reasons(_ a: UUID, _ b: UUID) -> [LinkReason] { (reasons[Ends(a, b)] ?? []).sorted() }

    /// How many links away everything that can be reached from a note is.
    func steps(from id: UUID) -> [UUID: Int] {
        guard places[id] != nil else { return [:] }
        var steps = [id: 0], edge = [id]
        while !edge.isEmpty {
            var next: [UUID] = []
            for id in edge {
                for other in linked(to: id) where steps[other] == nil {
                    steps[other] = steps[id, default: 0] + 1
                    next.append(other)
                }
            }
            edge = next
        }
        return steps
    }

    /// The note to start at.
    var mostLinked: UUID? { nodes.max { (count(of: $0.id), $1.title) < (count(of: $1.id), $0.title) }?.id }
}
