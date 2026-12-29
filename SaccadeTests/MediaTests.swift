import Forme
import PDFKit
import Testing
import UIKit
@testable import Saccade

/// Answers in place of a web page's server.
private final class FakeWeb: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status = 200, type = "text/html; charset=utf-8", body = Data(), to: String?
        /// Never ends the answer.
        var hangs = false
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var answers: [String: Answer] = [:]
    private nonisolated(unsafe) static var requests: [URLRequest] = []

    static func answer(_ address: String, _ answer: Answer) { lock.withLock { answers[address] = answer } }
    static func asked(_ host: String) -> [URLRequest] { lock.withLock { requests.filter { $0.url?.host() == host } } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let answer = Self.lock.withLock { Self.requests.append(request); return Self.answers[url.absoluteString] }
        guard let answer else { client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return }
        if let to = answer.to.flatMap(URL.init(string:)) {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": to.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: to), redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: ["Content-Type": answer.type])!, cacheStoragePolicy: .notAllowed)
        var rest = answer.body
        while !rest.isEmpty {
            client?.urlProtocol(self, didLoad: Data(rest.prefix(200_000)))
            rest = Data(rest.dropFirst(200_000))
        }
        if !answer.hangs { client?.urlProtocolDidFinishLoading(self) }
    }
}

private struct FakeFetcher: LinkFetching {
    var page: LinkPage?
    func fetch(_ url: URL) async throws -> LinkPage {
        guard let page else { throw LinkError.offline }
        return page
    }
}

private func picture(_ width: CGFloat = 40) -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: width / 2), format: format).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: width, height: width / 2)) }
}

struct LinkFetcherTests {
    private let fetcher = WebLinkFetcher(protocols: [FakeWeb.self])

    @Test func aPageSaysWhatItIs() async throws {
        let html = #"<html><head><title>Plain</title><meta property="og:title" content="Herons &amp; storks"><meta name="description" content="Tall birds"><meta property="og:site_name" content="Birds"><meta property="og:image" content="/heron.png"></head><body>words</body>"#
        FakeWeb.answer("https://page.example/one", .init(body: Data(html.utf8)))
        FakeWeb.answer("https://page.example/heron.png", .init(type: "image/png", body: picture(2000)))
        let page = try await fetcher.fetch(#require(URL(string: "http://me:secret@page.example/one#part")))
        #expect(page.details.title == "Herons & storks" && page.details.description == "Tall birds" && page.details.site == "Birds")
        let image = try #require(page.picture.flatMap(UIImage.init(data:)))
        #expect(image.size == CGSize(width: 900, height: 450))
        let asked = FakeWeb.asked("page.example")
        #expect(asked.compactMap(\.url?.absoluteString) == ["https://page.example/one", "https://page.example/heron.png"], "secure, and without the name, password or part")
        for request in asked {
            let headers = request.allHTTPHeaderFields ?? [:], said = headers.values.joined(separator: " ")
            #expect(headers["Accept-Language"] == "*" && headers["Cookie"] == nil && headers["Referer"] == nil && headers["Authorization"] == nil && !said.localizedCaseInsensitiveContains("saccade"), "\(headers)")
        }
    }

    @Test func aHugePageIsCutShort() async throws {
        let html = Data("<head><title>Long</title></head><body>".utf8) + Data(repeating: 65, count: 5_000_000)
        FakeWeb.answer("https://huge.example/", .init(body: html, hangs: true))
        #expect(try await fetcher.fetch(#require(URL(string: "https://huge.example/"))).details.title == "Long")
    }

    @Test func picturesHaveALimitAndMustBePictures() async throws {
        for (name, body) in [("big", Data(repeating: 1, count: WebLinkFetcher.pictureBytes + 1)), ("words", Data("<script>".utf8))] {
            FakeWeb.answer("https://\(name).example/", .init(body: Data("<title>\(name)</title><meta property='og:image' content='https://\(name).example/p.png'>".utf8)))
            FakeWeb.answer("https://\(name).example/p.png", .init(type: "image/png", body: body))
            let page = try await fetcher.fetch(#require(URL(string: "https://\(name).example/")))
            #expect(page.details.title == name && page.picture == nil)
        }
    }

    @Test func onlyWebPagesAreAsked() async throws {
        for address in ["ftp://other.example/a", "file:///etc/passwd", "javascript:alert(1)"] {
            await #expect(throws: LinkError.self) { try await fetcher.fetch(#require(URL(string: address))) }
        }
        #expect(FakeWeb.asked("other.example").isEmpty)
        FakeWeb.answer("https://away.example/", .init(to: "file:///etc/passwd"))
        FakeWeb.answer("https://gone.example/", .init(status: 404))
        for address in ["https://gone.example/", "https://nowhere.example/"] { await #expect(throws: LinkError.self, "\(address)") { try await fetcher.fetch(#require(URL(string: address))) } }
    }

    @Test func redirectsAreFollowedSecurely() async throws {
        FakeWeb.answer("https://short.example/x", .init(to: "http://long.example/page"))
        FakeWeb.answer("https://long.example/page", .init(body: Data("<title>There</title>".utf8)))
        #expect(try await fetcher.fetch(#require(URL(string: "https://short.example/x"))).details.title == "There")
        #expect(FakeWeb.asked("long.example").compactMap(\.url?.scheme) == ["https"])
    }

    @Test func otherLettersAreRead() {
        #expect(WebLinkFetcher.text(Data([0x63, 0x61, 0x66, 0xE9]), "iso-8859-1") == "café")
        #expect(WebLinkFetcher.text(Data("<meta charset=\"windows-1252\">".utf8) + Data([0xE9]), nil).hasSuffix("é"))
        #expect(WebLinkFetcher.text(Data("é".utf8), "no-such-thing") == "é")
    }
}

@MainActor @Suite(.serialized)
struct AttachmentTests {
    private func library(_ root: URL? = nil) -> Library {
        Library(localRoot: root ?? .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name))
        return folder.appending(path: name)
    }

    private func pdf(_ pages: Int = 2) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 300)).pdfData { output in (0..<pages).forEach { _ in output.beginPage() } }
    }

    private func isThere(_ name: String?, _ note: UUID, _ library: Library) -> Bool { name.map { FileManager.default.fileExists(atPath: library.disk.blockURL(note, $0).path) } ?? false }

    @Test func aBookmarkKeepsWhatWasFetched() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Birds", [Block()], in: nil), in: library)
        var details = PageDetails()
        (details.title, details.description, details.site) = ("Herons", "Tall birds of the estuary", "Example")
        text.fetcher = FakeFetcher(page: LinkPage(details: details, picture: picture()))
        let id = try #require(text.editor.insertBookmark("https://a.example/one"))
        for _ in 0..<200 where text.editor.block(id)?.bookmark?.hasDetails != true { try await Task.sleep(for: .milliseconds(10)) }
        let bookmark = try #require(text.editor.block(id)?.bookmark)
        #expect(bookmark.title == "Herons" && isThere(bookmark.picture, text.note.id, library))
        await text.flush()
        #expect(library.search("estuary").map(\.id) == [text.note.id])
        // Another device has all of it, and asks nobody.
        let other = self.library(library.disk.root)
        await other.reload()
        let there = try await TextNote.open(#require(other.notes.first), in: other)
        there.fetcher = FakeFetcher(page: nil)
        #expect(there.editor.document.blocks.first { $0.kind == .bookmark }?.bookmark == bookmark)
    }

    @Test func filesAreKeptFoundAndReopened() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Papers", [Block()], in: nil), in: library)
        let original = try file("Estuary survey.pdf", pdf()), odd = try file("notes.ink", Data("not ink".utf8)), bare = try file("LICENCE", Data("words".utf8))
        await text.addFiles([original, odd, bare], .pdf)
        #expect(text.errorMessage == nil && text.adding == nil)
        let files = text.editor.document.blocks.compactMap(\.file)
        #expect(files.map(\.name) == ["Estuary survey.pdf", "notes.ink", "LICENCE"] && files.map { ($0.source as NSString).pathExtension } == ["pdf", "bin", "bin"])
        #expect(files[0].pages == 2 && files[0].isInline && files[0].bytes > 0)
        #expect(files.allSatisfy { isThere($0.source, text.note.id, library) } && FileManager.default.fileExists(atPath: original.path), "the original is left where it was")
        await text.flush()
        #expect(library.search("survey").map(\.id) == [text.note.id])
        #expect(text.editor.media.state(files[0].source) == .ready && text.editor.media.state("gone.pdf") == .missing)
    }

    @Test func largeFilesAreAskedAboutAndFoldersRefused() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Films", [Block()], in: nil), in: library)
        // Takes no room, being empty.
        let film = try file("Film.bin", Data()), handle = try FileHandle(forWritingTo: film)
        try handle.truncate(atOffset: UInt64(FileLimit.asks) + 1)
        try handle.close()
        var asked: [String] = [], says = false
        text.confirmsLarge = { name, _ in asked.append(name); return says }
        await text.addFiles([film])
        #expect(asked == ["Film.bin"] && text.editor.document.blocks.allSatisfy { $0.kind != .file } && text.errorMessage == nil)
        says = true
        await text.addFiles([film])
        #expect(text.editor.document.blocks.compactMap(\.file).map(\.bytes) == [FileLimit.asks + 1])
        await text.addFiles([film.deletingLastPathComponent()])
        #expect(text.errorMessage?.contains("Folders") == true && text.editor.document.blocks.compactMap(\.file).count == 1)
    }

    @Test func droppedPicturesAreStillPictures() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Drop", [Block()], in: nil), in: library)
        let photo = try file("a.png", picture()), paper = try file("b.pdf", pdf())
        await text.addFiles([photo, paper], areDropped: true)
        #expect(text.editor.document.blocks.map(\.kind).filter { !$0.isText } == [.image, .file])
        #expect(text.editor.document.blocks.compactMap(\.file).first?.isInline == false)
        #expect(!FileManager.default.fileExists(atPath: paper.path), "the copy made for dropping is cleared away")
    }

    @Test func filesGoAlongToAnotherDocument() async throws {
        let library = library(), target = try await library.createDocument(titled: "There", [Block(.paragraph, "Already")], in: nil)
        let text = try await TextNote.open(library.createDocument(titled: "Here", [Block(.paragraph, "Stays"), Block()], in: nil), in: library)
        text.editor.reveal(text.editor.document.blocks[1].id)
        await text.addFiles([try file("Paper.pdf", pdf())])
        let poster = try await library.disk.addPhoto(picture(), note: text.note.id).name, block = try #require(text.editor.document.blocks.first { $0.kind == .file })
        text.editor.change(block.id) { $0.file?.poster = poster }
        let before = try #require(text.editor.block(block.id)?.file)
        await text.move([block.id], to: target)
        #expect(text.errorMessage == nil && text.editor.block(block.id) == nil)
        let there = try #require(try await library.disk.document(target.id)?.blocks.last?.file)
        #expect(there.source != before.source && there.poster != before.poster && there.name == "Paper.pdf")
        #expect(isThere(there.source, target.id, library) && isThere(there.poster, target.id, library) && isThere(before.source, text.note.id, library))
        text.editor.run(.undo)
        #expect(text.editor.block(block.id)?.file == before)
        // Without its file it isn't moved.
        try FileManager.default.removeItem(at: library.disk.blockURL(text.note.id, before.source))
        await text.move([block.id], to: target)
        #expect(text.errorMessage != nil && text.editor.block(block.id) != nil)
    }

    @Test func pastedFilesComeFromTheOtherDocument() async throws {
        let library = library(), from = try await TextNote.open(library.createDocument(titled: "From", [Block()], in: nil), in: library), to = try await TextNote.open(library.createDocument(titled: "To", [Block()], in: nil), in: library)
        await from.addFiles([try file("Paper.pdf", pdf())])
        let paper = try #require(from.editor.document.blocks.compactMap(\.file).first), place = library.disk.blockURL(from.note.id, paper.source)
        await to.bringAlong(place, as: paper.source)
        #expect(isThere(paper.source, to.note.id, library) && to.errorMessage == nil)
        // Nothing from outside the library, and nothing under a name that isn't one of its own.
        let outside = try file("\(UUID().uuidString).pdf", pdf())
        await to.bringAlong(outside, as: outside.lastPathComponent)
        #expect(!isThere(outside.lastPathComponent, to.note.id, library) && to.errorMessage != nil)
        #expect(!TextNote.isStoredName("../a.pdf") && !TextNote.isStoredName("note.json") && !TextNote.isStoredName("\(UUID()).a/b") && TextNote.isStoredName("\(UUID()).pdf"))
    }

    @Test func filesFollowTheLibraryToAnotherFolder() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Papers", [Block()], in: nil), in: library)
        await text.addFiles([try file("Paper.pdf", pdf())])
        await text.flush()
        let source = try #require(text.editor.document.blocks.compactMap(\.file).first?.source), chosen = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let disk = LibraryDisk(root: chosen)
        _ = try await disk.absorb(library.disk, included: [:])
        #expect(FileManager.default.contentsEqual(atPath: disk.photoURL(text.note.id, source).path, andPath: library.disk.photoURL(text.note.id, source).path))
        // One still in iCloud has only a stand-in with a hidden name.
        #expect(disk.state(of: "later.pdf", note: text.note.id) == .unsynced && library.disk.state(of: "later.pdf", note: text.note.id) == .missing)
        try Data().write(to: disk.photoURL(text.note.id, ".later.pdf.icloud"))
        #expect(disk.state(of: "later.pdf", note: text.note.id) == .away)
    }

    @Test func exportsHaveTheFilesByName() async throws {
        let library = library(), text = try await TextNote.open(library.createDocument(titled: "Export", [Block()], in: nil), in: library)
        await text.addFiles([try file("Paper.pdf", pdf()), try file("Paper.pdf", pdf(3))])
        text.editor.insert([.file(AttachedFile("\(UUID()).zip", name: "Gone.zip"))])
        let (blocks, places) = text.exported(text.editor.document.blocks)
        #expect(Set(places.values) == ["files/Paper.pdf", "files/Paper 2.pdf"])
        let words = Markdown.write(blocks) { places[$0] ?? $0 }
        #expect(words.contains("[Paper.pdf](files/Paper.pdf)") && words.contains("[Paper.pdf](files/Paper%202.pdf)") && words.contains("Gone.zip (this file wasn’t on the device)"), "\(words)")
        #expect(try await text.exportMarkdown().pathExtension == "zip")
        #expect(try PDFDocument(url: await text.exportPDF())?.string?.contains("Paper.pdf") == true)
    }
}
