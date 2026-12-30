import SwiftUI
import UIKit

/// A field for one line after another. Return hands over the line and leaves the field empty in the same moment, with the caret
/// still in it, so nothing typed straight after is lost. SwiftUI's own lets go of the keyboard, or empties itself a little later.
struct LineField: UIViewRepresentable {
    @Binding var text: String
    let prompt: String
    /// What it's called when that isn't the prompt.
    var label: String?
    var corrects = true
    var focusesAtOnce = false
    /// More than one if several were pasted.
    let onLines: ([String]) -> Void
    /// Return with nothing typed, Escape, or the keyboard going elsewhere with nothing typed.
    var onEnd: () -> Void = {}
    /// Only Return with nothing typed, or Escape.
    var onDone: () -> Void = {}
    /// Whether the caret is in it, for whoever draws its focus ring.
    var onFocus: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.coordinator = context.coordinator
        field.font = .kit(.body)
        field.textColor = Theme.uiInk
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .done
        field.attributedPlaceholder = NSAttributedString(string: prompt, attributes: [.foregroundColor: Theme.uiInkThree])
        field.accessibilityLabel = label ?? prompt
        if !corrects { field.autocorrectionType = .no }
        field.focusesAtOnce = focusesAtOnce
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        // Not in the middle of putting a letter together from several keys.
        if field.text != text, field.markedTextRange == nil { field.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: field.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LineField
        init(_ parent: LineField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }

        private func empty(_ field: UITextField) {
            field.text = ""
            parent.text = ""
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            let line = (field.text ?? "").trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { escape(field); return false }
            parent.onLines([line])
            empty(field)
            return false
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString words: String) -> Bool {
            let lines = words.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.allSatisfy(\.isWhitespace) }
            guard lines.count > 1 else { return true }
            // They go in at the caret, so what's before it starts the first and what's after it ends the last.
            let all = (field.text ?? "") as NSString
            let first = all.substring(to: range.location) + lines[0], last = lines[lines.count - 1] + all.substring(from: NSMaxRange(range))
            parent.onLines(([first] + lines.dropFirst().dropLast() + [last]).map { $0.trimmingCharacters(in: .whitespaces) })
            empty(field)
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) { parent.onFocus(true) }

        func textFieldDidEndEditing(_ field: UITextField) {
            parent.onFocus(false)
            if field.text?.isEmpty != false { parent.onEnd() }
        }

        func escape(_ field: UITextField) {
            empty(field)
            field.resignFirstResponder()
            parent.onDone()
        }
    }

    final class Field: UITextField {
        weak var coordinator: Coordinator?
        var focusesAtOnce = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, focusesAtOnce else { return }
            focusesAtOnce = false
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }

        override var keyCommands: [UIKeyCommand]? {
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(leave))
            escape.wantsPriorityOverSystemBehavior = true
            return (super.keyCommands ?? []) + [escape]
        }

        @objc private func leave() { coordinator?.escape(self) }
    }
}
