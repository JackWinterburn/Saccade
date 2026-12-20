import PDFKit
import PencilKit
import UIKit

/// Flattens a note and everything on it into a PDF any app can open.
enum Exporter {
    @MainActor
    static func share(_ doc: NoteDocument) async throws {
        let url = try await export(doc)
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

    @MainActor
    static func export(_ doc: NoteDocument) async throws -> URL {
        let note = doc.note, contents = doc.contents, drawings = doc.drawings, disk = doc.disk
        return try await Task.detached {
            let pdf = note.pages.contains { $0.pdfIndex != nil } ? PDFDocument(data: try LibraryDisk.read(disk.pdfURL(note.id))) : nil
            let name = note.title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            let url = URL.temporaryDirectory.appending(path: "\(name).pdf")
            let format = UIGraphicsPDFRendererFormat()
            format.documentInfo = [kCGPDFContextTitle as String: note.title]
            try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Page.a4), format: format).writePDF(to: url) { renderer in
                for page in note.pages {
                    let content = contents[page.id] ?? PageContent(), drawing = drawings[page.id]
                    let area = PageRenderer.snapshotRect(page, content, drawing)
                    renderer.beginPage(withBounds: CGRect(origin: .zero, size: area.size), pageInfo: [:])
                    let context = renderer.cgContext
                    context.translateBy(x: -area.minX, y: -area.minY)
                    PageRenderer.drawBackground(page, pdf: page.pdfIndex.flatMap { pdf?.page(at: $0) }, clip: area, in: context)
                    PageRenderer.drawContent(content, drawing, clip: area, inkScale: 3, photo: { disk.photoURL(note.id, $0) }, in: context)
                }
            }
            return url
        }.value
    }
}
