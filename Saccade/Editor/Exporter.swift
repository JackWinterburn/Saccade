import PDFKit
import PencilKit
import UIKit

/// Flattens a note and everything on it into a PDF any app can open.
enum Exporter {
    @MainActor
    static func share(_ doc: NoteDocument) async throws {
        present(try await export(doc))
    }

    /// Where an export with this title goes before it's shared.
    static func file(_ title: String, _ pathExtension: String) -> URL {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        return URL.temporaryDirectory.appending(path: "\(name).\(pathExtension)")
    }

    @MainActor
    static func present(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.keyWindow?.rootViewController else { return }
        #if targetEnvironment(macCatalyst)
        let sheet = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        #else
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = root.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.maxX - 40, y: root.view.safeAreaInsets.top + 50, width: 1, height: 1)
        #endif
        root.present(sheet, animated: true)
    }

    /// The page, made taller for anything written above its top edge, where the screen shows paper too.
    private static func area(_ page: Page, _ content: PageContent, _ drawing: PKDrawing?) -> CGRect {
        let area = PageRenderer.snapshotRect(page, content, drawing)
        let top = (drawing?.strokes ?? []).map(\.renderBounds).filter { $0.midY < 0 }.map(\.minY).min() ?? 0
        guard top < area.minY else { return area }
        return CGRect(x: area.minX, y: top - 12, width: area.width, height: area.maxY - top + 12)
    }

    @MainActor
    static func export(_ doc: NoteDocument) async throws -> URL {
        let note = doc.note, contents = doc.contents, drawings = doc.drawings, disk = doc.disk
        return try await Task.detached {
            let pdf = note.pages.contains { $0.pdfIndex != nil } ? PDFDocument(data: try LibraryDisk.read(disk.pdfURL(note.id))) : nil
            let url = file(note.title, "pdf")
            let format = UIGraphicsPDFRendererFormat()
            format.documentInfo = [kCGPDFContextTitle as String: note.title]
            try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Page.a4), format: format).writePDF(to: url) { renderer in
                for page in note.pages {
                    let content = contents[page.id] ?? PageContent(), drawing = drawings[page.id]
                    let area = area(page, content, drawing)
                    renderer.beginPage(withBounds: CGRect(origin: .zero, size: area.size), pageInfo: [:])
                    let context = renderer.cgContext
                    context.translateBy(x: -area.minX, y: -area.minY)
                    PageRenderer.drawBackground(page, pdf: page.pdfIndex.flatMap { pdf?.page(at: $0) }, clip: area, in: context)
                    PageRenderer.drawContent(content, drawing, on: page, clip: area, inkScale: 3, photo: { disk.photoURL(note.id, $0) }, in: context)
                }
            }
            return url
        }.value
    }
}
