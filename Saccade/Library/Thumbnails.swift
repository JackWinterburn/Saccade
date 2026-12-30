import Forme
import PencilKit
import UIKit

/// Cover pictures for the library. Cached on this device only; never written to the synced folder.
actor Thumbnails {
    static let shared = Thumbnails()
    /// The covers last shown, so a card that's built again, as when selecting notes, isn't blank first. Safe on any thread.
    private nonisolated(unsafe) static let shown: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 60
        return cache
    }()
    private let folder = URL.cachesDirectory.appending(path: "Covers", directoryHint: .isDirectory)

    /// What the note's card last showed in that appearance, which may be out of date.
    nonisolated static func lastShown(_ id: UUID, dark: Bool) -> CGImage? { shown.object(forKey: key(id, dark)) }

    private nonisolated static func key(_ id: UUID, _ dark: Bool) -> NSString { "\(id.uuidString)-\(dark ? "d" : "l")" as NSString }

    /// - Parameters:
    ///   - dark: Whether documents are shown dark. Only a document's cover changes with it: paper and PDFs look as they are.
    ///   - keeps: Whether it stays right until the note is changed.
    func cover(_ note: Note, in disk: LibraryDisk, dark: Bool = false, keeps: Bool = true) async -> CGImage? {
        let dark = dark && note.kind.isText
        let image = keeps ? await load(note, dark, in: disk) : await draw(note, dark, in: disk)
        if let image { Self.shown.setObject(image, forKey: Self.key(note.id, dark)) }
        return image
    }

    private func load(_ note: Note, _ dark: Bool, in disk: LibraryDisk) async -> CGImage? {
        let stamp = Int(note.lastEdited.timeIntervalSince1970 * 1000), edit = "\(note.id.uuidString)-\(stamp)-"
        let url = folder.appending(path: "\(edit)\(dark ? "d" : "l").jpg")
        if let cached = UIImage(contentsOfFile: url.path)?.cgImage { return cached }
        guard let image = await draw(note, dark, in: disk) else { return nil }

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The other appearance's picture of this edit stays, so switching back doesn't draw it again.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(note.id.uuidString) && !name.hasPrefix(edit) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        try? UIImage(cgImage: image).jpegData(compressionQuality: 0.85)?.write(to: url)
        return image
    }

    private func draw(_ note: Note, _ dark: Bool, in disk: LibraryDisk) async -> CGImage? { await note.kind.isText ? drawText(note, dark, in: disk) : drawPage(note, in: disk) }

    /// The top of a document, as it would print, or the same in the dark.
    private func drawText(_ note: Note, _ dark: Bool, in disk: LibraryDisk) async -> CGImage? {
        guard let document = try? await disk.document(note.id) else { return nil }
        // More than fits on a cover, however short the blocks are.
        let top = BlockDocument(Array(document.blocks.prefix(40)), settings: document.settings)
        return await MainActor.run {
            let page = CGSize(width: 480, height: 632), margin: CGFloat = 44
            var cover: CGImage?
            // Around the layout too, as some of it settles its colours before it's drawn.
            UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
                cover = BlockRenderer(top, width: page.width - margin * 2, theme: .cover(isDark: dark), embeds: [Drawings.kind: DrawingEmbed(drawings: nil), .database: PrintedDatabase(library: AppState.shared.library)]) { disk.blockURL(note.id, $0) }.picture(size: page, margin: margin, scale: 520 / page.width).cgImage
            }
            return cover
        }
    }

    private func drawPage(_ note: Note, in disk: LibraryDisk) async -> CGImage? {
        guard let page = note.pages.first else { return nil }
        let files = await disk.pageFiles(note.id)
        let content = files[PageFile(page: page.id, kind: .content)].flatMap { try? LibraryDisk.decoder.decode(PageContent.self, from: $0) } ?? PageContent()
        let drawing = files[PageFile(page: page.id, kind: .ink)].flatMap { try? PKDrawing(data: $0) }
        let pdf = page.pdfIndex == nil ? nil : await Task.detached { try? LibraryDisk.read(disk.pdfURL(note.id)) }.value
        return await PageRenderer(pdf: pdf).snapshot(page, content, drawing, width: 520, photo: { disk.photoURL(note.id, $0) })
    }
}
