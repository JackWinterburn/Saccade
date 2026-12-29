import Forme
import PencilKit
import Testing
import UIKit
@testable import Saccade

@MainActor struct MovingTests {
    private func library() -> Library {
        Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func photo() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
    }

    private func ink() -> PKDrawing {
        let points = (0..<20).map { PKStrokePoint(location: CGPoint(x: 20 + Double($0) * 8, y: 20), timeOffset: Double($0) / 60, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))])
    }

    @Test func addressesOfBlocksComeBackTheSame() {
        let link = NoteLink(note: UUID(), block: UUID())
        #expect(NoteLink(link.address) == link && link.address == "saccade://note/\(link.note.uuidString)#\(link.block!.uuidString)")
        #expect(NoteLink(link.address.lowercased()) == link && NoteLink("saccade://note/\(link.note)#nonsense") == NoteLink(note: link.note))
    }

    @Test func aLinkToABlockGoesThere() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(titled: "Long", (0..<5).map { Block(.paragraph, RichText("Line \($0)")) }, in: nil), in: library)
        let blocks = text.editor.document.blocks
        #expect(text.editor.blockActions.map(\.title) == ["Copy link to block", "Move to another document…"])
        let copied = text.link(toBlock: blocks[3]), link = try #require(NoteLink(copied.address))
        #expect(copied.title == "Line 3" && link == NoteLink(note: text.note.id, block: blocks[3].id))
        text.show(link)
        text.editor.insert([Block(.paragraph, " here")])
        #expect(text.editor.document.blocks[3].text.plain == "Line 3 here")
        text.show(NoteLink(note: text.note.id, block: UUID()))
        // It counts as a link between the notes.
        let other = try await library.createDocument(titled: "Other", [Block(.paragraph, RichText([.init("Line 3", link: link.address)]))], in: nil)
        #expect(library.linking(to: text.note.id).map(\.id) == [other.id])
    }

    @Test func columnsMoveWithWhatIsInThem() async throws {
        let library = library(), file = UUID()
        var columns = Block.columns(2)
        columns.setContents([Block(.bullet, "Left", indent: 1), Block(.paragraph, "Alone")], of: columns.parts[0].id)
        columns.setContents([Block(.paragraph, "Right"), Block(Drawings.kind, props: ["source": .string("\(file.uuidString).ink"), "height": .number(260)])], of: columns.parts[1].id)
        let target = try await library.createDocument(titled: "There", [Block(.paragraph, "Already")], in: nil)
        let text = try await TextNote.open(library.createDocument(titled: "Here", BlockTree.flatten([Block(.paragraph, "Stays"), columns]), in: nil), in: library)
        text.drawings.keep(ink().dataRepresentation(), as: file)
        let whole = BlockTree.nest(text.editor.document.blocks)[1]

        // One from inside comes out of them.
        await text.move([whole.contents[1].id], to: target)
        #expect(text.errorMessage == nil && BlockTree.nest(text.editor.document.blocks)[1].contents.map(\.text.plain) == ["Left", "Right", ""])
        var there = try #require(try await library.disk.document(target.id)).blocks
        #expect(there.map(\.text.plain) == ["Already", "Alone"] && there[1].place == nil)

        await text.move([whole.id], to: target)
        #expect(text.errorMessage == nil && text.editor.document.blocks.map(\.text.plain) == ["Stays"])
        there = BlockTree.nest(try #require(try await library.disk.document(target.id)).blocks)
        try #require(there.map(\.kind) == [.paragraph, .paragraph, .columns])
        let moved = there[2]
        #expect(moved.id != whole.id && moved.parts.map { moved.contents(of: $0.id).map(\.text.plain) } == [["Left"], ["Right", ""]] && moved.contents[0].indent == 1)
        let drawing = try #require(moved.contents[2].source.flatMap(Drawings.file))
        #expect(drawing != file && Set(moved.contents.map(\.id)).isDisjoint(with: whole.contents.map(\.id)))
        #expect(await library.disk.ink(drawing, note: target.id) != nil)
        text.editor.run(.undo)
        #expect(BlockTree.nest(text.editor.document.blocks).last?.contents.count == 3)
    }

    @Test func blocksMoveWithTheirFiles() async throws {
        let library = library()
        let target = try await library.createDocument(titled: "There", [Block(.paragraph, "Already"), Block()], in: nil)
        let text = try await TextNote.open(library.createDocument(titled: "Here", [Block(.paragraph, "Stays"), Block(.bullet, "Goes", indent: 1), Block(.bullet, "too", indent: 2)], in: nil), in: library)
        let file = UUID()
        text.drawings.keep(ink().dataRepresentation(), as: file)
        text.editor.reveal(text.editor.document.blocks[2].id)
        text.editor.insert([Block(Drawings.kind, props: ["source": .string("\(file.uuidString).ink"), "height": .number(260)])])
        await text.addPhoto(photo())
        let before = text.editor.document.blocks, moved = before.filter { $0.text.plain != "Stays" && !($0.kind == .paragraph && $0.text.isEmpty) }
        try #require(moved.map(\.kind) == [.bullet, .bullet, Drawings.kind, .image], "\(before)")

        await text.move(moved.map(\.id), to: target)
        #expect(text.errorMessage == nil)
        #expect(!text.editor.document.blocks.contains { block in moved.contains { $0.id == block.id } })
        let there = try #require(try await library.disk.document(target.id)).blocks
        #expect(there.map(\.text.plain).prefix(3) == ["Already", "Goes", "too"] && there.map(\.indent).prefix(3) == [0, 1, 2], "indented as they were beneath the drawing: \(there)")
        #expect(Set(there.map(\.id)).isDisjoint(with: moved.map(\.id)))
        let drawing = try #require(there.first { $0.kind == Drawings.kind }?.source.flatMap(Drawings.file)), picture = try #require(there.last?.source)
        #expect(drawing != file && picture != moved[3].source)
        #expect(await library.disk.ink(drawing, note: target.id).flatMap { try? PKDrawing(data: $0) }?.strokes.count == 1)
        #expect(FileManager.default.fileExists(atPath: library.disk.blockURL(target.id, picture).path))
        #expect(library.search("goes").contains { $0.id == target.id })

        // Undoing puts them back, with files that are still here.
        text.editor.run(.undo)
        #expect(text.editor.document.blocks.map(\.id) == before.map(\.id))
        #expect(FileManager.default.fileExists(atPath: library.disk.blockURL(text.note.id, try #require(moved[3].source)).path))
        await text.flush()
        #expect(text.errorMessage == nil)
        // And they can go again without taking the place of those already there.
        await text.move([moved[0].id], to: target)
        #expect(try await library.disk.document(target.id)?.blocks.count { $0.text.plain == "Goes" } == 2)
    }

    @Test func nothingIsLostWhenAMoveFails() async throws {
        let library = library()
        let target = try await library.createDocument(titled: "There", [Block(.paragraph, "Already")], in: nil)
        let text = try await TextNote.open(library.createDocument(titled: "Here", [Block(.paragraph, "Words"), .image("missing.png", width: 10, height: 10)], in: nil), in: library)
        let blocks = text.editor.document.blocks
        await text.move(blocks.map(\.id), to: target)
        #expect(text.errorMessage != nil && text.editor.document.blocks == blocks, "its picture hasn't arrived")
        #expect(try await library.disk.document(target.id)?.blocks.count == 1)
        text.errorMessage = nil
        // Written by a newer version, so it can't be added to.
        try Data(#"{"format":99,"blocks":[],"order":{},"deleted":{}}"#.utf8).write(to: library.disk.folder(target.id).appending(path: "document.json"))
        await text.move([blocks[0].id], to: target)
        #expect(text.errorMessage != nil && text.editor.document.blocks == blocks)
    }

    @Test func blocksMoveToANewDocument() async throws {
        let library = library()
        let text = try await TextNote.open(library.createDocument(titled: "Here", [Block(.paragraph, "Everything")], in: nil), in: library)
        await text.move(text.editor.document.blocks.map(\.id), toNew: "Fresh")
        let fresh = try #require(library.notes.first { $0.title == "Fresh" })
        #expect(try await library.disk.document(fresh.id)?.plainText == "Everything" && text.editor.isEmpty)
    }

    @Test func theLastColourHasAKeyOfItsOwn() {
        #expect(FormatMenu.entries.first { $0.command == .lastColor }?.shortcut?.label == "⇧⌘C")
    }
}
