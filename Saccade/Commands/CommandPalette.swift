import SwiftUI

/// Finds any note, folder or command by typing a few letters of it. Floats over everything, so it's the same in the library
/// and in every kind of note.
struct CommandPalette: View {
    let app: AppState
    private let items: PaletteItems
    @State private var query = ""
    @State private var sections: [PaletteSection] = []
    /// The row picked with the arrows or the pointer. Nothing until then, or once it's gone from the list.
    @State private var picked: PaletteItem.ID?
    /// Where the pointer was last seen. Rows that scroll beneath a still pointer shouldn't take the choice from the keyboard.
    @State private var pointer = CGPoint.zero
    @State private var showsKeys = Shortcut.hasKeyboard
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    init(app: AppState) {
        self.app = app
        items = PaletteItems(app: app)
        _sections = State(initialValue: items.sections(for: ""))
    }

    private var rows: [PaletteItem] { sections.flatMap(\.items) }
    /// The row Return runs. There always is one, unless nothing was found.
    private var chosen: PaletteItem.ID? { rows.contains { $0.id == picked } ? picked : rows.first?.id }

    var body: some View {
        GeometryReader { space in
            let isWide = space.size.width >= 600
            ZStack(alignment: .top) {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture { app.closePalette() }
                    .accessibilityLabel("Close")
                    .accessibilityAddTraits(.isButton)
                panel
                    .frame(maxWidth: 620)
                    .frame(maxHeight: isWide ? min(480, space.size.height * 0.8) : space.size.height - 16)
                    .fixedSize(horizontal: false, vertical: rows.count < 5)
                    .padding(.top, isWide ? space.size.height * 0.1 : 8)
                    .padding(.horizontal, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { app.closePalette() }
        // On a Mac the text field takes Esc for itself and only gives up the keyboard. A shortcut comes before it.
        .background { Button("Close") { app.closePalette() }.keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true) }
        .onAppear { isFocused = true }
    }

    /// Changes the list with the words, not after them, or it can be left a letter behind by someone who types fast.
    private var search: Binding<String> {
        Binding { query } set: { words in
            guard words != query else { return }
            query = words
            sections = items.sections(for: words)
            picked = nil
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            field
            Theme.hairline.frame(height: 1).accessibilityHidden(true)
            if rows.isEmpty {
                Text("Nothing found").kitText(.description, color: Theme.inkThree).frame(maxWidth: .infinity).padding(28)
            } else {
                list
            }
        }
        .clipShape(.rect(cornerRadius: 18))
        .kitFloating(radius: 18)
    }

    private var field: some View {
        HStack(spacing: 14) {
            KitIcon("magnifyingglass").foregroundStyle(Theme.inkThree)
            TextField(text: search, prompt: Text("Search notes and commands").foregroundStyle(Theme.inkThree)) { Text("Search notes and commands") }
                .textFieldStyle(.plain)
                // Larger than any of the kit's styles, as it's the one thing to do here.
                .font(.custom("Inter-Regular", size: 20, relativeTo: .title3))
                .foregroundStyle(Theme.ink)
                .focused($isFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                .onSubmit { if let item = rows.first(where: { $0.id == chosen }) { run(item) } else { isFocused = true } }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in step(1) }
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in step(-1) }
                .onKeyPress(.escape) { app.closePalette(); return .handled }
                .accessibilityIdentifier("paletteField")
            KitIconButton("Close", "xmark.circle.fill") { app.closePalette() }
        }
        .padding(.leading, 24)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 68)
    }

    private var list: some View {
        let chosen = chosen
        return ScrollViewReader { scroll in
            ScrollView {
                // Not lazy: a lazy one doesn’t redraw a row that stays from one search to the next, so it loses its highlight.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .kitText(.label, color: Theme.inkThree)
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items) { row($0, isChosen: $0.id == chosen) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.never)
            .onChange(of: chosen) { if let chosen { scroll.scrollTo(chosen) } }
            .onChange(of: query) { if let first = rows.first?.id { scroll.scrollTo(first, anchor: .bottom) } }
        }
    }

    private func row(_ item: PaletteItem, isChosen: Bool) -> some View {
        Button { run(item) } label: {
            face(item)
                .background(isChosen ? Theme.selected : .clear, in: .rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .id(item.id)
        .onContinuousHover(coordinateSpace: .global) { phase in
            guard case .active(let point) = phase, point != pointer else { return }
            // The first is only where it happened to be when the palette opened.
            if pointer != .zero { picked = item.id }
            pointer = point
        }
        .contextMenu {
            if let note = item.note, note.id != app.open?.note.id {
                NoteMenu(note: note, library: app.library, browser: app.browser) { app.closePalette(); app.library.toggleFavourite(note.id) } delete: { app.closePalette(); app.library.trash(note.id) }
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityValue(item.isOn ? "On" : "")
    }

    /// What a row shows: the detail at the far side, or under the title when the words are very large.
    private func face(_ item: PaletteItem) -> some View {
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 14) {
            icon(item)
            layout {
                Text(marked(item.title, style: .body)).kitText(.body).lineLimit(isLarge ? nil : 1).layoutPriority(1)
                if !isLarge { Spacer(minLength: 0) }
                if let detail = item.detail { Text(marked(detail, style: .detail)).kitText(.detail, color: Theme.inkThree).lineLimit(isLarge ? 2 : 1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.isOn { KitIcon("checkmark", size: 17).foregroundStyle(Theme.ink) }
            if showsKeys, let shortcut = item.shortcut { Text(shortcut.label).kitText(.detail, color: Theme.inkThree) }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 52)
    }

    @ViewBuilder private func icon(_ item: PaletteItem) -> some View {
        if let emoji = item.emoji {
            Text(emoji).kitText(.body).accessibilityHidden(true)
        } else {
            KitIcon(item.symbol).foregroundStyle(item.tint)
        }
    }

    /// The words with what was typed in semibold, to show why they're here.
    private func marked(_ words: String, style: KitText) -> AttributedString {
        var marked = AttributedString(words)
        for typed in query.split(whereSeparator: \.isWhitespace) {
            if let range = marked.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) {
                marked[range].font = Font.kit(style, weight: .semibold)
            }
        }
        return marked
    }

    private func step(_ by: Int) -> KeyPress.Result {
        let ids = rows.map(\.id)
        guard !ids.isEmpty else { return .handled }
        let index = ids.firstIndex { $0 == chosen } ?? (by > 0 ? -1 : 0)
        picked = ids[(index + by + ids.count) % ids.count]
        return .handled
    }

    /// The palette goes first, so the note has the keyboard back by the time the command needs it.
    private func run(_ item: PaletteItem) {
        app.closePalette()
        item.run()
    }
}
