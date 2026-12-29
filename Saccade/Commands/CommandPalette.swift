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
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.quiet).accessibilityHidden(true)
                TextField("Search notes and commands", text: search)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.go)
                    .onSubmit { if let item = rows.first(where: { $0.id == chosen }) { run(item) } else { isFocused = true } }
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in step(1) }
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in step(-1) }
                    .onKeyPress(.escape) { app.closePalette(); return .handled }
                    .accessibilityIdentifier("paletteField")
                BarButton("Close", "xmark.circle.fill", size: 34) { app.closePalette() }.foregroundStyle(Theme.quiet)
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .frame(height: 54)
            Divider()
            if rows.isEmpty {
                Text("Nothing found").foregroundStyle(Theme.quiet).frame(maxWidth: .infinity).padding(28)
            } else {
                list
            }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.hairline.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 30, y: 12)
    }

    private var list: some View {
        let chosen = chosen
        return ScrollViewReader { scroll in
            ScrollView {
                // Not lazy: a lazy one doesn’t redraw a row that stays from one search to the next, so it loses its highlight.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.quiet)
                            .padding(.horizontal, 12)
                            .padding(.top, 12)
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
            HStack(spacing: 12) {
                Group { if let emoji = item.emoji { Text(emoji) } else { Image(systemName: item.symbol).foregroundStyle(item.tint) } }.font(.body).frame(width: 24).accessibilityHidden(true)
                Text(item.title).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                if let detail = item.detail { Text(detail).font(.subheadline).foregroundStyle(Theme.quiet).lineLimit(1) }
                Spacer(minLength: 4)
                if item.isOn { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityLabel("On") }
                if showsKeys, let shortcut = item.shortcut { KeyCaps(label: shortcut.label) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(isChosen ? Theme.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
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
