import Forme
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance, notes, drawing, reading, shortcuts, sync, assistant, about

    /// AI apps can only reach the one on a Mac.
    static let shown = allCases.filter { tab in
        #if targetEnvironment(macCatalyst)
        true
        #else
        tab != .assistant
        #endif
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .notes: "New notes"
        case .drawing: "Drawing"
        case .reading: "Reading"
        case .shortcuts: "Keyboard shortcuts"
        case .sync: "Sync"
        case .assistant: "AI apps"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "circle.lefthalf.filled"
        case .notes: "square.and.pencil"
        case .drawing: "pencil.tip"
        case .reading: "book"
        case .shortcuts: "keyboard"
        case .sync: "arrow.triangle.2.circlepath.icloud"
        case .assistant: "sparkles"
        case .about: "info.circle"
        }
    }
}

/// Everything there is to choose. Sections sit beside their contents where there's room, and lead to them on an iPhone.
struct SettingsView: View {
    @Bindable var app: AppState
    /// Those of the open note, if there is one, so that changes show in it straight away.
    @State private var tools: ToolState
    @State private var isWide: Bool?
    @Environment(\.dismiss) private var dismiss

    init(app: AppState) {
        self.app = app
        _tools = State(initialValue: app.model?.tools ?? app.document?.drawings.tools ?? ToolState())
    }

    private var path: Binding<[SettingsTab]> { Binding { app.settingsTab.map { [$0] } ?? [] } set: { app.settingsTab = $0.last } }

    var body: some View {
        Group {
            if isWide == true { wide } else if isWide == false { narrow } else { Theme.paper.ignoresSafeArea() }
        }
        // A sheet always calls itself compact, so its real width decides.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 600 } action: { isWide = $0 }
        .presentationSizing(.page)
        .libraryErrors(app.library)
    }

    private var narrow: some View {
        NavigationStack(path: path) {
            KitSheet("Settings", done: ("Done", true, { dismiss() })) {
                KitForm {
                    KitSection {
                        ForEach(SettingsTab.shown) { tab in
                            KitRow(tab.title, icon: tab.symbol, chevron: true) { app.settingsTab = tab }
                        }
                    }
                }
            }
            .kitHidesBar()
            .navigationDestination(for: SettingsTab.self) { tab in destination(tab).kitHidesBar() }
        }
    }

    /// A pane on a screen of its own, with the way back.
    private func destination(_ tab: SettingsTab) -> some View {
        VStack(spacing: 0) {
            KitHeader(tab.title, back: ("Settings", { app.settingsTab = nil })) {
                Button("Done") { dismiss() }.buttonStyle(.kit(.main)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            pane(tab)
        }
        .background(Theme.paper)
        .accessibilityAction(.escape) { app.settingsTab = nil }
    }

    private var wide: some View {
        let shown = app.settingsTab ?? .appearance
        return KitSheet("Settings", done: ("Done", true, { dismiss() })) {
            HStack(spacing: 0) {
                // Scrolls when very large text makes the list taller than the sheet.
                ScrollView { tabs(shown: shown) }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: 230)
                Theme.hairline.frame(width: 1).ignoresSafeArea(edges: .bottom).accessibilityHidden(true)
                // Each starts at its own top.
                pane(shown).id(shown).frame(maxWidth: .infinity)
            }
        }
    }

    private func tabs(shown: SettingsTab) -> some View {
        VStack(spacing: 2) {
            ForEach(SettingsTab.shown) { tab in
                Button { app.settingsTab = tab } label: { TabFace(tab: tab, isShown: tab == shown) }
                    .buttonStyle(KitBareStyle(radius: 10))
                    .accessibilityAddTraits(tab == shown ? .isSelected : [])
            }
        }
        .padding(12)
    }

    @ViewBuilder private func pane(_ tab: SettingsTab) -> some View {
        switch tab {
        case .appearance: AppearanceSettings(preferences: app.preferences, library: app.library, documentIsOpen: app.document != nil)
        case .notes: NewNoteSettings(library: app.library)
        case .drawing: DrawingSettings(tools: tools)
        case .reading: ReadingSettings()
        case .shortcuts: ShortcutSettings()
        case .sync: SyncSettings(library: app.library, noteIsOpen: app.open != nil)
        case .assistant: AssistantSettings(assistant: app.assistant, library: app.library)
        case .about: AboutSettings(app: app)
        }
    }
}

private struct TabFace: View {
    let tab: SettingsTab
    let isShown: Bool

    var body: some View {
        HStack(spacing: 12) {
            KitIcon(tab.symbol)
            Text(tab.title)
                .font(.kit(.body, weight: isShown ? .semibold : .regular))
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(isShown ? Theme.selected : .clear, in: .rect(cornerRadius: 10))
        .contentShape(.rect(cornerRadius: 10))
    }
}

/// Segments with their name above, as they show none of their own.
private struct NamedSegments<Value: Hashable>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let options: [Value]
    private let name: (Value) -> String

    init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [Value], name: @escaping (Value) -> String) {
        (self.title, self.options, self.name) = (title, options, name)
        _selection = selection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).kitText(.body).accessibilityHidden(true)
            KitSegments(title, selection: $selection, options: options, name: name)
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @Bindable var preferences: Preferences
    @Bindable var library: Library
    let documentIsOpen: Bool
    @AppStorage("toolNames") private var toolNames = false

    private var footer: String {
        "Notebooks and whiteboards you already have keep their paper, which you can change from a note’s More menu. PDFs keep their own colours."
            + (documentIsOpen ? " The document you have open changes size the next time you open it." : "")
    }

    var body: some View {
        KitForm {
            KitSection("App") {
                NamedSegments("Theme", selection: $preferences.theme, options: AppTheme.allCases) { $0.label }
                Toggle(isOn: $toolNames) {
                    Text("Names on tools")
                    Text("Shows each tool’s name under its icon")
                }
            }
            KitSection("Notes", footer: LocalizedStringKey(footer)) {
                NamedSegments("Documents", selection: $preferences.documentTheme, options: NoteTheme.allCases) { $0.label }
                NamedSegments("New notebooks and whiteboards", selection: $library.paperTheme, options: NoteTheme.allCases) { $0.label }
                NamedSegments("Text size in documents", selection: $preferences.documentSize, options: DocumentSize.allCases) { $0.label }
                Toggle("Contents at the side of documents", isOn: $preferences.floatingContents)
            }
        }
        .toggleStyle(.kit)
    }
}

// MARK: - New notes

private struct NewNoteSettings: View {
    @Bindable var library: Library

    var body: some View {
        KitForm {
            KitSection("Documents", footer: "Full width shows in windows with room for longer lines. Documents you already have keep their style, which you can change from a document’s More menu.") {
                NamedSegments("Font", selection: $library.pageStyle.font, options: DocumentFont.allCases) { $0.title }
                Toggle("Small text", isOn: $library.pageStyle.isSmall)
                Toggle("Full width", isOn: $library.pageStyle.isWide)
            }
            KitSection("Paper") {
                KitChoice("Notebooks", selection: $library.paper.notebook, options: Paper.allCases) { $0.label }
                KitChoice("Whiteboards", selection: $library.paper.whiteboard, options: Paper.allCases) { $0.label }
            }
            spacing
        }
        .toggleStyle(.kit)
    }

    private var spacing: some View {
        KitSection("Spacing", footer: "Sizes are those of an A4 page. Notes you already have never change by themselves.") {
            ForEach(Paper.allCases.filter { $0 != .plain }, id: \.self) { paper in
                SpacingSlider(paper: paper, spacing: Binding { library.paper.spacing(paper) } set: { library.paper.setSpacing($0, for: paper) })
            }
            Button("Use the standard spacing") { for paper in Paper.allCases { library.paper.setSpacing(paper.standardSpacing, for: paper) } }
                .buttonStyle(.kit())
                .disabled(Paper.allCases.allSatisfy { abs(library.paper.spacing($0) - $0.standardSpacing) < 0.05 })
        }
    }
}

// MARK: - Drawing

private struct DrawingSettings: View {
    @Bindable var tools: ToolState

    var body: some View {
        KitForm {
            if !EditorModel.isMac {
                KitSection(footer: tools.fingerDraws ? "Scroll with two fingers while drawing." : "Only Apple Pencil draws. Your palm and fingers won’t leave marks.") {
                    Toggle("Draw with finger", isOn: $tools.fingerDraws)
                }
            }
            KitSection(footer: "Draw a shape, then keep still before lifting.") {
                Toggle("Hold to neaten shapes", isOn: $tools.neatShapes)
            }
            KitSection("Tools", footer: "Tap a tool twice while drawing to change its colour and width.") {
                NamedSegments("Eraser removes", selection: $tools.erasesWholeStrokes, options: [false, true]) { $0 ? "Whole strokes" : "Part of a stroke" }
                NamedSegments("Laser pointer fades after", selection: $tools.laserTime, options: ToolState.laserTimes) { $0 == 1 ? "1 second" : "\(Int($0)) seconds" }
            }
        }
        .toggleStyle(.kit)
    }
}

// MARK: - Reading

private struct ReadingSettings: View {
    @AppStorage("readingMode") private var mode = ""
    @AppStorage("wpm") private var wordPace = 200
    @AppStorage("followPace") private var followPace = 220
    @AppStorage("skipsFurniture") private var skipsFurniture = true
    @AppStorage("readerFont") private var font = ReaderFont.sans
    @AppStorage("readerSize") private var size = 46.0
    @AppStorage("letterMark") private var letterMark = LetterMark.both
    @AppStorage("showsSentence") private var showsSentence = true
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColour

    /// Empty is reading normally.
    private static let modes = [""] + ReadingMode.allCases.map(\.rawValue)

    private var footer: String {
        ReadingMode(rawValue: mode).map { "\($0.summary). It starts when you press the reading button." } ?? "Read the page at your own pace."
    }

    var body: some View {
        KitForm {
            KitSection("PDFs", footer: LocalizedStringKey(footer)) {
                NamedSegments("Reading mode", selection: $mode, options: Self.modes) { ReadingMode(rawValue: $0)?.name ?? "Normal" }
                Toggle("Skip headers and page numbers", isOn: $skipsFurniture)
            }
            KitSection("Speed") {
                pace("Word by word", $wordPace)
                pace("Follow along", $followPace)
            }
            wordByWord
        }
        .toggleStyle(.kit)
    }

    private var wordByWord: some View {
        KitSection("Word by word") {
            sample
            NamedSegments("Typeface", selection: $font, options: ReaderFont.allCases) { $0 == .sans ? "Sans" : "Serif" }
            KitSlider("Word size", value: $size, in: 28...84, step: 1) { "\(Int($0.rounded())) pt" }
            NamedSegments("Show the letter with", selection: $letterMark, options: LetterMark.allCases) { $0.label }
            Toggle("Show the sentence", isOn: $showsSentence)
        }
    }

    private func pace(_ title: LocalizedStringKey, _ wpm: Binding<Int>) -> some View {
        let value: Binding<Double> = Binding { Double(wpm.wrappedValue) } set: { wpm.wrappedValue = Int($0 / 10) * 10 }
        let range = Double(Pacing.wpmRange.lowerBound)...Double(Pacing.wpmRange.upperBound)
        return KitSlider(title, value: value, in: range, step: 10) { "\(Int($0)) words a minute" }
    }

    /// A word as it will look, with its fixed letter marked.
    private var sample: some View {
        let parts = Pacing.split("reading")
        let colour = letterMark == .line ? Theme.ink : Theme.red
        // The line is there too for anyone who can't go by colour, as in the reader.
        let isUnderlined = letterMark != .red || withoutColour
        let drop = CGFloat(size) * 0.08
        return HStack(spacing: 0) {
            Text(parts.before)
            Text(parts.focus)
                .foregroundStyle(colour)
                .overlay(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                    if isUnderlined { colour.frame(height: 3).alignmentGuide(.firstTextBaseline) { _ in -drop } }
                }
            Text(parts.after)
        }
        .font(Font(font.uiFont(size)))
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, minHeight: 104)
        .accessibilityHidden(true)
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    private static let groups: [AppAction.Group] = [.app, .create, .go, .note, .page, .tools, .reading, .document]

    var body: some View {
        KitForm {
            KitSection(footer: EditorModel.isMac ? "Finds any note, folder or command by name, so it’s the only shortcut you need to remember."
                       : "Finds any note, folder or command by name. Shortcuts need a keyboard. Hold ⌘ to see the ones you can use.") {
                KeyRow(title: "Search and commands", keys: AppAction.palette.shortcut?.label ?? "")
            }
            ForEach(Self.groups, id: \.self) { group in actions(group) }
            KitSection("Writing a document") {
                ForEach(FormatMenu.entries.filter { $0.shortcut != nil }, id: \.shortcut) { KeyRow(title: $0.title, keys: $0.shortcut?.label ?? "") }
            }
        }
    }

    private func actions(_ group: AppAction.Group) -> some View {
        KitSection(LocalizedStringKey(group.rawValue)) {
            ForEach(AppAction.all(in: group).filter { $0 != .palette && $0.shortcut != nil }, id: \.self) { KeyRow(title: $0.title, keys: $0.shortcut?.label ?? "") }
        }
    }
}

private struct KeyRow: View {
    let title: String, keys: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                words.fixedSize()
                Spacer(minLength: 0)
                KeyCaps(label: keys)
            }
            VStack(alignment: .leading, spacing: 4) {
                words
                KeyCaps(label: keys)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var words: some View { Text(title).kitText(.body) }
}

// MARK: - Sync

private struct SyncSettings: View {
    let library: Library
    /// It would be left behind in the old folder.
    let noteIsOpen: Bool
    @State private var picking = false
    @State private var working = false

    var body: some View {
        KitForm {
            KitSection {
                KitRow("Notes are stored", detail: library.usesChosenFolder ? "In your sync folder" : "On this device only")
                if library.usesChosenFolder { KitRow("Folder", detail: library.folderName) }
                KitRow("Notes", detail: library.active.count.formatted())
            }
            folder.disabled(noteIsOpen)
            if working { busy }
        }
        .disabled(working)
        .interactiveDismissDisabled(working)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { run { await library.useFolder(url) } }
        }
    }

    private var folder: some View {
        KitSection(footer: noteIsOpen ? "Close the note you have open to change where notes are stored."
                   : "Pick iCloud Drive on each of your devices. Your notes are copied into a Saccade folder there and stay in step. Originals are left where they are.") {
            Button(library.usesChosenFolder ? "Choose a different folder" : "Choose a sync folder") { picking = true }
                .buttonStyle(.kit())
            if library.usesChosenFolder { Button("Stop syncing on this device") { run { await library.useThisDevice() } }.buttonStyle(.kit()) }
        }
    }

    private var busy: some View {
        HStack(spacing: 12) {
            KitBusy().foregroundStyle(Theme.ink)
            Text("Copying notes").kitText(.body)
        }
        .accessibilityElement(children: .combine)
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}

// MARK: - About

private struct AboutSettings: View {
    let app: AppState

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        KitForm {
            KitSection {
                KitRow("Version", detail: version)
                KitRow("Typefaces", detail: "Inter, Source Serif 4 and JetBrains Mono, under the SIL Open Font License 1.1")
            }
            KitSection(footer: "A short PDF to practise reading and marking up on. It’s added to your library.") {
                Button("Open the two-minute guide") {
                    app.showsSettings = false
                    app.actions.openGuide()
                }
                .buttonStyle(.kit())
            }
        }
    }
}
