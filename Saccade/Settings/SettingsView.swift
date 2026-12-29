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
            if isWide == true { wide } else if isWide == false { narrow } else { Theme.desk.ignoresSafeArea() }
        }
        // A sheet always calls itself compact, so its real width decides.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 600 } action: { isWide = $0 }
        .presentationSizing(.page)
        .libraryErrors(app.library)
    }

    private var narrow: some View {
        NavigationStack(path: path) {
            List(SettingsTab.shown) { tab in
                NavigationLink(value: tab) { label(tab) }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { done }
            .navigationDestination(for: SettingsTab.self) { tab in
                pane(tab).navigationTitle(tab.title).navigationBarTitleDisplayMode(.inline).toolbar { done }
            }
        }
    }

    private var wide: some View {
        let shown = app.settingsTab ?? .appearance
        return NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    ForEach(SettingsTab.shown) { tab in
                        Button { app.settingsTab = tab } label: {
                            label(tab)
                                .fontWeight(tab == shown ? .semibold : .regular)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                .background(tab == shown ? Theme.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                                .contentShape(.rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == shown ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(width: 230)
                Divider().ignoresSafeArea(edges: .bottom)
                // Each starts at its own top.
                pane(shown).id(shown).frame(maxWidth: .infinity)
            }
            .background(Theme.desk)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { done }
        }
    }

    private func label(_ tab: SettingsTab) -> some View {
        Label { Text(tab.title).foregroundStyle(Theme.ink) } icon: { Image(systemName: tab.symbol).foregroundStyle(Theme.accent).frame(width: 26) }
    }

    private var done: some ToolbarContent { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }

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

// MARK: - Appearance

private struct AppearanceSettings: View {
    @Bindable var preferences: Preferences
    @Bindable var library: Library
    let documentIsOpen: Bool

    var body: some View {
        Form {
            Section("App") {
                Picker("Theme", selection: $preferences.theme) { ForEach(AppTheme.allCases, id: \.self) { Text($0.label) } }
            }
            Section {
                Picker("Documents", selection: $preferences.documentTheme) { choices }
                Picker("New notebooks and whiteboards", selection: $library.paperTheme) { choices }
                Picker("Text size in documents", selection: $preferences.documentSize) { ForEach(DocumentSize.allCases, id: \.self) { Text($0.label) } }
                Toggle("Contents at the side of documents", isOn: $preferences.floatingContents)
            } header: { Text("Notes") } footer: {
                Text("Notebooks and whiteboards you already have keep their paper, which you can change from a note’s More menu. PDFs keep their own colours."
                     + (documentIsOpen ? " The document you have open changes size the next time you open it." : ""))
            }
        }
    }

    private var choices: some View { ForEach(NoteTheme.allCases, id: \.self) { Text($0.label) } }
}

// MARK: - New notes

private struct NewNoteSettings: View {
    @Bindable var library: Library

    var body: some View {
        Form {
            Section {
                Picker("Font", selection: $library.pageStyle.font) { ForEach(DocumentFont.allCases, id: \.self) { Text($0.title) } }
                Toggle("Small text", isOn: $library.pageStyle.isSmall)
                Toggle("Full width", isOn: $library.pageStyle.isWide)
            } header: { Text("Documents") } footer: {
                Text("Full width shows in windows with room for longer lines. Documents you already have keep their style, which you can change from a document’s More menu.")
            }
            Section("Paper") {
                Picker("Notebooks", selection: $library.paper.notebook) { papers }
                Picker("Whiteboards", selection: $library.paper.whiteboard) { papers }
            }
            Section {
                ForEach(Paper.allCases.filter { $0 != .plain }, id: \.self) { paper in
                    SpacingSlider(paper: paper, spacing: Binding { library.paper.spacing(paper) } set: { library.paper.setSpacing($0, for: paper) })
                }
                Button("Use the standard spacing") { for paper in Paper.allCases { library.paper.setSpacing(paper.standardSpacing, for: paper) } }
                    .disabled(Paper.allCases.allSatisfy { abs(library.paper.spacing($0) - $0.standardSpacing) < 0.05 })
            } header: { Text("Spacing") } footer: {
                Text("Sizes are those of an A4 page. Notes you already have never change by themselves.")
            }
        }
    }

    private var papers: some View { ForEach(Paper.allCases, id: \.self) { Text($0.label) } }
}

// MARK: - Drawing

private struct DrawingSettings: View {
    @Bindable var tools: ToolState

    var body: some View {
        Form {
            if !EditorModel.isMac {
                Section {
                    Toggle("Draw with finger", isOn: $tools.fingerDraws)
                } footer: {
                    Text(tools.fingerDraws ? "Scroll with two fingers while drawing." : "Only Apple Pencil draws. Your palm and fingers won’t leave marks.")
                }
            }
            Section {
                Toggle("Hold to neaten shapes", isOn: $tools.neatShapes)
            } footer: { Text("Draw a shape, then keep still before lifting.") }
            Section {
                Picker("Eraser removes", selection: $tools.erasesWholeStrokes) {
                    Text("Part of a stroke").tag(false)
                    Text("Whole strokes").tag(true)
                }
                Picker("Laser pointer fades after", selection: $tools.laserTime) {
                    ForEach(ToolState.laserTimes, id: \.self) { Text($0 == 1 ? "1 second" : "\(Int($0)) seconds").tag($0) }
                }
            } header: { Text("Tools") } footer: { Text("Tap a tool twice while drawing to change its colour and width.") }
        }
    }
}

// MARK: - Reading

private struct ReadingSettings: View {
    @AppStorage("readingMode") private var mode = ""
    @AppStorage("wpm") private var wordPace = 300
    @AppStorage("followPace") private var followPace = 220
    @AppStorage("skipsFurniture") private var skipsFurniture = true
    @AppStorage("readerFont") private var font = ReaderFont.sans
    @AppStorage("readerSize") private var size = 46.0

    var body: some View {
        Form {
            Section {
                Picker("Reading mode", selection: $mode) {
                    Text("Normal").tag("")
                    ForEach(ReadingMode.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
                }
                Toggle("Skip headers and page numbers", isOn: $skipsFurniture)
            } header: { Text("PDFs") } footer: {
                Text(ReadingMode(rawValue: mode).map { "\($0.summary). It starts when you press the reading button." } ?? "Read the page at your own pace.")
            }
            Section("Speed") {
                pace("Word by word", $wordPace)
                pace("Follow along", $followPace)
            }
            Section("Word by word") {
                sample
                Picker("Typeface", selection: $font) {
                    Text("Sans").tag(ReaderFont.sans)
                    Text("Serif").tag(ReaderFont.serif)
                }
                LabeledContent("Size") { Slider(value: $size, in: 28...84) { Text("Size") }.frame(maxWidth: 220) }
            }
        }
    }

    private func pace(_ title: String, _ wpm: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(wpm.wrappedValue) words a minute").monospacedDigit().foregroundStyle(Theme.quiet)
            }
            Slider(value: Binding { Double(wpm.wrappedValue) } set: { wpm.wrappedValue = Int($0 / 10) * 10 },
                   in: Double(Pacing.wpmRange.lowerBound)...Double(Pacing.wpmRange.upperBound)) { Text(title) }
        }
    }

    /// A word as it will look, with its fixed letter in red.
    private var sample: some View {
        let parts = Pacing.split("reading")
        return HStack(spacing: 0) {
            Text(parts.before)
            Text(parts.focus).foregroundStyle(Theme.fixation)
            Text(parts.after)
        }
        .font(Font(font.uiFont(size)))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity)
        .frame(height: 104)
        .accessibilityHidden(true)
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    private struct Row: Identifiable {
        let title: String, keys: String
        var id: String { title + keys }
    }

    private static let groups: [AppAction.Group] = [.app, .create, .go, .note, .page, .tools, .reading, .document]

    var body: some View {
        Form {
            Section {
                KeyRow(title: "Search and commands", keys: AppAction.palette.shortcut?.label ?? "")
            } footer: {
                Text(EditorModel.isMac ? "Finds any note, folder or command by name, so it’s the only shortcut you need to remember."
                     : "Finds any note, folder or command by name. Shortcuts need a keyboard. Hold ⌘ to see the ones you can use.")
            }
            ForEach(Self.groups, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(AppAction.all(in: group).filter { $0 != .palette && $0.shortcut != nil }, id: \.self) { KeyRow(title: $0.title, keys: $0.shortcut?.label ?? "") }
                }
            }
            Section("Writing a document") {
                ForEach(FormatMenu.entries.filter { $0.shortcut != nil }, id: \.shortcut) { KeyRow(title: $0.title, keys: $0.shortcut?.label ?? "") }
            }
        }
    }
}

private struct KeyRow: View {
    let title: String, keys: String

    var body: some View {
        LabeledContent(title) { KeyCaps(label: keys) }.accessibilityElement(children: .combine)
    }
}

// MARK: - Sync

private struct SyncSettings: View {
    let library: Library
    /// It would be left behind in the old folder.
    let noteIsOpen: Bool
    @State private var picking = false
    @State private var working = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Notes are stored", value: library.usesChosenFolder ? "In your sync folder" : "On this device only")
                if library.usesChosenFolder { LabeledContent("Folder", value: library.folderName) }
                LabeledContent("Notes", value: library.active.count.formatted())
            }
            Section {
                Button(library.usesChosenFolder ? "Choose a different folder" : "Choose a sync folder") { picking = true }
                if library.usesChosenFolder { Button("Stop syncing on this device") { run { await library.useThisDevice() } } }
            } footer: {
                Text(noteIsOpen ? "Close the note you have open to change where notes are stored."
                     : "Pick iCloud Drive on each of your devices. Your notes are copied into a Saccade folder there and stay in step. Originals are left where they are.")
            }
            .disabled(noteIsOpen)
            if working { ProgressView("Copying notes") }
        }
        .disabled(working)
        .interactiveDismissDisabled(working)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { run { await library.useFolder(url) } }
        }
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
        Form {
            Section { LabeledContent("Version", value: version) }
            Section {
                Button("Open the two-minute guide") {
                    app.showsSettings = false
                    app.actions.openGuide()
                }
            } footer: { Text("A short PDF to practise reading and marking up on. It’s added to your library.") }
        }
    }
}
