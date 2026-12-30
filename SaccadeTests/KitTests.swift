import Forme
import FormeModel
import SwiftUI
import Testing
import UIKit
@testable import Saccade

@MainActor @Suite(.serialized) struct KitTests {
    // MARK: Type and drawings

    @Test func everyFontLoadsByName() {
        let names = ["Inter-Regular", "Inter-Medium", "Inter-SemiBold", "Inter-Bold", "Inter-Italic", "Inter-BoldItalic",
                     "SourceSerif4-Regular", "SourceSerif4-SemiBold", "SourceSerif4-Bold", "SourceSerif4-Italic", "SourceSerif4-BoldItalic",
                     "JetBrainsMono-Regular", "JetBrainsMono-SemiBold", "JetBrainsMono-Bold"]
        for name in names { #expect(UIFont(name: name, size: 15)?.fontName == name, "\(name)") }
        for style in KitText.allCases { #expect(UIFont.kit(style).familyName == "Inter", "\(style)") }
        #expect(UIFont.kit(.body, weight: .bold).fontName == "Inter-Bold")
    }

    @Test func everyIconNameHasADrawing() {
        var names = AppAction.allCases.map(\.symbol)
        names += NoteKind.allCases.map(\.symbol)
        names += Field.Kind.allCases.map(\.symbol)
        names += SettingsTab.allCases.map(\.symbol)
        names += [Place.all, .graph, .favourites, .unsorted, .trash, .folder(UUID()), .database(UUID())].map(\.symbol)
        names += Arrangement.Layout.allCases.map(\.symbol)
        names += ["star.slash", "checkmark", "chevron.left", "chevron.right", "chevron.up.chevron.down", "magnifyingglass", "xmark.circle.fill", "minus", "plus"]
        for name in Set(names).sorted() { #expect(UIImage(named: "kit." + name) != nil, "\(name)") }
    }

    @Test func iconsAreTemplatesAtTheSizeAskedFor() throws {
        let drawing = try #require(UIImage.kit("trash", size: 22))
        #expect(drawing.size == CGSize(width: 22, height: 22) && drawing.renderingMode == .alwaysTemplate)
        #expect(UIImage.kit("trash", size: 22) === drawing)
        #expect(UIImage.kit("tortoise")?.renderingMode == .alwaysTemplate, "A symbol without a drawing falls back to the system's")
        #expect(UIImage.kit("no such symbol") == nil)
    }

    // MARK: Colour

    private static let appearances: [(String, UIUserInterfaceStyle)] = [("light", .light), ("dark", .dark)]

    private func luminance(_ color: UIColor, _ style: UIUserInterfaceStyle) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        let linear = { (value: CGFloat) in value <= 0.04045 ? Double(value) / 12.92 : pow((Double(value) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func check(_ fronts: [(String, UIColor)], on backs: [(String, UIColor)], atLeast least: Double) {
        for (appearance, style) in Self.appearances {
            for (front, colour) in fronts {
                for (back, behind) in backs {
                    let one = luminance(colour, style), other = luminance(behind, style)
                    let contrast = (max(one, other) + 0.05) / (min(one, other) + 0.05)
                    #expect(contrast >= least, "\(front) on \(back), \(appearance): \(contrast)")
                }
            }
        }
    }

    private var grounds: [(String, UIColor)] { [("paper", Theme.uiPaper), ("card", Theme.uiCard)] }

    @Test func colourFollowsTheAppearance() {
        #expect(Theme.uiInk.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).hex == "1C1C1A")
        #expect(Theme.uiInk.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).hex == "F2F2EC")
    }

    @Test func wordsCanBeRead() {
        let behindWords = grounds + [("well", Theme.uiWell), ("selected", Theme.uiSelected)]
        check([("ink", Theme.uiInk), ("inkTwo", Theme.uiInkTwo), ("inkThree", Theme.uiInkThree)], on: behindWords, atLeast: 4.5)
        check([("red", Theme.uiRed)], on: grounds + [("selected", Theme.uiSelected)], atLeast: 4.5)
        check([("onInk", Theme.uiOnInk)], on: [("ink", Theme.uiInk), ("redFill", Theme.uiRedFill)], atLeast: 4.5)
        check([("ink", Theme.uiInk)], on: [("highlight", Theme.uiHighlight)], atLeast: 4.5)
    }

    @Test func tagsCanBeReadInEveryColour() {
        for color in BlockColor.allCases.map({ UIColor($0.tint) }) + FolderColor.allCases.map(\.uiColor) {
            check([("words", KitTag.words(color))], on: [("tag", KitTag.fill(color))], atLeast: 4.5)
        }
    }

    @Test func outlinesAndLightsCanBeSeen() {
        check([("edge", Theme.uiEdge), ("ink", Theme.uiInk), ("progress", Theme.uiProgress), ("mark", Theme.uiMark)], on: grounds, atLeast: 3)
        check([("database", Theme.uiDatabase), ("done", Theme.uiDone), ("syncing", Theme.uiSyncing), ("waiting", Theme.uiWaiting)], on: grounds, atLeast: 3)
        check(NoteKind.allCases.map { ($0.rawValue, $0.uiColor) }, on: grounds, atLeast: 3)
        check(FolderColor.allCases.map { ($0.rawValue, $0.uiColor) }, on: grounds, atLeast: 3)
        // The tick on a chosen colour.
        check([("onInk", Theme.uiOnInk)], on: FolderColor.allCases.map { ($0.rawValue, $0.uiColor) }, atLeast: 3)
    }

    // MARK: Slider

    @Test func aSliderKeepsWithinItsRange() {
        let range = 1.0...12.0
        #expect(KitSlider.snapped(-4, in: range, step: nil) == 1 && KitSlider.snapped(40, in: range, step: nil) == 12)
        #expect(KitSlider.snapped(5.4, in: range, step: 1) == 5 && KitSlider.snapped(5.6, in: range, step: 1) == 6)
        #expect(KitSlider.snapped(1, in: 0...1, step: 0.3) <= 1, "A step that doesn't divide the range stops at its end")
        #expect(KitSlider.value(at: -50, width: 300, in: range, step: nil) == 1 && KitSlider.value(at: 900, width: 300, in: range, step: nil) == 12)
        #expect(KitSlider.value(at: 150, width: 300, in: range, step: nil) == 6.5)
        #expect(KitSlider.value(at: 10, width: 0, in: range, step: 1) == 1)
        #expect(KitSlider.nudged(12, by: 1, in: range, step: 1) == 12 && KitSlider.nudged(1, by: -1, in: range, step: nil) == 1)
        #expect(KitSlider.nudged(5, by: 1, in: range, step: 1) == 6)
    }

    @Test func aSliderCanStandOnOneLine() {
        let slider = KitSlider("Width", value: .constant(5), in: 1...12, text: { "\(Int($0)) pt" }, inline: true)
        #expect(UIHostingController(rootView: slider).sizeThatFits(in: CGSize(width: 400, height: 400)).height == 44)
    }

    // MARK: Headers

    @Test func aHeadersTitleShrinksBeforeItWraps() {
        let title = "Recently deleted"
        func size(width: CGFloat) -> CGSize {
            UIHostingController(rootView: KitHeader(title).dynamicTypeSize(.large)).sizeThatFits(in: CGSize(width: width, height: 400))
        }
        let full = size(width: 1000)
        let wide = (title as NSString).size(withAttributes: [.font: UIFont(name: "Inter-SemiBold", size: 26)!]).width
        #expect(size(width: wide * 0.85).height == full.height, "Still one line a little narrower than its words")
        #expect(size(width: wide * 0.6).height > full.height, "Two lines once shrinking isn't enough")
    }

    // MARK: Menus and dialogs

    /// What happened, and what was still over the window when it did.
    @MainActor private final class Record {
        var runs = 0
        var wasCovered = false
        weak var window: UIWindow?

        func run() {
            runs += 1
            wasCovered = window?.rootViewController?.presentedViewController != nil
        }
    }

    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
    }

    private func pause() async throws { try await Task.sleep(for: .milliseconds(600)) }

    @Test func aMenusActionRunsOnceAfterItHasGone() async throws {
        let menu = KitMenuModel(), record = Record()
        let window = try host(Text("Menu").modifier(KitMenuPopover(menu: menu) {
            Button("Choose me") { record.run() }
            Button("Not me") { record.runs += 100 }
        }))
        defer { window.isHidden = true }
        record.window = window
        try await pause()
        menu.open()
        try await wait { menu.rows.count == 2 }
        #expect(window.rootViewController?.presentedViewController != nil)
        // The keyboard's way in, which is the row's own button.
        menu.press(.down)
        menu.press(.confirm)
        #expect(record.runs == 0, "Not while the menu is still there")
        try await wait { record.runs > 0 }
        try await pause()
        #expect(record.runs == 1 && !record.wasCovered)
    }

    /// A row drawn inside another row would be taller, and its choice would go nowhere.
    @Test func aMenusRowsAreDrawnOnce() async throws {
        let menu = KitMenuModel()
        let window = try host(Text("Menu").modifier(KitMenuPopover(menu: menu) {
            Button("One") {}
            Button("Two", kit: "trash", role: .destructive) {}
        }))
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { menu.rows.count == 2 }
        try await pause()
        let tops = menu.rows.values.map(\.y).sorted()
        #expect(tops.count == 2 && tops[1] - tops[0] == 46, "44 for the row and 2 between: \(tops)")
    }

    /// While a popover finds its size its rows can leave and come back without moving, and each has to be counted still.
    @Test func everyRowOfAnOpenMenuAnswersTheKeyboard() async throws {
        let menu = KitMenuModel()
        // Icons, shortcuts and second lines change a row's size after it first appears, as a real menu's do.
        let window = try host(VStack {
            HStack {
                Spacer()
                Text("Menu").modifier(KitMenuPopover(menu: menu) {
                    Button("Open", kit: "square.and.pencil") {}.kitShortcut("N")
                    Button {} label: {
                        Label("Rename", kit: "pencil")
                        Text("In a dialog with a field")
                    }
                    Divider()
                    KitSubmenu("Move", icon: "folder") { Button("Here") {} }
                    Section("Paper") { ForEach(1...7, id: \.self) { Button("Row \($0)") {} } }
                })
            }
            Spacer()
        }.padding(40))
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { menu.rows.count == 10 }
        try await pause()
        #expect(menu.rows.count == 10, "\(menu.rows.values.map(\.y).sorted())")
    }

    @Test func aMenuClosedWithoutChoosingRunsNothing() async throws {
        let menu = KitMenuModel(), record = Record()
        let window = try host(Text("Menu").modifier(KitMenuPopover(menu: menu) { Button("Choose me") { record.run() } }))
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { !menu.rows.isEmpty }
        menu.press(.cancel)
        try await wait { menu.closedEmpty == 1 }
        try await pause()
        #expect(record.runs == 0 && menu.closedEmpty == 1)
    }

    @Test func aToggleInAMenuChangesOnceAfterItHasGone() async throws {
        let menu = KitMenuModel(), record = Record()
        let window = try host(Text("Menu").modifier(KitMenuPopover(menu: menu) {
            Toggle("Favourite", isOn: Binding { record.runs % 2 == 1 } set: { _ in record.run() })
        }))
        defer { window.isHidden = true }
        record.window = window
        try await pause()
        menu.open()
        try await wait { !menu.rows.isEmpty }
        menu.press(.down)
        menu.press(.confirm)
        #expect(record.runs == 0)
        try await wait { record.runs > 0 }
        try await pause()
        #expect(record.runs == 1 && !record.wasCovered)
    }

    private struct Asking: View {
        let model: KitDialogModel
        let record: Record
        @State var asks = false
        let shows: (Binding<Bool>) -> Void

        var body: some View {
            Text("Dialog")
                .modifier(KitDialog(title: Text("Delete?"), isPresented: $asks, model: model) {
                    Button("Delete", role: .destructive) { record.runs += 100 }
                    Button("Keep") { record.run() }
                    Button("Cancel", role: .cancel) { record.runs += 10 }
                } message: { Text("It can't be undone.") })
                .onAppear { shows($asks) }
        }
    }

    @Test(arguments: [true, false]) func aDialogsActionRunsOnceAfterItHasGone(isReturn: Bool) async throws {
        let model = KitDialogModel(), record = Record()
        var asks: Binding<Bool>?
        let window = try host(Asking(model: model, record: record) { asks = $0 })
        defer { window.isHidden = true }
        record.window = window
        try await pause()
        asks?.wrappedValue = true
        try await wait { model.choices.count == 3 }
        try await pause()
        #expect(window.rootViewController?.presentedViewController != nil, "So shortcuts and the menu bar stay off")
        // Return takes the main button and Esc what Cancel does; a second press while it's closing counts for nothing.
        if isReturn { model.submit() } else { model.cancel() }
        model.submit()
        #expect(record.runs == 0, "Not while the dialog is still there")
        try await wait { record.runs > 0 }
        try await pause()
        #expect(record.runs == (isReturn ? 1 : 10) && !record.wasCovered)
        #expect(asks?.wrappedValue == false)
    }

    /// What a menu or a dialog opens would be dropped if it were asked for while either was still going.
    private struct Opening: View {
        let menu: KitMenuModel
        let first: KitDialogModel
        let second: KitDialogModel
        let opened: (String) -> Void
        @State private var showsSheet = false
        @State private var asksFirst = false
        @State private var asksSecond = false

        var body: some View {
            Text("Opening")
                .modifier(KitMenuPopover(menu: menu) {
                    Button("Sheet") { showsSheet = true }
                    Button("Dialog") { asksFirst = true }
                })
                .modifier(KitDialog(title: Text("First"), isPresented: $asksFirst, model: first) {
                    Button("Ask again") { asksSecond = true }
                } message: {})
                .modifier(KitDialog(title: Text("Second"), isPresented: $asksSecond, model: second) {
                    Button("Done") {}
                } message: { Text("Second").onAppear { opened("dialog") } })
                .sheet(isPresented: $showsSheet) { Text("Sheet").onAppear { opened("sheet") } }
        }
    }

    @Test func aMenuCanOpenASheet() async throws {
        let menu = KitMenuModel()
        var opened: [String] = []
        let window = try host(Opening(menu: menu, first: KitDialogModel(), second: KitDialogModel()) { opened.append($0) })
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { menu.rows.count == 2 }
        menu.press(.down)
        menu.press(.confirm)
        try await wait { !opened.isEmpty }
        try await pause()
        #expect(opened == ["sheet"] && window.rootViewController?.presentedViewController != nil)
    }

    @Test func aMenuCanOpenADialogAndADialogAnother() async throws {
        let menu = KitMenuModel(), first = KitDialogModel(), second = KitDialogModel()
        var opened: [String] = []
        let window = try host(Opening(menu: menu, first: first, second: second) { opened.append($0) })
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { menu.rows.count == 2 }
        menu.press(.up)
        menu.press(.confirm)
        try await wait { first.choices.count == 1 }
        try await pause()
        first.submit()
        try await wait { !opened.isEmpty }
        try await pause()
        #expect(opened == ["dialog"] && window.rootViewController?.presentedViewController != nil)
    }

    private struct TwoChoices: View {
        let model: KitDialogModel
        @State private var asks = false
        @State private var words = "typed"

        var body: some View {
            Text("Dialog")
                .modifier(KitDialog(title: Text("Add a link"), isPresented: $asks, model: model) {
                    TextField("Address", text: $words)
                    Button("Add") {}
                    Button("Copy") {}
                } message: {})
                .onAppear { asks = true }
        }
    }

    @Test func aDialogHasOneSolidButton() async throws {
        let model = KitDialogModel()
        let window = try host(TwoChoices(model: model))
        defer { window.isHidden = true }
        try await wait { model.choices.count == 2 }
        try await pause()
        #expect(model.main == model.choices.min { $0.value.y < $1.value.y }?.key, "The first button without a role")
    }

    // MARK: What the keyboard runs

    @MainActor @Observable fileprivate final class Changing {
        var word = "before"
        var isOff = false
        var said: [String] = []
    }

    private struct Renaming: View {
        let model: KitDialogModel
        let state: Changing
        @State private var asks = false

        var body: some View {
            Text("Dialog")
                .modifier(KitDialog(title: Text("Rename"), isPresented: $asks, model: model) {
                    let word = state.word
                    Button("Rename") { state.said.append(word) }
                } message: {})
                .onAppear { asks = true }
        }
    }

    @Test func returnRunsADialogsActionAsItIsNow() async throws {
        let model = KitDialogModel(), state = Changing()
        let window = try host(Renaming(model: model, state: state))
        defer { window.isHidden = true }
        try await wait { model.choices.count == 1 }
        try await pause()
        state.word = "after"
        try await pause()
        model.submit()
        try await wait { !state.said.isEmpty }
        #expect(state.said == ["after"])
    }

    @Test func aMenuRowDisabledWhileOpenIgnoresTheKeyboard() async throws {
        let menu = KitMenuModel(), state = Changing()
        let window = try host(Text("Menu").modifier(KitMenuPopover(menu: menu) {
            Button("Choose me") { state.said.append("chosen") }.disabled(state.isOff)
        }))
        defer { window.isHidden = true }
        try await pause()
        menu.open()
        try await wait { !menu.rows.isEmpty }
        menu.press(.down)
        state.isOff = true
        try await pause()
        menu.press(.confirm)
        try await pause()
        #expect(menu.isOpen && state.said.isEmpty)
    }
}
