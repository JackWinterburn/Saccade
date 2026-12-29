import GameController
import SwiftUI
import UIKit

enum KitKey {
    case up, down, left, right, confirm, cancel
}

/// Takes a keyboard's keys for something open over the screen, and hands the keyboard back afterwards.
///
/// It only does so when there's a keyboard to take them from, so opening a menu while typing never drops the on-screen one.
struct KitKeys: UIViewRepresentable {
    /// Given the keyboard back through this once whatever's open has gone.
    let keeper: KitKeyKeeper
    let press: (KitKey) -> Void

    func makeUIView(context: Context) -> KitKeyView {
        let view = KitKeyView()
        view.keeper = keeper
        return view
    }

    func updateUIView(_ view: KitKeyView, context: Context) { view.press = press }
}

@MainActor final class KitKeyKeeper {
    fileprivate weak var previous: UIResponder?

    /// Gives the keyboard back to whatever had it.
    func giveBack() {
        previous?.becomeFirstResponder()
        previous = nil
    }

    fileprivate func take(by view: KitKeyView) {
        let current = UIResponder.kitFirst
        if current !== view { previous = current }
        view.becomeFirstResponder()
    }
}

final class KitKeyView: UIView {
    var press: (KitKey) -> Void = { _ in }
    fileprivate weak var keeper: KitKeyKeeper?

    private static let keys: [(String, KitKey)] = [
        (UIKeyCommand.inputUpArrow, .up), (UIKeyCommand.inputDownArrow, .down), (UIKeyCommand.inputLeftArrow, .left),
        (UIKeyCommand.inputRightArrow, .right), ("\r", .confirm), (" ", .confirm), (UIKeyCommand.inputEscape, .cancel),
    ]

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        Self.keys.map { input, _ in
            let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(pressed))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if targetEnvironment(macCatalyst)
        let hasKeyboard = true
        #else
        let hasKeyboard = GCKeyboard.coalesced != nil
        #endif
        if window != nil, hasKeyboard { keeper?.take(by: self) }
    }

    @objc private func pressed(_ command: UIKeyCommand) {
        if let key = Self.keys.first(where: { $0.0 == command.input })?.1 { press(key) }
    }
}

extension UIResponder {
    private static weak var kitFound: UIResponder?

    /// Whatever has the keyboard now. An action sent to nobody in particular arrives at it.
    fileprivate static var kitFirst: UIResponder? {
        kitFound = nil
        UIApplication.shared.sendAction(#selector(kitFind), to: nil, from: nil, for: nil)
        return kitFound
    }

    @objc private func kitFind() { UIResponder.kitFound = self }
}
