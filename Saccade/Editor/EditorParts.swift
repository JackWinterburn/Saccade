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

/// The way back to the library, and the note's title, which is pressed to rename it. Used by every kind of note.
struct TitleBar: View {
    let title: String
    let rename: (String) -> Void
    /// The title is done with, so the keyboard should go back to the note.
    let onDone: () -> Void
    let onBack: () -> Void
    @State private var typed = ""
    @State private var isRenaming = false
    @FocusState private var isFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.notesSidebar) private var sidebar

    var body: some View {
        HStack(spacing: 2) {
            KitIconButton("Library", "chevron.left") {
                rename(typed)
                isFocused = false
                onBack()
            }
            // Once it's there, it has a button of its own.
            if let sidebar, !sidebar.wrappedValue { KitIconButton("Show sidebar", "sidebar.left") { sidebar.wrappedValue = true }.padding(.trailing, 6) }
            if isRenaming { field } else { name }
        }
        .padding(4)
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onChange(of: isFocused) { _, focused in
            guard !focused, isRenaming else { return }
            isRenaming = false
            rename(typed)
            typed = title
            onDone()
        }
        // It can also change on another device.
        .onChange(of: title, initial: true) { if !isFocused { typed = title } }
    }

    private var name: some View {
        TitleWidth(hugs: sizeClass == .regular) {
            Button {
                typed = title
                isRenaming = true
            } label: {
                Text(title)
                    .kitText(.section)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityHint("Renames the note")
        }
    }

    private var field: some View {
        TitleWidth(hugs: sizeClass == .regular) {
            TextField("Title", text: $typed)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { isFocused = false }
                .kitFieldLook(isFocused: isFocused)
                .onAppear { isFocused = true }
        }
    }
}

/// The width of a title in a bar: its own where it hugs, never much, and less where the buttons beside it need the room.
/// A title of a fixed size pushed the bar, and the whole screen with it, past the window's edges.
struct TitleWidth: Layout {
    var hugs: Bool

    private func width(_ proposal: ProposedViewSize, _ view: LayoutSubview) -> CGFloat {
        let ideal = hugs ? view.sizeThatFits(.unspecified).width : .infinity
        return min(ideal, proposal.width ?? 260, 260)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        return view.sizeThatFits(ProposedViewSize(width: width(proposal, view), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Fades the tool bars out of the way of the pen, and brings them back a moment after it lifts.
@MainActor @Observable final class BarFade {
    private(set) var isFaded = false
    @ObservationIgnored private var unfading: Task<Void, Never>?

    func began() {
        unfading?.cancel()
        unfading = nil
        isFaded = true
    }

    /// The bars come back a moment later, so they don't flicker between letters. Safe to call more than once.
    func ended() {
        guard isFaded, unfading == nil else { return }
        unfading = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            isFaded = false
            unfading = nil
        }
    }
}

extension View {
    /// Faint while a stroke is drawn, but still taking taps. Not with VoiceOver or Reduce Motion on.
    func fadesWhileDrawing(_ fade: BarFade) -> some View { modifier(FadesWhileDrawing(fade: fade)) }
}

private struct FadesWhileDrawing: ViewModifier {
    let fade: BarFade
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver

    func body(content: Content) -> some View {
        let isFaded = fade.isFaded && !reducesMotion && !usesVoiceOver
        content.opacity(isFaded ? 0.25 : 1).animation(.easeOut(duration: 0.15), value: isFaded)
    }
}

/// The line between groups of things in a bar.
struct BarDivider: View {
    var body: some View { Theme.hairline.frame(width: 1, height: 24).padding(.horizontal, 4).accessibilityHidden(true) }
}

/// Puts down what's in hand.
struct BarDone: View {
    let action: () -> Void

    var body: some View { Button("Done", action: action).buttonStyle(.kit(.main)) }
}

/// A button in a bar that says what it does in words.
struct BarWord: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                KitIcon(icon)
                Text(title)
            }
        }
        .buttonStyle(.kit(.quiet))
    }
}

enum PhotoSource { case library, file }

struct PhotoMenu: View {
    @Binding var source: PhotoSource?

    var body: some View {
        KitMenu {
            Button("Photo library", kit: "photo.on.rectangle") { source = .library }
            Button("Choose a file", kit: "folder") { source = .file }
        } label: { KitIconFace(icon: "photo.badge.plus") }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityLabel("Add a photo")
            .help("Add a photo")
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
