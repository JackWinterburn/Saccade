import SwiftUI

/// A button that opens a list. What's written for a system `Menu` moves over unchanged.
struct KitMenu<Content: View, MenuLabel: View>: View {
    private let content: () -> Content
    private let label: () -> MenuLabel
    @State private var menu = KitMenuModel()
    @AccessibilityFocusState private var isFocused: Bool

    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: @escaping () -> MenuLabel) {
        (self.content, self.label) = (content, label)
    }

    var body: some View {
        Button { menu.open() } label: { label() }
            .accessibilityFocused($isFocused)
            .modifier(KitMenuPopover(menu: menu, items: content))
            // VoiceOver comes back to where it was.
            .onChange(of: menu.closedEmpty) { isFocused = true }
    }
}

extension KitMenu where MenuLabel == Label<Text, KitLabelIcon> {
    init(_ title: LocalizedStringKey, icon: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Label(title, kit: icon) }
    }
}

/// What an open menu knows.
@MainActor @Observable final class KitMenuModel {
    var isOpen = false
    fileprivate var pages: [KitMenuPage] = []
    /// The row the arrow keys are on.
    fileprivate var current: UUID?
    /// Counts the times it was closed without choosing anything.
    private(set) var closedEmpty = 0

    /// A row as the keyboard sees it. The row brings this up to date each time it's drawn, so what's chosen is never
    /// what it was when the menu opened.
    @MainActor final class Row {
        var y: CGFloat = 0
        var opensPage = false
        var isEnabled = true
        var action: () -> Void = {}
    }

    @ObservationIgnored var rows: [UUID: Row] = [:]
    @ObservationIgnored private var pending: (() -> Void)?
    @ObservationIgnored let keys = KitKeyKeeper()

    func open() {
        (pages, current, rows, pending) = ([], nil, [:], nil)
        isOpen = true
    }

    /// Keeps what was chosen until the menu has gone, or a sheet or dialog it opens would be dropped.
    func choose(_ action: @escaping () -> Void) {
        guard isOpen else { return }
        pending = action
        isOpen = false
    }

    /// The menu is off the screen.
    func gone() {
        keys.giveBack()
        guard let action = pending else { return closedEmpty += 1 }
        pending = nil
        // A turn later, when UIKit has finished taking the popover down.
        Task { action() }
    }

    fileprivate func push(_ page: KitMenuPage) {
        (current, rows) = (nil, [:])
        pages.append(page)
    }

    fileprivate func pop() {
        (current, rows) = (nil, [:])
        _ = pages.popLast()
    }

    func press(_ key: KitKey) {
        let rows = rows.filter(\.value.isEnabled)
        let order = rows.sorted { $0.value.y < $1.value.y }.map(\.key)
        let index = current.flatMap(order.firstIndex)
        switch key {
        case .down: if !order.isEmpty { current = order[index.map { ($0 + 1) % order.count } ?? 0] }
        case .up: if !order.isEmpty { current = order[index.map { ($0 + order.count - 1) % order.count } ?? order.count - 1] }
        case .left: if !pages.isEmpty { pop() }
        case .right: if let row = current.flatMap({ rows[$0] }), row.opensPage { row.action() }
        case .confirm: current.flatMap { rows[$0] }?.action()
        case .cancel: isOpen = false
        }
    }
}

struct KitMenuPopover<Items: View>: ViewModifier {
    @Bindable var menu: KitMenuModel
    @ViewBuilder let items: () -> Items

    func body(content: Content) -> some View {
        content.popover(isPresented: $menu.isOpen) {
            KitMenuColumn(menu: menu, items: items)
                .onDisappear { menu.gone() }
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Theme.card)
        }
    }
}

/// The open list.
private struct KitMenuColumn<Items: View>: View {
    let menu: KitMenuModel
    let items: () -> Items
    @Environment(\.dynamicTypeSize) private var textSize

    /// Wider for very large text, or words break in two beside their icon.
    private var width: CGFloat { textSize.isAccessibilitySize ? 400 : 280 }

    var body: some View {
        ScrollViewReader { scroll in
            // As tall as its rows, and scrolling only where the screen can't hold them.
            ViewThatFits(in: .vertical) {
                column
                ScrollView { column }
            }
            .onChange(of: menu.current) { _, row in if let row { scroll.scrollTo(row) } }
        }
        // Less where the screen is narrower.
        .frame(idealWidth: width, maxWidth: width)
        .background(KitKeys(keeper: menu.keys) { menu.press($0) }.accessibilityHidden(true))
        .environment(menu)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { menu.isOpen = false }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let page = menu.pages.last {
                KitMenuRow(action: { menu.pop() }) {
                    HStack(spacing: 12) {
                        KitIcon("chevron.left")
                        Text(page.title).font(.kit(.button))
                    }
                }
                .accessibilityHint("Back")
                KitMenuLine()
                sections(page.content)
            } else {
                sections(items())
            }
        }
        .padding(6)
        // New rows for each page, so that every one of them says where it is.
        .id(menu.pages.count)
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(KitMenuButtonStyle())
        .toggleStyle(KitMenuToggleStyle())
        .labelStyle(KitMenuLabelStyle())
        .font(.kit(.body))
        .foregroundStyle(Theme.ink)
        .multilineTextAlignment(.leading)
        .lineLimit(nil)
    }

    private func sections(_ content: some View) -> some View {
        Group(sections: content) { sections in
            ForEach(sections) { section in
                if section.id != sections.first?.id { KitMenuLine() }
                if !section.header.isEmpty {
                    section.header.kitText(.label, color: Theme.inkThree).padding(.horizontal, 10).padding(.vertical, 4).accessibilityAddTraits(.isHeader)
                }
                ForEach(section.content) { KitMenuItem(item: $0) }
                section.footer.font(.kit(.detail)).foregroundStyle(Theme.inkThree).padding(.horizontal, 10)
            }
        }
    }
}

/// The line between groups of rows, level with what's in them.
private struct KitMenuLine: View {
    var body: some View {
        Theme.hairline.frame(height: 1).padding(.horizontal, 10).padding(.vertical, 4).accessibilityHidden(true)
    }
}

/// Something in the list as it was written. A `Divider` can't be recoloured or told apart by its type, but nothing
/// else is a point high, so one that is gets the menu's own line drawn in its place.
private struct KitMenuItem: View {
    let item: Subview
    @State private var isLine = false

    var body: some View {
        item
            .opacity(isLine ? 0 : 1)
            .onGeometryChange(for: Bool.self) { $0.size.height > 0 && $0.size.height <= 1 } action: { isLine = $0 }
            .frame(height: isLine ? 9 : nil)
            .overlay { if isLine { KitMenuLine() } }
    }
}

/// One row of an open menu.
private struct KitMenuRow<RowLabel: View>: View {
    var role: ButtonRole?
    var isOn = false
    var opensPage = false
    let action: () -> Void
    @ViewBuilder let label: RowLabel

    @Environment(KitMenuModel.self) private var menu: KitMenuModel?
    @Environment(\.kitShortcut) private var shortcut
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var id = UUID()
    @State private var row = KitMenuModel.Row()
    @State private var isHovered = false
    @State private var hasIcon = false
    /// The icon and the gap after it.
    @ScaledMetric(relativeTo: .body) private var icon: CGFloat = 19

    var body: some View {
        (row.action, row.opensPage, row.isEnabled) = (action, opensPage, isEnabled)
        // Taken apart out here: inside the button below, a button style's `configuration.label` would mean that button's own.
        return Group(subviews: label) { parts in button(parts) }
    }

    private func button(_ parts: SubviewsCollection) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(parts) { part in
                        if part.id == parts.first?.id {
                            part
                        } else {
                            part.font(.kit(.detail)).foregroundStyle(Theme.inkThree).padding(.leading, hasIcon ? icon + 12 : 0)
                        }
                    }
                    // Under the words when they're very large, so it doesn't squeeze them.
                    if textSize.isAccessibilitySize { shortcutWords.padding(.leading, hasIcon ? icon + 12 : 0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !textSize.isAccessibilitySize { shortcutWords }
                if isOn { KitIcon("checkmark") }
                if opensPage { KitIcon("chevron.right") }
            }
            .foregroundStyle(isEnabled ? role == .destructive ? Theme.red : Theme.ink : Theme.inkThree)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
        }
        .buttonStyle(KitMenuFill(isCurrent: isEnabled && (menu?.current == id || isHovered)))
        .onPreferenceChange(KitHasIcon.self) { hasIcon = $0 }
        .onHover { isHovered = $0 && isEnabled }
        .id(id)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
            row.y = y
            menu?.rows[id] = row
        }
        // While the popover finds its size a row can go and come back where it was, with no change of place to say so.
        .onAppear { menu?.rows[id] = row }
        .onDisappear { menu?.rows[id] = nil }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder private var shortcutWords: some View {
        if let shortcut { Text(shortcut).font(.kit(.detail)).foregroundStyle(Theme.inkThree) }
    }
}

private struct KitHasIcon: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct KitMenuFill: ButtonStyle {
    let isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isCurrent || configuration.isPressed ? Theme.selected : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
    }
}

private struct KitMenuButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(KitMenuModel.self) private var menu: KitMenuModel?

        var body: some View {
            KitMenuRow(role: configuration.role, action: { menu?.choose { configuration.trigger() } }) { configuration.label }
        }
    }
}

private struct KitMenuToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(KitMenuModel.self) private var menu: KitMenuModel?

        var body: some View {
            KitMenuRow(isOn: configuration.isOn, action: { menu?.choose { configuration.isOn.toggle() } }) { configuration.label }
        }
    }
}

/// Icon, title, and a second line where the title has one.
private struct KitMenuLabelStyle: LabelStyle {
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 19

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.frame(width: size, height: size).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: configuration.title) { parts in
                    ForEach(parts) { part in
                        if part.id == parts.first?.id { part } else { part.font(.kit(.detail)).foregroundStyle(Theme.inkThree) }
                    }
                }
            }
        }
        .preference(key: KitHasIcon.self, value: true)
    }
}

fileprivate struct KitMenuPage {
    let title: LocalizedStringKey
    let content: AnyView
}

/// A row that swaps the menu's list for another, with a way back.
struct KitSubmenu<Content: View>: View {
    private let title: LocalizedStringKey
    private let icon: String
    private let content: () -> Content
    @Environment(KitMenuModel.self) private var menu: KitMenuModel?

    init(_ title: LocalizedStringKey, icon: String, @ViewBuilder content: @escaping () -> Content) {
        (self.title, self.icon, self.content) = (title, icon, content)
    }

    var body: some View {
        KitMenuRow(opensPage: true, action: { menu?.push(KitMenuPage(title: title, content: AnyView(content()))) }) { Label(title, kit: icon) }
    }
}

/// A section of ticked rows, where a system menu would have a `Picker`.
struct KitMenuChoice<Value: Hashable>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let options: [Value]
    private let name: (Value) -> String
    private let icon: ((Value) -> String)?

    init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [Value], name: @escaping (Value) -> String, icon: ((Value) -> String)? = nil) {
        (self.title, self.options, self.name, self.icon) = (title, options, name, icon)
        _selection = selection
    }

    var body: some View {
        Section(title) {
            ForEach(options, id: \.self) { option in
                Toggle(isOn: Binding { selection == option } set: { _ in selection = option }) {
                    if let icon { Label(name(option), kit: icon(option)) } else { Text(name(option)) }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// Shown at the end of a menu's row.
    @Entry var kitShortcut: String?
}

extension View {
    func kitShortcut(_ label: String?) -> some View { environment(\.kitShortcut, label) }
}
