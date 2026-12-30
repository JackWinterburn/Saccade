#if DEBUG
import SwiftUI

/// Every part in every state, shown instead of the app when launched with `-kitGallery YES`.
///
/// For screenshots, `-kitGalleryAt <section>` starts scrolled to a section, and `-kitGalleryOpen menu`, `dialog`, `rename`
/// or `sheet` starts with that open.
struct KitGallery: View {
    @State private var isOn = true
    @State private var isOff = false
    @State private var width = 5.0
    @State private var spacing = 8
    @State private var mode = "Pages"
    @State private var longMode = "Word by word"
    @State private var paper = "Ruled"
    @State private var color: FolderColor? = .purple
    @State private var name = "University"
    @State private var address = "saccade"
    @State private var search = ""
    @FocusState private var isSearching: Bool
    @State private var said = "Nothing chosen yet"
    @State private var showsSheet = false
    @State private var asksDelete = false
    @State private var asksName = false
    @State private var newName = "Week 10"
    @State private var folder: String?
    @State private var menu = KitMenuModel()
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .footnote) private var swatch: CGFloat = 76

    var body: some View {
        ScrollViewReader { scroll in
            KitForm {
                KitHeader("Design kit", subtitle: said) {
                    KitIconButton("Search", "magnifyingglass", shortcut: "⌘F") { said = "Search" }
                    KitMenu("New", icon: "plus") { menuItems }.buttonStyle(.kit(.main))
                        .modifier(KitMenuPopover(menu: menu) { menuItems })
                }
                colours.id("colours")
                type.id("type")
                surfaces.id("surfaces")
                buttons.id("buttons")
                icons.id("icons")
                switches.id("switches")
                sliders.id("sliders")
                choosing.id("choosing")
                fields.id("fields")
                menus.id("menus")
                messages.id("messages")
                progress.id("progress")
                empty.id("empty")
                rows.id("rows")
            }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                if let section = UserDefaults.standard.string(forKey: "kitGalleryAt") { scroll.scrollTo(section, anchor: .top) }
                switch UserDefaults.standard.string(forKey: "kitGalleryOpen") {
                case "menu": menu.open()
                case "dialog": asksDelete = true
                case "rename": asksName = true
                case "sheet": showsSheet = true
                default: break
                }
            }
        }
        .sheet(isPresented: $showsSheet) {
            KitSheet("A sheet", cancel: { showsSheet = false }, done: ("Done", !name.isEmpty, { showsSheet = false })) {
                KitForm {
                    KitSection("Folder") { KitField("Folder name", text: $name, problem: name.isEmpty ? "Give it a name" : nil) }
                    Button("Ask from a sheet", kit: "trash") { asksDelete = true }.buttonStyle(.kit())
                }
            }
            .kitDialog("Delete “\(newName)”?", isPresented: Binding { showsSheet && asksDelete } set: { asksDelete = $0 }) { deleteChoices } message: { deleteWarning }
        }
        .kitDialog("Delete “\(newName)”?", isPresented: Binding { !showsSheet && asksDelete } set: { asksDelete = $0 }) { deleteChoices } message: { deleteWarning }
        .kitDialog("Rename", isPresented: $asksName, presenting: newName) { old in
            TextField("Title", text: $newName)
            Button("Rename") { said = "Renamed \(old)" }
            Button("Cancel", role: .cancel) { said = "Cancelled" }
        }
    }

    @ViewBuilder private var deleteChoices: some View {
        Button("Delete everything", role: .destructive) { said = "Deleted everything" }
        Button("Keep the notes") { said = "Kept the notes" }
        Button("Cancel", role: .cancel) { said = "Cancelled" }
    }

    private var deleteWarning: some View { Text("It holds 2 notes. You can keep them in Unsorted, or delete them too.") }

    @ViewBuilder private var menuItems: some View {
        Button("Open a sheet", kit: "square.and.pencil") { showsSheet = true }.kitShortcut("⌘N")
        Button("Ask to delete", kit: "trash") { asksDelete = true }.kitShortcut("⇧⌘D")
        Button { asksName = true } label: {
            Label("Rename", kit: "pencil")
            Text("In a dialog with a field")
        }
        Button("Off for now", kit: "nosign") {}.disabled(true)
        Divider()
        Toggle(isOn: $isOn) { Label("Add to Favourites", kit: "star") }
        KitSubmenu("Move to a folder", icon: "folder") {
            Button("Physics", kit: "folder.fill") { said = "Moved to Physics" }
            Button("Week 10", kit: "folder.fill") { said = "Moved to Week 10" }
        }
        ActionButton(.shortcuts)
        KitMenuChoice("Paper", selection: $paper, options: ["Plain", "Ruled", "Grid"]) { $0 }
        Section {
            Button("Delete", kit: "trash", role: .destructive) { asksDelete = true }
        }
    }

    private var colours: some View {
        KitSection("Colour") {
            swatches([("Paper", Theme.paper), ("Card", Theme.card), ("Well", Theme.well), ("Selected", Theme.selected), ("Hairline", Theme.hairline),
                      ("Edge", Theme.edge), ("Ink", Theme.ink), ("Ink two", Theme.inkTwo), ("Ink three", Theme.inkThree), ("On ink", Theme.onInk),
                      ("Red", Theme.red), ("Red fill", Theme.redFill), ("Progress", Theme.progress), ("Mark", Theme.mark), ("Highlight", Theme.highlight)])
            swatches(NoteKind.allCases.map { ($0.rawValue.capitalized, $0.color) }
                + [("Database", Theme.database), ("Done", Theme.done), ("Syncing", Theme.syncing), ("Waiting", Theme.waiting)])
            swatches(FolderColor.allCases.map { ($0.rawValue.capitalized, $0.color) })
        }
    }

    private func swatches(_ colors: [(String, Color)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: swatch), alignment: .top)], alignment: .leading, spacing: 12) {
            ForEach(colors, id: \.0) { name, color in
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 10).fill(color).frame(height: 40).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
                    Text(name).kitText(.detail)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var type: some View {
        KitSection("Type") {
            Text("All notes").kitText(.screen)
            Text("A panel’s title").kitText(.panel)
            Text("Links from this note").kitText(.section)
            Text("Drag a note onto a folder to file it. When the words run on, they wrap onto a second line.").kitText(.body)
            Text("A button’s words").kitText(.button)
            Text("A description of something").kitText(.description, color: Theme.inkTwo)
            Text("8 links, edited today").kitText(.detail, color: Theme.inkThree)
            Text("A label").kitText(.label)
            Text("How eyes move").font(.kitSerif(34, weight: .semibold, relativeTo: .largeTitle))
            Text("When you read a line of print, your eyes do not glide along it. They leap.").font(.kitSerif(18))
            Text("let rest = 60 / wordsPerMinute").font(.kitMono(14))
        }
    }

    private var surfaces: some View {
        KitSection("Shape") {
            // Stacked for large text, where three across would cut the words.
            (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 24)) : AnyLayout(HStackLayout(spacing: 24))) {
                Text("Flat").kitText(.detail).frame(maxWidth: .infinity, minHeight: 80).kitCard()
                Text("Paper").kitText(.detail).frame(maxWidth: .infinity, minHeight: 80).kitPaper()
                Text("Floating").kitText(.detail).frame(maxWidth: .infinity, minHeight: 80).kitFloating()
            }
            .padding(.vertical, 24)
            HStack(spacing: 4) {
                KitIconButton("Read and select", "character.cursor.ibeam") {}
                KitIconButton("Pen", "pencil.tip", isOn: true, showsName: true, shortcut: "P") {}
                KitIconButton("Highlighter", "highlighter") {}
                KitIconButton("Eraser", "eraser") {}
                KitIconButton("Lasso", "lasso") {}
            }
            .padding(4)
            .floatingBar()
            .padding(.vertical, 24)
        }
    }

    private var buttons: some View {
        KitSection("Buttons") {
            ForEach([("Main", KitButtonKind.main), ("Plain", .plain), ("Quiet", .quiet), ("Delete", .delete)], id: \.0) { name, kind in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { states(name, kind) }
                    VStack(alignment: .leading, spacing: 16) { states(name, kind) }
                }
                .padding(.vertical, 8)
            }
            Button("New note", kit: "plus") {}.buttonStyle(.kit(.main))
            Button("Link to a note", kit: "link") {}.buttonStyle(.kit())
            Button("A button that fills, with words long enough to wrap onto a second line when the text is large") {}.buttonStyle(.kit(fills: true))
            Button {} label: { HStack(spacing: 8) { KitBusy(); Text("Importing") } }.buttonStyle(.kit())
        }
    }

    @ViewBuilder private func states(_ name: String, _ kind: KitButtonKind) -> some View {
        Button(name) {}.buttonStyle(.kit(kind))
        Button("Focused") {}.buttonStyle(.kit(kind)).overlay { KitRing(radius: 12) }.padding(6)
        Button("Unavailable") {}.buttonStyle(.kit(kind)).disabled(true)
    }

    private var icons: some View {
        KitSection("Icons") {
            HStack(spacing: 8) {
                KitIconButton("Search", "magnifyingglass") {}
                KitIconButton("Undo", "arrow.uturn.backward") {}
                KitIconButton("Share", "square.and.arrow.up") {}
                KitIconButton("Sidebar", "sidebar.left", isOn: true) {}
                KitIconButton("Unavailable", "ellipsis") {}.disabled(true)
                KitIconButton("Unavailable, on", "eraser", isOn: true) {}.disabled(true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 16) {
                ForEach(["doc.text", "book.closed", "scribble.variable", "doc.richtext", "cylinder.split.1x2", "tablecells", "folder", "folder.fill", "link", "magnifyingglass", "plus",
                         "star", "tray", "trash", "sidebar.left", "slider.horizontal.3", "ellipsis", "character.cursor.ibeam", "pencil", "highlighter",
                         "eraser", "lasso", "textformat", "smallcircle.filled.circle", "arrow.uturn.backward", "play.fill", "pause.fill",
                         "backward.end.fill", "forward.end.fill", "list.bullet", "checkmark.square", "text.quote", "photo", "tag", "square.and.arrow.up",
                         "doc.on.doc", "arrow.triangle.2.circlepath", "eye", "moon", "xmark.circle.fill", "tortoise"], id: \.self) { name in
                    KitIcon(name, size: 22).help(name)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.vertical, 8)
        }
    }

    private var switches: some View {
        KitSection("Switches", footer: "The whole row is the switch.") {
            Toggle(isOn: $isOn) {
                Text("Hold to neaten shapes")
                Text("Draw, then keep still")
            }
            .toggleStyle(.kit)
            Toggle("Draw with finger", isOn: $isOff).toggleStyle(.kit)
            Toggle("Unavailable", isOn: .constant(true)).toggleStyle(.kit).disabled(true)
        }
    }

    private var sliders: some View {
        KitSection("Slider and stepper") {
            KitSlider("Pen width", value: $width, in: 1...12, step: 1) { "\(Int($0)) pt" }
            KitSlider("Unavailable", value: .constant(0.25), in: 0...1) { "\(Int($0 * 100))%" }.disabled(true)
            KitStepper("Line spacing", value: $spacing, in: 5...12) { "\($0) mm" }
        }
    }

    private var choosing: some View {
        KitSection("Choosing") {
            KitSegments("Mode", selection: $mode, options: ["Pages", "Follow", "Word"]) { $0 }
            KitSegments("Long mode", selection: $longMode, options: ["Read normally, page by page", "Follow along with a marker", "Word by word"]) { $0 }
            KitChoice("Paper", selection: $paper, options: ["Plain", "Ruled", "Grid"]) { $0 }
            HStack(spacing: 16) {
                KitCheck(isOn: true)
                KitCheck(isOn: false)
                KitCheck(isOn: true, isRadio: true)
                KitCheck(isOn: false, isRadio: true)
            }
            KitColorDots(selection: $color, options: FolderColor.allCases, color: \.color) { $0.rawValue.capitalized }
        }
    }

    private var fields: some View {
        KitSection("Fields and tags") {
            KitField("Folder name", text: $name, prompt: "Name")
            KitField("Web address", text: $address, problem: "Add the ending, such as saccade.com")
            KitSearchField("Search", text: $search, focused: $isSearching)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { tags }
                VStack(alignment: .leading, spacing: 8) { tags }
            }
        }
    }

    @ViewBuilder private var tags: some View {
        KitTag("Physics", color: FolderColor.red.color)
        KitTag("To read")
        KitTag("Has highlights")
    }

    private var menus: some View {
        KitSection("Menus and dialogs", footer: "Hold or right-click the last row for the system’s menu.") {
            KitMenu("On a note", icon: "ellipsis") { menuItems }.buttonStyle(.kit())
            Button("Delete “\(newName)”") { asksDelete = true }.buttonStyle(.kit())
            Button("Rename in a dialog") { asksName = true }.buttonStyle(.kit())
            Button("Open a sheet") { showsSheet = true }.buttonStyle(.kit())
            KitRow("How eyes move", detail: "Hold for the system’s menu", icon: "doc.text")
                .contentShape(.rect)
                .contextMenu {
                    Button("Rename", kit: "pencil") { asksName = true }
                    Button("Delete", kit: "trash", role: .destructive) { asksDelete = true }
                }
        }
    }

    private var messages: some View {
        KitSection("Notices") {
            KitNotice("Saved to iCloud Drive", icon: "checkmark").foregroundStyle(Theme.done).padding(.vertical, 8)
            KitNotice("Loose ideas deleted", icon: "trash") { said = "Undone" }.padding(.vertical, 8)
        }
    }

    private var progress: some View {
        KitSection("Progress") {
            KitProgress("Importing Long book", value: 0.62, text: "62%")
            KitProgress("Importing a page", value: nil, text: "Looking up the page")
        }
    }

    private var empty: some View {
        KitSection("Nothing here") {
            KitEmpty("Nothing in Chemistry yet", icon: "folder", text: "Move notes here, or make a new one.") {
                Button("New note", kit: "plus") {}.buttonStyle(.kit(.main))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var rows: some View {
        KitSection("Rows") {
            KitRow("Appearance", icon: "circle.lefthalf.filled", chevron: true) { said = "Appearance" }
            KitRow("Sync", detail: "iCloud Drive", icon: "arrow.triangle.2.circlepath.icloud", chevron: true) { said = "Sync" }
            KitRow("Version", detail: "1.0")
            KitHeader("A folder", back: ("All notes", { said = "Back" })) {
                Button("Import") {}.buttonStyle(.kit())
                Button("New folder") {}.buttonStyle(.kit())
            }
        }
    }
}
#endif
