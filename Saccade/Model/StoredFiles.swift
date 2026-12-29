import Forme
import Foundation

enum FileLimit {
    /// Files larger than this are added only once someone has said so, because of the room they take on every device.
    static let asks = 250_000_000
    /// Left free on the device.
    static let spare = 300_000_000
}

/// Files kept with a document, in the same folder as its photos. A film can be bigger than the memory, so these are always
/// copied by the system from one file to another, never read in. On one disk that takes no time and no room.
extension LibraryDisk {
    /// Keeps a copy of a file with the note, under a name nothing else has, and gives that name.
    nonisolated func keepFile(_ url: URL, note id: UUID) async throws -> String {
        // Away from the queue, or a copy that takes a minute would hold up saving for as long.
        try await Task.detached(priority: .userInitiated) { [self] in
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            let size = try Self.size(of: url)
            if let room = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage, room > 0, Int64(size) + Int64(FileLimit.spare) > room {
                throw LibraryError.noRoom(size)
            }
            let name = "\(UUID().uuidString).\(Self.ending(url.pathExtension))"
            try Self.copy(url, to: photoURL(id, name), presenter: presenter)
            return name
        }.value
    }

    /// Copies a file from another note's folder, keeping its name.
    nonisolated func copyFile(at url: URL, as name: String, note id: UUID) async throws {
        try await Task.detached { [self] in try Self.copy(url, to: photoURL(id, name), presenter: presenter) }.value
    }

    /// In bytes. Fails for a folder, or something made of several files, which couldn't be kept as one.
    nonisolated static func size(of url: URL) throws -> Int {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let facts = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard facts.isRegularFile == true else { throw LibraryError.notAFile }
        return facts.fileSize ?? 0
    }

    /// The end of a name says what a file is. Every one has to have one, and "ink" is what drawings have.
    nonisolated static func ending(_ given: String) -> String {
        let ending = given.lowercased()
        return ending.isEmpty || ending.count > 12 || ending == "ink" || !ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? "bin" : ending
    }

    /// Copies next to where it's going first, and then moves it there, so half a file is never mistaken for a whole one. Waits
    /// for one that has to come from iCloud.
    nonisolated static func copy(_ source: URL, to target: URL, presenter: NSFilePresenter? = nil) throws {
        let files = FileManager.default, coordinator = NSFileCoordinator(filePresenter: presenter)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let holder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? files.removeItem(at: holder) }
        let copy = holder.appending(path: target.lastPathComponent)
        var result: Result<Void, Error> = .failure(CocoaError(.fileReadUnknown)), failure: NSError?
        coordinator.coordinate(readingItemAt: source, options: [], error: &failure) { url in result = Result { try files.copyItem(at: url, to: copy) } }
        if let failure { throw failure }
        try result.get()
        coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: &failure) { url in
            result = Result {
                if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
                try files.moveItem(at: copy, to: url)
            }
        }
        if let failure { throw failure }
        try result.get()
    }

    /// Here, or in iCloud with only a stand-in here so far.
    nonisolated static func isThere(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: standIn(url).path)
    }

    private nonisolated static func standIn(_ url: URL) -> URL { url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).icloud") }

    /// The names of the files in a folder, those that are still in iCloud included.
    nonisolated static func fileNames(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { name in
            guard name.hasPrefix(".") else { return name }
            return name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : nil
        }
    }

    /// Whether one of a document's files can be used now.
    nonisolated func state(of source: String, note id: UUID) -> BlockFileState {
        guard !source.isEmpty else { return .missing }
        let url = blockURL(id, source)
        if let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus { return status == .notDownloaded ? .away : .ready }
        if FileManager.default.fileExists(atPath: url.path) { return .ready }
        if Self.isThere(url) { return .away }
        // In a folder that syncs, it may yet come.
        return isPrivate ? .missing : .unsynced
    }

    nonisolated func download(_ source: String, note id: UUID) { try? FileManager.default.startDownloadingUbiquitousItem(at: blockURL(id, source)) }
}
