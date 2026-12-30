import SwiftUI
import UIKit

extension Animation {
    /// Opening and closing.
    static let kitOpen = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
    /// Something being pressed.
    static let kitPress = Animation.easeOut(duration: 0.15)
}

/// The kit's three levels: flat for cards, paper for pictures of pages, floating for whatever is on top.
extension View {
    func kitCard(radius: CGFloat = 16) -> some View {
        background(Theme.card, in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.hairline).allowsHitTesting(false))
    }

    func kitPaper(radius: CGFloat = 8) -> some View {
        background { RoundedRectangle(cornerRadius: radius).fill(Theme.card).shadow(color: .black.opacity(0.08), radius: 1, y: 1) }
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(KitShade.ring).allowsHitTesting(false))
    }

    func kitFloating(radius: CGFloat = 16) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius).fill(Theme.card)
                .shadow(color: KitShade.near, radius: 2, y: 2)
                .shadow(color: KitShade.far, radius: 18, y: 16)
        }
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(KitShade.ring).allowsHitTesting(false))
    }
}

private enum KitShade {
    static let ring = shade(.black, 0.07, dark: .white, 0.14)
    static let near = shade(.black, 0.05, dark: .black, 0.05)
    static let far = shade(.black, 0.16, dark: .black, 0.7)

    private static func shade(_ light: UIColor, _ strength: CGFloat, dark: UIColor, _ darkStrength: CGFloat) -> Color {
        let light = light.withAlphaComponent(strength), dark = dark.withAlphaComponent(darkStrength)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}
