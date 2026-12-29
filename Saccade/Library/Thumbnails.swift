import Forme
import PencilKit
import UIKit

/// Cover pictures for the library. Cached on this device only; never written to the synced folder.
actor Thumbnails {
    static let shared = Thumbnails()
    /// The covers last shown, so a card that's built again, as when selecting notes, isn't blank first. Safe on any thread.
    private nonisolated(unsafe) static let shown: NSCache<NSUUID, CGImage> = {
        let cache = NSCache<NSUUID, CGImage>()
        cache.countLimit = 60
        return cache
    }()
    private let folder = URL.cachesDirectory.appending(path: "Covers", directoryHint: .isDirectory)

    /// What the note's card last showed, which may be out of date.
    nonisolated static func lastShown(_ id: UUID) -> CGImage? { shown.object(forKey: id as NSUUID) }

    /// - Parameter keeps: Whether it stays right until the note is changed.
    func cover(_ note: Note, in disk: LibraryDisk, keeps: Bool = true) async -> CGImage? {
        let image = keeps ? await load(note, in: disk) : await draw(note, in: disk)
        if let image { Self.shown.setObject(image, forKey: note.id as NSUUID) }
        return image
    }

    private func load(_ note: Note, in disk: LibraryDisk) async -> CGImage? {
        let stamp = Int(note.lastEdited.timeIntervalSince1970 * 1000)
        let url = folder.appending(path: "\(note.id.uuidString)-\(stamp).jpg")
        if let cached = UIImage(contentsOfFile: url.path)?.cgImage { return cached }
        guard let image = await draw(note, in: disk) else { return nil }

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(note.id.uuidString) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        try? UIImage(cgImage: image).jpegData(compressionQuality: 0.85)?.write(to: url)
        return image
    }

    private func draw(_ note: Note, in disk: LibraryDisk) async -> CGImage? { await note.kind.isText ? drawText(note, in: disk) : drawPage(note, in: disk) }

    /// The top of a document, as it would print.
    private func drawText(_ note: Note, in disk: LibraryDisk) async -> CGImage? {
        guard let document = try? await disk.document(note.id) else { return nil }
        // More than fits on a cover, however short the blocks are.
        let top = BlockDocument(Array(document.blocks.prefix(40)), settings: document.settings)
        return await MainActor.run {
            let page = CGSize(width: 480, height: 632), margin: CGFloat = 44
            return BlockRenderer(top, width: page.width - margin * 2, theme: .printed, embeds: [Drawings.kind: DrawingEmbed(drawings: nil), .database: PrintedDatabase(library: AppState.shared.library)]) { disk.blockURL(note.id, $0) }.picture(size: page, margin: margin, scale: 520 / page.width).cgImage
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
