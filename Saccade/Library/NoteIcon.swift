import SwiftUI

/// A document's own emoji, or the symbol for what kind of note it is.
struct NoteIcon: View {
    let note: Note
    let library: Library

    var body: some View {
        if let icon = library.icon(of: note) { Text(icon).accessibilityHidden(true) } else { Image(systemName: note.kind.symbol) }
    }
}

extension UIImage {
    /// An emoji as a picture, for menus, which show nothing else beside their words.
    convenience init?(emoji: String) {
        let words = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: 17)]), size = words.size()
        guard size.width > 0, size.height > 0, let image = UIGraphicsImageRenderer(size: size).image(actions: { _ in words.draw(at: .zero) }).cgImage else { return nil }
        self.init(cgImage: image, scale: UIGraphicsImageRendererFormat.preferred().scale, orientation: .up)
    }
}
