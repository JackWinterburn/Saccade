import Forme
import UniformTypeIdentifiers

/// Turns a Markdown or plain text file into a document.
enum MarkdownImport {
    static let bytes = 5_000_000
    static let types: [UTType] = [UTType("net.daringfireball.markdown"), UTType(filenameExtension: "md"), .plainText].compactMap(\.self)

    static func isText(_ url: URL) -> Bool {
        let type = UTType(filenameExtension: url.pathExtension)
        return ["md", "markdown", "txt", "text"].contains(url.pathExtension.lowercased()) || type?.conforms(to: .plainText) == true
    }

    /// - Returns: The title, from the file's first heading if it opens with one, and everything below it.
    static func read(_ data: Data, name: String) throws -> (title: String, blocks: [Block]) {
        guard data.count <= bytes else { throw LibraryError.textTooLarge(data.count) }
        guard let text = decode(data) else { throw LibraryError.notText }
        let (named, body) = frontMatter(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var blocks = Markdown.read(body).compactMap(withoutPicture), title = named
        // Our own exports start with the title, so this brings them back as they were.
        if title == nil, let first = blocks.first, first.kind == .heading1, !first.text.isEmpty {
            title = first.text.plain
            blocks.removeFirst()
        }
        return ((title ?? name).components(separatedBy: .newlines).joined(separator: " "), blocks)
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        // Anything with a zero in it isn't text, whatever it's called.
        guard !bytes.contains(0) else { return nil }
        return String(data: Data(bytes), encoding: .utf8) ?? String(data: Data(bytes), encoding: .windowsCP1252)
    }

    /// Some apps start a file with facts about it, between two lines of dashes.
    private static func frontMatter(_ text: String) -> (title: String?, body: String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0 == "---" || $0 == "..." }), end > 1,
              lines[1].contains(":") else { return (nil, text) }
        let title = lines[1..<end].first { $0.hasPrefix("title:") }?.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        return (title.flatMap { $0.isEmpty ? nil : $0 }, lines[(end + 1)...].joined(separator: "\n"))
    }

    /// Pictures are other files, which can't be reached from this one. Those on the web are linked to, and the rest leave their description.
    private static func withoutPicture(_ block: Block) -> Block? {
        guard block.kind == .image else { return block }
        let source = block.source ?? "", words = block.text.isEmpty ? (source as NSString).lastPathComponent : block.text.plain
        if ["http", "https"].contains(URL(string: source)?.scheme?.lowercased()) { return Block(.paragraph, RichText([.init(words.isEmpty ? source : words, link: source)])) }
        return words.isEmpty ? nil : Block(.paragraph, RichText([.init(words, [.italic])]))
    }
}

extension Library {
    func importText(_ url: URL, in folder: UUID? = nil) async throws -> Note {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Checked first, so a huge file is never read into memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > MarkdownImport.bytes { throw LibraryError.textTooLarge(size) }
        let data = try await Task.detached { try LibraryDisk.read(url) }.value
        let (title, blocks) = try MarkdownImport.read(data, name: url.deletingPathExtension().lastPathComponent)
        return try await createDocument(titled: title, blocks, in: folder)
    }

    func importFile(_ url: URL, in folder: UUID? = nil) async throws -> Note {
        MarkdownImport.isText(url) ? try await importText(url, in: folder) : try await importPDF(url, in: folder)
    }
}
