import SwiftUI
import UIKit

/// Two colours carry meaning. Viridian is anything you can act on. Red is only ever where your eye is: the fixation
/// letter, the marker on the page, and reading progress.
enum Theme {
    static let uiAccent = UIColor(named: "AccentColor") ?? .systemGreen
    static let uiDesk = dynamic("DFE5E2", "121615")
    static let uiFixation = dynamic("DE2F28", "FF5E52")

    static let accent = Color(uiAccent)
    /// Behind white text. The accent itself lightens in dark mode, where white on it would be too faint.
    static let accentFill = Color(dynamic("0B6E55", "17805F"))
    static let desk = Color(uiDesk)
    static let surface = Color(dynamic("F8FAF9", "1B201F"))
    static let ink = Color(dynamic("17211E", "E6ECE9"))
    static let quiet = Color(dynamic("56635E", "98A6A0"))
    static let hairline = Color(dynamic("C6CFCB", "313937"))
    static let fixation = Color(uiFixation)

    private static func dynamic(_ light: String, _ dark: String) -> UIColor {
        UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) }
    }
}

extension View {
    /// The floating bars over the canvas.
    @ViewBuilder func floatingBar() -> some View {
        if #available(iOS 26, macCatalyst 26, *) {
            glassEffect(.regular.tint(Theme.surface.opacity(0.72)).interactive(), in: .capsule)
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
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ symbol: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarIcon(symbol: symbol, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(Text(title))
    }
}

struct BarIcon: View {
    let symbol: String
    var isOn = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isOn ? Color.white : Theme.ink)
            .frame(width: 40, height: 40)
            .background(isOn ? Theme.accentFill : .clear, in: .circle)
            .contentShape(.circle)
    }
}
