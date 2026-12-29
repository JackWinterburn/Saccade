import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// Shows and hides the sidebar beside an open note. Nil where there's no room for it.
    @Entry var notesSidebar: Binding<Bool>?
    /// How far the note has still to go, while the sidebar comes and goes. What floats over it stretches by as much, to keep to
    /// the window's edge.
    @Entry var noteSlide: CGFloat = 0
}

/// The way back to the library, and the note's title. Used by every kind of note.
struct TitleBar: View {
    let title: String
    let rename: (String) -> Void
    /// The title is done with, so the keyboard should go back to the note.
    let onDone: () -> Void
    let onBack: () -> Void
    @State private var typed = ""
    @FocusState private var isFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.notesSidebar) private var sidebar

    var body: some View {
        HStack(spacing: 2) {
            BarButton("Library", "chevron.left") {
                rename(typed)
                isFocused = false
                onBack()
            }
            // Once it's there, it has a button of its own.
            if let sidebar, !sidebar.wrappedValue { BarButton("Show sidebar", "sidebar.left") { sidebar.wrappedValue = true }.padding(.trailing, 6) }
            TextField("Title", text: $typed)
                .textFieldStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { isFocused = false }
                .onChange(of: isFocused) { _, focused in
                    guard !focused else { return }
                    rename(typed)
                    typed = title
                    onDone()
                }
                .frame(maxWidth: 260)
                .fixedSize(horizontal: sizeClass == .regular, vertical: false)
                .padding(.trailing, 14)
        }
        .padding(4)
        .floatingBar()
        // It can also change on another device.
        .onChange(of: title, initial: true) { if !isFocused { typed = title } }
    }
}

enum PhotoSource { case library, file }

struct PhotoMenu: View {
    @Binding var source: PhotoSource?

    var body: some View {
        Menu {
            Button("Photo library", systemImage: "photo.on.rectangle") { source = .library }
            Button("Choose a file", systemImage: "folder") { source = .file }
        } label: { BarIcon(symbol: "photo.badge.plus") }
            .accessibilityLabel("Add a photo")
    }
}

extension View {
    /// Shows the picker for whichever source is set, and hands over the photo chosen.
    func picksPhotos(from source: Binding<PhotoSource?>, add: @escaping (Data) async -> Void, onError: @escaping (String) -> Void) -> some View {
        modifier(PhotoPicking(source: source, add: add, onError: onError))
    }
}

private struct PhotoPicking: ViewModifier {
    @Binding var source: PhotoSource?
    let add: (Data) async -> Void
    let onError: (String) -> Void
    @State private var picked: PhotosPickerItem?

    private func shows(_ one: PhotoSource) -> Binding<Bool> { Binding { source == one } set: { if !$0, source == one { source = nil } } }

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: shows(.library), selection: $picked, matching: .images)
            .fileImporter(isPresented: shows(.file), allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                Task { await add(from: url) }
            }
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await add(data)
                    } else {
                        onError("That photo couldn’t be loaded. If it’s stored in iCloud, check your connection and try again.")
                    }
                }
            }
    }

    private func add(from url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Check the size first, so a huge file is never read into memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > PhotoLimit.bytes {
            return onError(LibraryError.photoTooLarge(size).localizedDescription)
        }
        guard let data = try? Data(contentsOf: url) else { return onError(LibraryError.notAPhoto.localizedDescription) }
        await add(data)
    }
}
