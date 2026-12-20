import SwiftUI
import UIKit

/// Apple's system colours, so the app follows dark mode, Increase Contrast and each new system release.
///
/// Two of them carry meaning. Blue is anything you can act on. Red is only ever where your eye is: the fixation letter,
/// the marker on the page, and reading progress.
enum Theme {
    static let uiAccent = UIColor.systemBlue
    static let uiDesk = UIColor.systemGroupedBackground
    static let uiFixation = UIColor.systemRed

    static let accent = Color(uiAccent)
    static let desk = Color(uiDesk)
    static let surface = Color(UIColor.secondarySystemGroupedBackground)
    static let ink = Color(UIColor.label)
    static let quiet = Color(UIColor.secondaryLabel)
    static let hairline = Color(UIColor.separator)
    static let fixation = Color(uiFixation)
}

extension View {
    /// The floating bars over the canvas.
    @ViewBuilder func floatingBar() -> some View {
        if #available(iOS 26, macCatalyst 26, *) {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            background(.regularMaterial, in: .capsule)
                .overlay(Capsule().strokeBorder(Theme.hairline.opacity(0.6), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        }
    }
}

/// An icon button with a comfortable touch target.
struct BarButton: View {
    let title: LocalizedStringKey
    let symbol: String
    var isOn = false
    var size: CGFloat
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ symbol: String, isOn: Bool = false, size: CGFloat = 40, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarIcon(symbol: symbol, isOn: isOn, size: size) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(Text(title))
    }
}

struct BarIcon: View {
    let symbol: String
    var isOn = false
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.425, weight: .medium))
            .foregroundStyle(isOn ? Color.white : Theme.ink)
            .frame(width: size, height: size)
            .background(isOn ? Theme.accent : .clear, in: .circle)
            .contentShape(.circle)
    }
}
