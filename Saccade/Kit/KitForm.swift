import SwiftUI

/// Settings and editors: sections of rows on paper.
struct KitForm<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .frame(maxWidth: 640)
                .padding(20)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.paper)
    }
}

/// A card of rows under a title, with a hairline between each.
struct KitSection<Content: View>: View {
    private let title: LocalizedStringKey?
    private let footer: LocalizedStringKey?
    private let content: Content

    init(_ title: LocalizedStringKey? = nil, footer: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        (self.title, self.footer, self.content) = (title, footer, content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).kitText(.label, color: Theme.inkThree).padding(.horizontal, 16).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Rectangle().fill(Theme.hairline).frame(height: 1).accessibilityHidden(true) }
                        row.padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    }
                }
            }
            .kitCard()
            if let footer { Text(footer).kitText(.detail, color: Theme.inkThree).padding(.horizontal, 16) }
        }
    }
}

/// A row that says something, and does something when it has an action.
struct KitRow: View {
    private let title: Text
    private let detail: String?
    private let icon: String?
    private let chevron: Bool
    private let action: (() -> Void)?

    init(_ title: LocalizedStringKey, detail: String? = nil, icon: String? = nil, chevron: Bool = false, action: (() -> Void)? = nil) {
        (self.title, self.detail, self.icon, self.chevron, self.action) = (Text(title), detail, icon, chevron, action)
    }

    @_disfavoredOverload init(_ title: some StringProtocol, detail: String? = nil, icon: String? = nil, chevron: Bool = false, action: (() -> Void)? = nil) {
        (self.title, self.detail, self.icon, self.chevron, self.action) = (Text(title), detail, icon, chevron, action)
    }

    var body: some View {
        if let action {
            Button(action: action) { face }.buttonStyle(KitRowStyle())
        } else {
            face.accessibilityElement(children: .combine)
        }
    }

    @Environment(\.dynamicTypeSize) private var textSize

    private var face: some View {
        // The icon goes above very large words, which otherwise have no room for their longest one.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            layout {
                if let icon { KitIcon(icon).foregroundStyle(Theme.ink) }
                VStack(alignment: .leading, spacing: 0) {
                    title.kitText(.body)
                    if let detail { Text(detail).kitText(.detail, color: Theme.inkThree) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if chevron { KitIcon("chevron.right", size: 17).foregroundStyle(Theme.inkThree) }
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

private struct KitRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 10).fill(isHovered || configuration.isPressed ? Theme.selected : .clear).padding(.horizontal, -8))
                .overlay { if isFocused { KitRing(radius: 10) } }
                .onHover { isHovered = $0 }
        }
    }
}
