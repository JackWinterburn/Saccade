import Foundation

/// Two notes, in the same order on every device whichever was named first.
struct Ends: Codable, Hashable, Sendable {
    let a: UUID
    let b: UUID

    init(_ x: UUID, _ y: UUID) { (a, b) = x.uuidString < y.uuidString ? (x, y) : (y, x) }

    func has(_ id: UUID) -> Bool { a == id || b == id }
    func other(than id: UUID) -> UUID { a == id ? b : a }
}

/// A link made in the graph. It isn't in the words of either note, so it can join any two kinds, and databases too.
struct HandLink: Codable, Hashable, Sendable {
    var from: UUID
    var to: UUID
    var modifiedAt = Date()
    /// The marker stays, so a device that was offline doesn't bring the link back.
    var removed: Bool?

    var ends: Ends { Ends(from, to) }
    var isThere: Bool { removed != true }

    /// Whichever was changed last, and the same one on every device.
    static func later(_ x: HandLink, _ y: HandLink) -> HandLink {
        if x.modifiedAt != y.modifiedAt { return x.modifiedAt > y.modifiedAt ? x : y }
        return x.isThere == y.isThere ? (x.from.uuidString < y.from.uuidString ? x : y) : (x.isThere ? x : y)
    }
}

extension Merge {
    static func linkFile(_ a: Data, _ b: Data) -> Data? {
        guard let x = try? LibraryDisk.decoder.decode(HandLink.self, from: a), let y = try? LibraryDisk.decoder.decode(HandLink.self, from: b) else { return nil }
        return try? LibraryDisk.encoder.encode(HandLink.later(x, y))
    }
}

/// Links made by hand, on disk. Each is a file of its own, named after the two notes, so two devices that make the same one
/// end up with one.
extension LibraryDisk {
    nonisolated private var linksURL: URL { root.appending(path: "links", directoryHint: .isDirectory) }
    nonisolated private func linkURL(_ ends: Ends) -> URL { linksURL.appending(path: "\(ends.a.uuidString)_\(ends.b.uuidString).json") }

    /// Those that have changed since they were last asked for, or all of them.
    func links(all: Bool = false) -> [HandLink] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: linksURL.path)) ?? []
        return names.compactMap { name in
            let ids = (name as NSString).deletingPathExtension.split(separator: "_").compactMap { UUID(uuidString: String($0)) }
            guard ids.count == 2 else { return nil }
            let ends = Ends(ids[0], ids[1]), url = linkURL(ends)
            if isKnown(url), !all { return nil }
            guard let link = link(ends) else { databasesAsOf[url.path] = nil; return nil }
            return link
        }
    }

    private func link(_ ends: Ends) -> HandLink? {
        resolveConflicts(at: linkURL(ends), merge: Merge.linkFile)
        return decode(HandLink.self, at: linkURL(ends)).flatMap { $0.ends == ends ? $0 : nil }
    }

    /// Returns whichever is later, this or what was there.
    @discardableResult
    func save(_ link: HandLink) throws -> HandLink {
        let latest = self.link(link.ends).map { HandLink.later(link, $0) } ?? link
        try write(Self.encoder.encode(latest), to: linkURL(link.ends))
        return latest
    }

    func absorbLinks(from other: LibraryDisk) async throws {
        for link in await other.links(all: true) { try save(link) }
    }
}
