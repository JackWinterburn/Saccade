import SwiftUI
import UIKit

/// The top of a screen: its title, with its buttons on the right, or underneath where there's no room.
struct KitHeader<Buttons: View>: View {
    private let title: String
    private let subtitle: String?
    private let back: (name: String, action: () -> Void)?
    private let buttons: Buttons

    init(_ title: String, subtitle: String? = nil, back: (name: String, action: () -> Void)? = nil, @ViewBuilder buttons: () -> Buttons) {
        (self.title, self.subtitle, self.back, self.buttons) = (title, subtitle, back, buttons())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let back {
                Button(back.name, kit: "chevron.left", action: back.action).buttonStyle(.kit(.quiet)).padding(.leading, -18)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    words.fixedSize()
                    Spacer(minLength: 16)
                    buttons
                }
                VStack(alignment: .leading, spacing: 8) {
                    words
                    // With no buttons there's no room left for them either.
                    if Buttons.self != EmptyView.self {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { buttons }
                            VStack(alignment: .leading, spacing: 8) { buttons }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A little smaller before it takes a second line.
            ViewThatFits(in: .horizontal) {
                ForEach([1, 0.9, 0.8], id: \.self) { scale in
                    Text(title).font(.kit(.screen, scale: scale)).kitText(.screen).lineLimit(1)
                }
                Text(title).font(.kit(.screen, scale: 0.8)).kitText(.screen)
            }
            .accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).kitText(.detail, color: Theme.inkThree) }
        }
        .frame(minHeight: 44, alignment: .leading)
    }
}

extension KitHeader where Buttons == EmptyView {
    init(_ title: String, subtitle: String? = nil, back: (name: String, action: () -> Void)? = nil) {
        self.init(title, subtitle: subtitle, back: back) {}
    }
}

/// A sheet with a title and its buttons.
struct KitSheet<Content: View>: View {
    private let title: Text
    private let cancel: (() -> Void)?
    private let done: (title: LocalizedStringKey, isEnabled: Bool, action: () -> Void)?
    private let content: Content

    init(_ title: LocalizedStringKey, cancel: (() -> Void)? = nil, done: (title: LocalizedStringKey, isEnabled: Bool, action: () -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        (self.title, self.cancel, self.done, self.content) = (Text(title), cancel, done, content())
    }

    @_disfavoredOverload init(_ title: some StringProtocol, cancel: (() -> Void)? = nil, done: (title: LocalizedStringKey, isEnabled: Bool, action: () -> Void)? = nil,
                              @ViewBuilder content: () -> Content) {
        (self.title, self.cancel, self.done, self.content) = (Text(title), cancel, done, content())
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    cancelButton
                    heading.fixedSize().frame(maxWidth: .infinity)
                    doneButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    HStack {
                        cancelButton
                        Spacer()
                        doneButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.paper)
    }

    private var heading: some View { title.kitText(.panel).accessibilityAddTraits(.isHeader) }

    @ViewBuilder private var cancelButton: some View {
        if let cancel { Button("Cancel", action: cancel).buttonStyle(.kit(.quiet)).keyboardShortcut(.cancelAction) }
    }

    @ViewBuilder private var doneButton: some View {
        if let done { Button(done.title, action: done.action).buttonStyle(.kit(.main)).keyboardShortcut(.defaultAction).disabled(!done.isEnabled) }
    }
}

extension View {
    /// Hides the navigation bar, keeping the swipe back from the edge, which the system drops along with its bar.
    func kitHidesBar() -> some View {
        toolbar(.hidden, for: .navigationBar).background(KitSwipeBack().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct KitSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            allow()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            allow()
        }

        private func allow() {
            guard let navigation = navigationController, let swipe = navigation.interactivePopGestureRecognizer else { return }
            // The recogniser doesn't keep hold of its delegate, so the navigation controller does, for as long as it lasts.
            let delegate = objc_getAssociatedObject(navigation, &Delegate.key) as? Delegate ?? Delegate(navigation)
            objc_setAssociatedObject(navigation, &Delegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            swipe.delegate = delegate
        }
    }

    final class Delegate: NSObject, UIGestureRecognizerDelegate {
        static var key: UInt8 = 0
        private weak var navigation: UINavigationController?

        init(_ navigation: UINavigationController) { self.navigation = navigation }

        /// Only with somewhere to go back to, or the swipe leaves the app stuck.
        func gestureRecognizerShouldBegin(_ recogniser: UIGestureRecognizer) -> Bool { (navigation?.viewControllers.count ?? 0) > 1 }
    }
}
