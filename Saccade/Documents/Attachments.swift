import Forme
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Files and web bookmarks in a document. Forme shows them; this fetches, chooses and keeps what they need.
extension TextNote {
    func setUpMedia() {
        let disk = disk, id = note.id, media = editor.media
        editor.inserts += [.bookmark, .file, .pdf, .recording]
        media.state = { disk.state(of: $0, note: id) }
        media.download = { disk.download($0, note: id) }
        media.lookUp = { [weak self] url in
            guard let self else { throw CancellationError() }
            return try await self.lookUp(url)
        }
        media.choose = { [weak self] choice in self?.chooseFile(choice) }
        media.take = { [weak self] urls in Task { await self?.addFiles(urls, areDropped: true) } }
        media.copy = { [weak self] name, url in Task { await self?.bringAlong(url, as: name) } }
    }

    // MARK: Bookmarks

    private func lookUp(_ url: URL) async throws -> Bookmark {
        let page = try await fetcher.fetch(url)
        try Task.checkCancellation()
        var bookmark = Bookmark(url.absoluteString)
        (bookmark.title, bookmark.description, bookmark.site) = (page.details.title, page.details.description, page.details.site)
        if let picture = page.picture { bookmark.picture = try? await disk.addPhoto(picture, note: note.id).name }
        return bookmark
    }

    // MARK: Files

    private func chooseFile(_ choice: BlockMedia.Choice) {
        let take: ([URL], Bool) -> Void = { [weak self] urls, areCopies in Task { await self?.addFiles(urls, choice, areCopies: areCopies) } }
        switch choice {
        case .any: FilePicker.pickFiles([.data]) { take($0, false) }
        case .pdf: FilePicker.pickFiles([.pdf]) { take($0, false) }
        case .recording:
            let alert = UIAlertController(title: "Add audio or video", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Video from Photos", style: .default) { _ in
                FilePicker.pickVideos { [weak self] in self?.adding = "video" } then: { [weak self] urls in
                    self?.adding = nil
                    if urls.isEmpty { self?.errorMessage = "That video couldn’t be loaded. If it’s stored in iCloud, check your connection and try again." } else { take(urls, true) }
                }
            })
            alert.addAction(UIAlertAction(title: "Choose a file", style: .default) { _ in FilePicker.pickFiles([.audiovisualContent]) { take($0, false) } })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            FilePicker.present(alert)
        }
    }

    /// Keeps files with the document and puts them in where the caret is now.
    /// - Parameter areCopies: Made only for this, so they're taken away afterwards.
    func addFiles(_ urls: [URL], _ choice: BlockMedia.Choice = .any, areCopies: Bool = false, areDropped: Bool = false) async {
        let place = editor.caretBlock
        var added: [AttachedFile] = []
        for url in urls {
            let name = url.lastPathComponent
            // Most take no time at all, and a message that flashes past only worries people.
            let slow = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { self?.adding = "“\(name)”" }
            }
            defer {
                slow.cancel()
                adding = nil
                if areCopies || areDropped { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            }
            do {
                let size = try LibraryDisk.size(of: url)
                if areDropped, size <= PhotoLimit.bytes, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true, let data = try? Data(contentsOf: url), PhotoInfo(data) != nil {
                    await addPhoto(data)
                    continue
                }
                if size > FileLimit.asks, !(await confirmsLarge(name, size)) { continue }
                let kept = try await disk.keepFile(url, note: note.id)
                var (file, poster) = await AttachedFile.reading(disk.photoURL(note.id, kept), name: name)
                if let poster { file.poster = try? await disk.addPhoto(poster, note: note.id).name }
                if choice == .pdf { file.isInline = file.canBeInline }
                added.append(file)
            } catch {
                errorMessage = "“\(name)” wasn’t added. \(error.localizedDescription)"
            }
        }
        editor.insertFiles(added, after: place)
    }

    static func askAboutLarge(_ name: String, _ bytes: Int) async -> Bool {
        await withCheckedContinuation { done in
            let alert = UIAlertController(title: "Add a large file?", message: "“\(name)” is \(bytes.formatted(.byteCount(style: .file))). It’s copied into this document, and takes up that much room on every device the document is on.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "Add", style: .default) { _ in done.resume(returning: true) })
            // With nothing to show it on, there's nobody to ask.
            if !FilePicker.present(alert) { done.resume(returning: false) }
        }
    }

    /// A file too large for the clipboard, for blocks pasted from another document. Only ever one from this library.
    func bringAlong(_ url: URL, as name: String) async {
        let root = disk.root.resolvingSymlinksInPath().path, path = url.resolvingSymlinksInPath().path
        guard Self.isStoredName(name), path.hasPrefix(root + "/"), url.lastPathComponent == name, LibraryDisk.isThere(url) else {
            errorMessage = "A file is too large to copy and paste between devices. Copy it on the device that has it, or add the file here again."
            return
        }
        guard !LibraryDisk.isThere(disk.photoURL(note.id, name)) else { return }
        do {
            try await disk.copyFile(at: url, as: name, note: note.id)
            editor.media.filesChanged()
        } catch { errorMessage = "A file didn’t come along with what was pasted. \(error.localizedDescription)" }
    }

    /// One this app gave a file, so nothing pasted can put a file anywhere else, or over another.
    static func isStoredName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && UUID(uuidString: String(parts[0])) != nil && LibraryDisk.ending(String(parts[1])) == parts[1].lowercased()
    }

    // MARK: Exporting

    /// Where each attached file goes in an exported folder, under the name people know it by. Those that aren't here are left as
    /// words that say so.
    func exported(_ blocks: [Block]) -> (blocks: [Block], places: [String: String]) {
        var places: [String: String] = [:], used: Set<String> = []
        let blocks = blocks.map { block in
            guard let file = block.file else { return block }
            guard !file.source.isEmpty, LibraryDisk.isThere(disk.blockURL(note.id, file.source)) else {
                var words = Block(.paragraph, RichText([.init("\(file.fileName) (this file wasn’t on the device)", [.italic])]), indent: block.indent)
                // In the same column.
                words.place = block.place
                return words
            }
            if places[file.source] == nil {
                let name = file.fileName as NSString, stem = name.deletingPathExtension, ending = name.pathExtension
                var unique = file.fileName, count = 1
                while !used.insert(unique.lowercased()).inserted {
                    count += 1
                    unique = ending.isEmpty ? "\(stem) \(count)" : "\(stem) \(count).\(ending)"
                }
                places[file.source] = "files/\(unique)"
            }
            return block
        }
        return (blocks, places)
    }
}

/// The system's pickers for files and videos. Neither reads what's chosen into memory.
@MainActor
final class FilePicker: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    /// Kept while a picker is up, as it doesn't keep this itself.
    private static var current: FilePicker?
    private let begin: () -> Void
    private let done: ([URL]) -> Void

    private init(begin: @escaping () -> Void = {}, done: @escaping ([URL]) -> Void) { (self.begin, self.done) = (begin, done) }

    @discardableResult
    static func present(_ controller: UIViewController) -> Bool {
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        top?.present(controller, animated: true)
        return top != nil
    }

    static func pickFiles(_ types: [UTType], then done: @escaping ([URL]) -> Void) {
        let owner = FilePicker(done: done), picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.allowsMultipleSelection = true
        picker.delegate = owner
        current = owner
        present(picker)
    }

    /// `begin` is called when some have been chosen, because fetching them from iCloud can take a while.
    static func pickVideos(begin: @escaping () -> Void, then done: @escaping ([URL]) -> Void) {
        var settings = PHPickerConfiguration()
        settings.filter = .videos
        settings.selectionLimit = 5
        // As it is, and not made over into another kind first.
        settings.preferredAssetRepresentationMode = .current
        let owner = FilePicker(begin: begin, done: done), picker = PHPickerViewController(configuration: settings)
        picker.delegate = owner
        current = owner
        present(picker)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Self.current = nil
        done(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        Self.current = nil
        guard !results.isEmpty else { return }
        begin()
        FileIntake.load(results.map(\.itemProvider), then: done)
    }
}
