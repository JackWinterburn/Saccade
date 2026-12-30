import SwiftUI
import UIKit

/// The sizes of text in the app.
enum KitText: CaseIterable {
    case screen, panel, field, section, body, button, description, detail, label

    var size: CGFloat {
        switch self {
        case .screen: 26
        case .panel: 18
        case .field: 20
        case .section: 16
        case .body, .button: 15
        case .description: 14
        case .detail, .label: 13
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .screen: 34
        case .panel: 26
        case .field: 28
        case .section: 23
        case .body, .button: 21
        case .description: 20
        case .detail, .label: 18
        }
    }

    var weight: Font.Weight {
        switch self {
        case .screen, .panel, .section: .semibold
        case .button, .label: .medium
        case .field, .body, .description, .detail: .regular
        }
    }

    var tracking: CGFloat { self == .screen ? -0.39 : 0 }

    /// The system style each one grows with.
    var textStyle: Font.TextStyle {
        switch self {
        case .screen: .title
        case .panel, .field: .title3
        case .section: .headline
        case .body, .button: .body
        case .description: .subheadline
        case .detail, .label: .footnote
        }
    }

    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .screen: .title1
        case .panel, .field: .title3
        case .section: .headline
        case .body, .button: .body
        case .description: .subheadline
        case .detail, .label: .footnote
        }
    }
}

/// The names of the font files' faces.
private enum KitFace {
    static func inter(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium: "Inter-Medium"
        case .semibold: "Inter-SemiBold"
        case .bold, .heavy, .black: "Inter-Bold"
        default: "Inter-Regular"
        }
    }

    static func serif(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium, .semibold: "SourceSerif4-SemiBold"
        case .bold, .heavy, .black: "SourceSerif4-Bold"
        default: "SourceSerif4-Regular"
        }
    }

    static func mono(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium, .semibold: "JetBrainsMono-SemiBold"
        case .bold, .heavy, .black: "JetBrainsMono-Bold"
        default: "JetBrainsMono-Regular"
        }
    }
}

extension Font {
    static func kit(_ style: KitText, weight: Font.Weight? = nil, scale: CGFloat = 1) -> Font {
        .custom(KitFace.inter(weight ?? style.weight), size: style.size * scale, relativeTo: style.textStyle)
    }

    static func kitSerif(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(KitFace.serif(weight), size: size, relativeTo: style)
    }

    static func kitMono(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(KitFace.mono(.regular), size: size, relativeTo: style)
    }
}

extension UIFont {
    static func kit(_ style: KitText, weight: UIFont.Weight? = nil) -> UIFont {
        let face = switch weight {
        case nil: KitFace.inter(style.weight)
        case .some(.medium): "Inter-Medium"
        case .some(.semibold): "Inter-SemiBold"
        case .some(.bold), .some(.heavy), .some(.black): "Inter-Bold"
        default: "Inter-Regular"
        }
        let font = UIFont(name: face, size: style.size) ?? .systemFont(ofSize: style.size, weight: weight ?? .regular)
        return UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(for: font)
    }
}

extension View {
    /// Font, colour, line height and tracking together.
    func kitText(_ style: KitText, color: Color = Theme.ink) -> some View { modifier(KitTextStyling(style: style, color: color)) }
}

private struct KitTextStyling: ViewModifier {
    let style: KitText
    let color: Color
    /// A hundred points as they stand at the reader's text size, so spacing grows with the words.
    @ScaledMetric private var hundred: CGFloat

    init(style: KitText, color: Color) {
        (self.style, self.color) = (style, color)
        _hundred = ScaledMetric(wrappedValue: 100, relativeTo: style.textStyle)
    }

    func body(content: Content) -> some View {
        // Inter's own lines are 1.21 times its size.
        let scale = hundred / 100, spacing = max(style.lineHeight - style.size * 1.21, 0)
        content.font(.kit(style)).foregroundStyle(color).lineSpacing(spacing * scale).tracking(style.tracking * scale)
    }
}
