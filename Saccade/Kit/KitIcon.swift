import SwiftUI
import UIKit

/// One of our drawings, under the name of the SF Symbol it stands for. A saved callout icon can be any symbol, so a name
/// without a drawing shows the system's.
struct KitIcon: View {
    private let name: String
    @ScaledMetric private var size: CGFloat

    init(_ name: String, size: CGFloat = 19) {
        self.name = name
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Group {
            if UIImage(named: "kit." + name) != nil {
                Image("kit." + name).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: name).resizable().scaledToFit().padding(size / 12)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension UIImage {
    private static let kitCache = NSCache<NSString, UIImage>()

    /// A drawing at the size asked for, always a template.
    static func kit(_ name: String, size: CGFloat = 19) -> UIImage? {
        let key = "\(name) \(size)" as NSString
        if let cached = kitCache.object(forKey: key) { return cached }
        let box = CGRect(x: 0, y: 0, width: size, height: size)
        let image = UIImage(named: "kit." + name).map { drawing in UIGraphicsImageRenderer(bounds: box).image { _ in drawing.draw(in: box) } }
            ?? UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.85))
        guard let template = image?.withRenderingMode(.alwaysTemplate) else { return nil }
        kitCache.setObject(template, forKey: key)
        return template
    }
}

extension Image {
    /// A plain image, because the system's context menus drop anything with a size put on it.
    fileprivate static func kit(_ name: String) -> Image {
        Image(uiImage: UIImage.kit(name, size: UIFontMetrics(forTextStyle: .body).scaledValue(for: 19)) ?? UIImage())
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: LocalizedStringKey, kit name: String) {
        self.init { Text(title) } icon: { Image.kit(name) }
    }

    @_disfavoredOverload init(_ title: some StringProtocol, kit name: String) {
        self.init { Text(title) } icon: { Image.kit(name) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, kit name: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, kit: name) }
    }

    @_disfavoredOverload init(_ title: some StringProtocol, kit name: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, kit: name) }
    }
}
