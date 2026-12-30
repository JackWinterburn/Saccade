import Forme
import PDFKit
import Testing
import UIKit
@testable import Saccade

@MainActor struct HeaderTests {
    private func library(_ root: URL? = nil) -> Library {
        Library(localRoot: root ?? .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private var photo: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90)).pngData { output in
            UIColor.systemTeal.setFill()
            output.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        }
    }

    @Test func listsShowTheIconBeforeAnyDocumentIsRead() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(), in: library)
        #expect(library.icon(of: text.note) == nil)
        text.editor.icon = "🍐"
        await text.flush()
        #expect(library.icon(of: text.note) == "🍐" && library.notes.first?.icon == "🍐")
        let stored = try #require(await library.disk.note(text.note.id))
        let fresh = self.library(library.disk.root)
        #expect(stored.icon == "🍐" && fresh.icon(of: stored) == "🍐", "nothing has been indexed there")

        // An older version saved the note without it.
        var old = stored
        (old.icon, old.modifiedAt) = (nil, Date().addingTimeInterval(5))
        try await library.disk.save(old)
        await fresh.reload()
        let read = try #require(fresh.notes.first)
        #expect(read.icon == nil && fresh.icon(of: read) == "🍐")
        text.editor.icon = nil
        await text.flush()
        let plain = try #require(library.notes.first), json = String(decoding: try LibraryDisk.encoder.encode(plain), as: UTF8.self)
        #expect(library.icon(of: plain) == nil && !json.contains("icon"), "notes without one are saved as they were")
    }

    @Test func aCoverIsKeptWithThePhotosAndExported() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Garden", in: nil), in: library)
        text.editor.insert(markdown: "Pears")
        await text.setCover(photo)
        guard case .picture(let name, let position)? = text.editor.cover else { Issue.record("no cover"); return }
        #expect(position == 0.5 && FileManager.default.fileExists(atPath: library.disk.photoURL(text.note.id, name).path))
        text.editor.icon = "🍐"
        await text.flush()
        #expect(text.printed.settings.cover == text.editor.cover && text.printed.blocks.first?.isTitle == true)
        #expect(try PDFDocument(url: await text.exportPDF())?.string?.contains("Pears") == true)
        #expect(await Thumbnails.shared.cover(text.note, in: library.disk) != nil)
        #expect(try await text.exportMarkdown().pathExtension == "md", "Markdown has nowhere to put them")
        text.editor.cover = .colors([.blue])
        text.editor.run(.undo)
        #expect(text.editor.cover?.source == name && FileManager.default.fileExists(atPath: library.disk.photoURL(text.note.id, name).path))

        await text.setCover(Data("no".utf8))
        #expect(text.errorMessage != nil && text.editor.cover?.source == name)
    }

    @Test func aDocumentsCoverFollowsTheAppearanceAndAPDFsDoesnt() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Garden", in: nil), in: library)
        text.editor.insert(markdown: "Pears")
        await text.flush()
        let light = try #require(await Thumbnails.shared.cover(text.note, in: library.disk))
        let dark = try #require(await Thumbnails.shared.cover(text.note, in: library.disk, dark: true))
        #expect(png(light) != png(dark))
        #expect(Thumbnails.lastShown(text.note.id, dark: false) === light && Thumbnails.lastShown(text.note.id, dark: true) === dark)
        // Each is read back from its own file.
        let again = try #require(await Thumbnails.shared.cover(text.note, in: library.disk))
        let night = try #require(await Thumbnails.shared.cover(text.note, in: library.disk, dark: true))
        #expect(png(again) != png(night))

        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 300)).writePDF(to: file) { $0.beginPage() }
        let pdf = try await library.importPDF(file)
        // Once to draw it, so that both of those compared are read back from its file.
        _ = await Thumbnails.shared.cover(pdf, in: library.disk)
        let day = try #require(await Thumbnails.shared.cover(pdf, in: library.disk))
        let same = try #require(await Thumbnails.shared.cover(pdf, in: library.disk, dark: true))
        #expect(png(day) == png(same))
    }

    private func png(_ image: CGImage) -> Data? { UIImage(cgImage: image).pngData() }

    @Test func aTemplatesFilesFollowTheRulesOfAnyOthers() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(), in: library)
        let button = Block.template("New", [Block(.todo)])
        text.editor.insert([button])
        var draft: TemplateDraft?
        text.editor.onEditTemplate = { draft = $0 }
        // As the button beside it does.
        text.editor.editTemplate(button.id)
        let open = try #require(draft)
        await text.addPhoto(photo, to: open)
        open.save()
        let block = try #require(text.editor.block(button.id)), source = try #require(block.sources.first)
        #expect(block.templateBlocks.contains { $0.kind == .image } && text.editor.count(ofSource: source) == 1)

        let other = try await library.createDocument(titled: "Other", in: nil)
        await text.move([button.id], to: other)
        let moved = try #require(try await library.disk.document(other.id)?.blocks.first { $0.kind == .template })
        let copied = try #require(moved.sources.first)
        #expect(copied != source && FileManager.default.fileExists(atPath: library.disk.photoURL(other.id, copied).path))
        #expect(library.search("New").contains { $0.id == other.id })
    }

    @Test func theActionsAreThereForDocumentsOnly() {
        #expect(AppAction.icon.shortcut == nil && AppAction.cover.shortcut == nil)
        #expect(!AppAction.icon.isAvailable(in: AppState.shared) || AppState.shared.document != nil)
        #expect(UIImage(emoji: "🍐") != nil)
    }
}
