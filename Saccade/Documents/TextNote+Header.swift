import Forme
import SwiftUI

/// The icon and cover above a document, and the template buttons in it.
extension TextNote {
    func offerHeader() {
        editor.offersHeader = true
        editor.coverSources = [
            BlockInsert("Photo library", symbol: "photo.on.rectangle") { [weak self] _ in self?.coverSource = .library },
            BlockInsert("Choose a file", symbol: "folder") { [weak self] _ in self?.coverSource = .file },
        ]
        editor.onEditTemplate = { [weak self] draft in Task { await self?.edit(draft) } }
    }

    /// Kept with the document's photos. The old one's file stays, in case this is undone.
    func setCover(_ data: Data) async {
        do {
            editor.cover = .picture(try await disk.addPhoto(data, note: note.id).name, position: 0.5)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func edit(_ draft: TemplateDraft) async {
        // Drawings in it are shown from their files.
        drawings.activate(nil)
        try? await drawings.save()
        draft.editor.onAddImage = { [weak self] in self?.templatePhotoSource = .library }
        draft.editor.onImageData = { [weak self, weak draft] data in Task { if let draft { await self?.addPhoto(data, to: draft) } } }
        template = draft
    }

    func addPhoto(_ data: Data, to draft: TemplateDraft) async {
        do {
            let photo = try await disk.addPhoto(data, note: note.id)
            draft.editor.insertImage(photo.name, size: photo.size)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Says when something couldn't be done.
struct NoteAlert: ViewModifier {
    let note: TextNote
    /// Another screen in front is saying it.
    var isCovered = false

    func body(content: Content) -> some View {
        content.kitDialog("Something went wrong", isPresented: Binding { note.errorMessage != nil && !isCovered } set: { if !$0 { note.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(note.errorMessage ?? "") }
    }
}
