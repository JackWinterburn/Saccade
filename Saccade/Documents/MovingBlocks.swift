import Forme
import UIKit

/// Linking to one block of a document, and moving blocks to another one.
extension TextNote {
    var blockActions: [BlockAction] {
        [BlockAction("Copy link to block", symbol: "link") { [weak self] _, blocks in if let block = blocks.first { self?.copyLink(to: block) } },
         BlockAction("Move to another document…", symbol: "arrow.turn.up.right") { [weak self] _, blocks in self?.moving = blocks.map(\.id) }]
    }

    private func copyLink(to block: Block) {
        let link = link(toBlock: block)
        editor.copyLink(link.address, title: link.title)
    }

    func link(toBlock block: Block) -> (address: String, title: String) {
        let words = block.texts.map(\.plain).first { !$0.isEmpty }?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? note.title
        return (NoteLink(note: note.id, block: block.id).address, words.count > 60 ? words.prefix(60) + "…" : words)
    }

    /// Goes to the block a link is to. If it has gone, the top of the document is as good a place as any.
    func show(_ link: NoteLink) { if let id = link.block.flatMap(editor.current) { editor.reveal(id, flashing: true) } }

    /// Moves blocks to the end of another document. They're written there first, with their files, and only then taken away
    /// here, so whatever goes wrong they're always in one of the two.
    ///
    /// Undoing brings them back here and leaves the others there. To take them away again it would have to change a document
    /// that isn't open, and may have been written in since.
    func move(_ ids: [UUID], to target: Note) async {
        let chosen = Set(ids)
        /// Columns take everything in them along.
        func moving() -> [Block] { editor.document.blocks.filter { block in chosen.contains(block.id) || block.place.map { chosen.contains($0.container) } == true } }
        guard target.id != note.id else { return }
        drawings.activate(nil)
        await shareFiles()
        let blocks = moving()
        guard !blocks.isEmpty else { return }
        do {
            try await drawings.save()
            try await library.append(copies(of: blocks, for: target.id), to: target)
        } catch {
            errorMessage = "Nothing was moved. \(error.localizedDescription)"
            return
        }
        let now = moving()
        guard now.map(\.id) == blocks.map(\.id), zip(now, blocks).allSatisfy({ $0.hasSameContent(as: $1) }) else {
            errorMessage = "This changed while it was being moved, so it’s now in both documents."
            return
        }
        editor.remove(chosen, name: "Move to Document")
        UIAccessibility.post(notification: .announcement, argument: "Moved to \(target.title)")
    }

    func move(_ ids: [UUID], toNew title: String) async {
        do { await move(ids, to: try await library.createDocument(titled: title, in: note.folder)) } catch { errorMessage = error.localizedDescription }
    }

    /// The same blocks with ids of their own, as the other document may have had these before, and files of their own.
    private func copies(of blocks: [Block], for target: UUID) async throws -> [Block] {
        // Blocks in columns stay in them if the columns go too. Otherwise they're ordinary blocks there.
        let ids = blocks.renumbered, synced = Set(blocks.filter { $0.syncedID != nil }.map(\.id))
        func home(_ block: Block) -> BlockPlace? { block.place.flatMap { place in ids[place.container].map { BlockPlace(container: $0, part: place.part) } } }
        let outermost = blocks.filter { home($0) == nil }.map(\.indent).min() ?? 0
        var names: [String: String] = [:], result: [Block] = []
        for var block in blocks {
            // A synced block's files are where every document finds them.
            if let place = block.place, synced.contains(place.container) {
                guard block.sources.allSatisfy({ $0.contains("://") || disk.isShared($0) }) else { throw LibraryError.missingFile }
                block.id = ids[block.id] ?? UUID()
                block.place?.container = ids[place.container] ?? place.container
                result.append(block)
                continue
            }
            for name in Set(block.props.values.flatMap(\.fileNames)) where names[name] == nil { names[name] = try await disk.copyFile(name, from: note.id, to: target) }
            guard block.sources.allSatisfy({ $0.contains("://") || names[$0] != nil }) else { throw LibraryError.missingFile }
            block.props = block.props.mapValues { $0.renaming(names) }
            let home = home(block)
            block.id = ids[block.id] ?? UUID()
            block.place = home
            if home == nil { block.indent -= outermost }
            result.append(block)
        }
        return result
    }
}

extension JSONValue {
    /// Anything in a block that could be one of the note's files, wherever its kind keeps it.
    var fileNames: [String] {
        switch self {
        case .string(let name): (name as NSString).pathExtension.isEmpty || name.contains("/") || name.count > 100 ? [] : [name]
        case .array(let values): values.flatMap(\.fileNames)
        case .object(let values): values.values.flatMap(\.fileNames)
        default: []
        }
    }

    func renaming(_ names: [String: String]) -> JSONValue {
        switch self {
        case .string(let name): .string(names[name] ?? name)
        case .array(let values): .array(values.map { $0.renaming(names) })
        case .object(let values): .object(values.mapValues { $0.renaming(names) })
        default: self
        }
    }
}
