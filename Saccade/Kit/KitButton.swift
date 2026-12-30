import SwiftUI
import UIKit

enum KitButtonKind {
    /// Solid ink, one to a screen.
    case main
    /// Outlined.
    case plain
    /// No outline.
    case quiet
    /// Red, only for what can't be undone.
    case delete
}

struct KitButtonStyle: ButtonStyle {
    var kind = KitButtonKind.plain
    /// As wide as it's allowed to be.
    var fills = false

    func makeBody(configuration: Configuration) -> some View { Face(kind: kind, fills: fills, configuration: configuration) }

    /// A view of its own, because a style can't read the environment itself.
    private struct Face: View {
        let kind: KitButtonKind
        let fills: Bool
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.kit(.button))
                .foregroundStyle(words)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(maxWidth: fills ? .infinity : nil, minHeight: 44)
                .background(fill, in: .rect(cornerRadius: 12))
                .overlay { if kind == .plain, isEnabled { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.edge) } }
                .kitRing(when: isFocused, radius: 12)
                .contentShape(.rect(cornerRadius: 12))
                .kitPressed(configuration.isPressed)
                .onHover { isHovered = $0 }
        }

        private var words: Color {
            guard isEnabled else { return Theme.inkThree }
            return switch kind {
            case .main, .delete: Theme.onInk
            case .plain, .quiet: Theme.ink
            }
        }

        private var fill: Color {
            guard isEnabled else { return Theme.well }
            let isOver = isHovered || configuration.isPressed
            return switch kind {
            case .main: Theme.ink
            case .delete: Theme.redFill
            case .plain: isOver ? Theme.selected : Theme.card
            case .quiet: isOver ? Theme.selected : .clear
            }
        }
    }
}

extension ButtonStyle where Self == KitButtonStyle {
    static func kit(_ kind: KitButtonKind = .plain, fills: Bool = false) -> KitButtonStyle { KitButtonStyle(kind: kind, fills: fills) }
}

extension View {
    /// The shrink of a press. With Reduce Motion it only fades.
    func kitPressed(_ isPressed: Bool) -> some View { modifier(KitPressed(isPressed: isPressed)) }

    /// The kit's ring for anything else that takes the keyboard's focus. Put it on the view that's focusable.
    func kitFocusRing(radius: CGFloat) -> some View { modifier(KitFocusRing(radius: radius)) }
}

private struct KitPressed: ViewModifier {
    let isPressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reducesMotion ? 0.97 : 1)
            .opacity(isPressed && reducesMotion ? 0.7 : 1)
            .animation(.kitPress, value: isPressed)
    }
}

/// Three points of ink, three points outside whatever it's laid over.
struct KitRing: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius + 6).strokeBorder(Theme.ink, lineWidth: 3).padding(-6).allowsHitTesting(false)
    }
}

extension View {
    /// The ring of a button or switch, going by `\.isFocused`. That's also true of everything inside a focused view, such as a
    /// database in a document being typed in, so the ring first asks what the system has in focus.
    func kitRing(when isFocused: Bool, radius: CGFloat) -> some View {
        overlay { if isFocused { KitOwnRing(radius: radius) } }
    }
}

private struct KitOwnRing: View {
    let radius: CGFloat
    @State private var isOwn = false

    var body: some View {
        KitRing(radius: radius).opacity(isOwn ? 1 : 0)
            .background(KitFocusProbe { isOwn = $0 }.allowsHitTesting(false).accessibilityHidden(true))
    }
}

/// Says whether the focus is the control's own. It isn't when what's focused is a view that this one is inside: a SwiftUI
/// control is never one of those.
private struct KitFocusProbe: UIViewRepresentable {
    let found: (Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.found = found
        view.ask()
    }

    final class Probe: UIView {
        var found: (Bool) -> Void = { _ in }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            // The focus can move from the view around to the control while the ring stays up.
            NotificationCenter.default.addObserver(self, selector: #selector(ask), name: UIFocusSystem.didUpdateNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            ask()
        }

        /// Once whatever is changing has changed.
        @objc func ask() {
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil else { return }
                let around = UIFocusSystem.focusSystem(for: self)?.focusedItem as? UIView
                found(around.map { !self.isDescendant(of: $0) } ?? true)
            }
        }
    }
}

private struct KitFocusRing: ViewModifier {
    let radius: CGFloat
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.focused($isFocused).focusEffectDisabled().overlay { if isFocused { KitRing(radius: radius) } }
    }
}

/// An icon button. Its name is what VoiceOver reads and what shows when the pointer rests on it.
struct KitIconButton: View {
    private let title: LocalizedStringKey
    private let icon: String
    private let isOn: Bool
    private let size: CGFloat
    private let showsName: Bool
    private let shortcut: String?
    private let action: () -> Void

    init(_ title: LocalizedStringKey, _ icon: String, isOn: Bool = false, size: CGFloat = 44, showsName: Bool = false, shortcut: String? = nil,
         action: @escaping () -> Void) {
        (self.title, self.icon, self.isOn, self.size) = (title, icon, isOn, size)
        (self.showsName, self.shortcut, self.action) = (showsName, shortcut, action)
    }

    var body: some View {
        Button(action: action) { KitIconFace(icon: icon, isOn: isOn, size: size, name: showsName ? title : nil) }
            .buttonStyle(KitIconStyle(isOn: isOn))
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(shortcut.map { Text("\(Text(title)), \($0)") } ?? Text(title))
            .accessibilityShowsLargeContentViewer {
                KitIcon(icon, size: 22)
                Text(title)
            }
    }
}

/// What a bar's button shows. Bars stop growing before they run off the screen, and holding a button shows it large instead.
struct KitIconFace: View {
    let icon: String
    var isOn = false
    var size: CGFloat = 44
    var name: LocalizedStringKey?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 8) {
            KitIcon(icon, size: name == nil ? 22 : 19)
            if let name { Text(name).font(.kit(.button)) }
        }
        .foregroundStyle(isEnabled ? isOn ? Theme.onInk : Theme.ink : Theme.edge)
        .padding(.horizontal, name == nil ? 0 : 14)
        .frame(minWidth: size, minHeight: size)
        .background(isOn ? isEnabled ? Theme.ink : Theme.well : .clear, in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct KitIconStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View { Face(isOn: isOn, configuration: configuration) }

    private struct Face: View {
        let isOn: Bool
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(!isOn && isEnabled && (isHovered || configuration.isPressed) ? Theme.selected : .clear, in: .rect(cornerRadius: 12))
                .kitRing(when: isFocused, radius: 12)
                .kitPressed(configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}
