import Foundation
import PDFKit

/// Words made ready to be looked through many times over, however capitals and accents are typed.
struct SearchText: Sendable {
    private let bytes: [UInt8]

    init(_ text: String) { bytes = Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current).utf8) }

    var isEmpty: Bool { bytes.isEmpty }

    /// A textbook's worth takes about a millisecond, where searching the text itself would hold up typing.
    func contains(_ other: SearchText) -> Bool {
        bytes.withUnsafeBytes { all in other.bytes.withUnsafeBytes { part in part.isEmpty || (all.count >= part.count && memmem(all.baseAddress!, all.count, part.baseAddress!, part.count) != nil) } }
    }
}

/// What's written on a note's pages: the words of its PDF, and whatever has been typed on top. Handwriting isn't read.
extension LibraryDisk {
    /// Between two pages of a PDF.
    static let pageBreak = "\u{0C}"

    /// Text boxes and the notes on highlights, in the order of the pages.
    func typed(on note: Note) -> String {
        note.pages.compactMap { page -> String? in
            guard let data = try? Data(contentsOf: folder(note.id).appending(path: "\(PageFile.Kind.content.folder)/\(PageFile(page: page.id, kind: .content).name)")),
                  let content = try? Self.decoder.decode(PageContent.self, from: data) else { return nil }
            let words = content.items.filter { $0.kind == .text }.map(\.text) + content.marks.map(\.note)
            return words.filter { !$0.isEmpty }.joined(separator: "\n")
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    nonisolated static func keptWords(_ id: UUID) -> URL { .cachesDirectory.appending(path: "words/\(id.uuidString).txt") }

    /// The words of a note's PDF. They never change, so they're read once and kept. Nil if the file is still in iCloud, as
    /// searching is no reason to download it.
    nonisolated func pdfText(_ id: UUID) -> String? {
        let kept = Self.keptWords(id)
        if let text = try? String(contentsOf: kept, encoding: .utf8) { return text }
        let url = pdfURL(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        guard status != .notDownloaded, let pdf = PDFDocument(url: url), !pdf.isLocked else { return nil }
        var pages: [String] = []
        for index in 0..<pdf.pageCount {
            guard !Task.isCancelled else { return nil }
            pages.append(autoreleasepool { pdf.page(at: index)?.string ?? "" })
        }
        let text = pages.allSatisfy(\.isEmpty) ? "" : pages.joined(separator: Self.pageBreak)
        try? FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: kept, options: .atomic)
        return text
    }
}
