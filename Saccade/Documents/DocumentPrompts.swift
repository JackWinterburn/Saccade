import Forme
import SwiftUI

/// What an open document has to ask, in the kit's dialog. Forme asks through it too.
@MainActor @Observable
final class DocumentPrompts: BlockPrompts {
    /// Whether the document is on screen, so there's somewhere to ask.
    @ObservationIgnored var isShown = false
    var isAsking = false
    /// Kept after it's answered, so the dialog doesn't empty while it goes.
    private(set) var prompt: BlockPrompt?
    /// What's in the fields.
    var typed: [String] = []
    @ObservationIgnored private var waiting: [BlockPrompt] = []

    func ask(_ prompt: BlockPrompt) {
        waiting.append(prompt)
        next()
    }

    func choose(_ button: BlockPrompt.Button) {
        button.choose(typed)
        next()
    }

    private func next() {
        guard !isAsking, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        prompt = next
        typed = next.fields.map(\.text)
        isAsking = true
    }

    /// Whether a very large file should be added. With nowhere to ask, it isn't.
    func askAboutLarge(_ name: String, _ bytes: Int) async -> Bool {
        guard isShown else { return false }
        let message = "“\(name)” is \(bytes.formatted(.byteCount(style: .file))). It’s copied into this document, and takes up that much room on every device the document is on."
        return await withCheckedContinuation { done in
            ask(BlockPrompt("Add a large file?", message: message, buttons: [
                BlockPrompt.Button("Cancel", role: .cancel) { _ in done.resume(returning: false) },
                BlockPrompt.Button("Add", role: .main) { _ in done.resume(returning: true) },
            ]))
        }
    }
}

/// Shows what there is to ask.
struct PromptDialog: ViewModifier {
    @Bindable var prompts: DocumentPrompts

    func body(content: Content) -> some View {
        content.kitDialog(prompts.prompt?.title ?? "", isPresented: $prompts.isAsking, presenting: prompts.prompt) { prompt in
            ForEach(Array(prompt.fields.indices), id: \.self) { field(prompt.fields[$0], at: $0) }
            ForEach(Array(order(prompt).indices), id: \.self) { button(order(prompt)[$0]) }
        } message: { prompt in
            if let message = prompt.message { Text(message) }
        }
    }

    /// The main button first, so that it's the one Return presses.
    private func order(_ prompt: BlockPrompt) -> [BlockPrompt.Button] {
        prompt.buttons.filter { $0.role == .main } + prompt.buttons.filter { $0.role != .main }
    }

    private func field(_ field: BlockPrompt.Field, at index: Int) -> some View {
        let text = Binding { prompts.typed.indices.contains(index) ? prompts.typed[index] : "" } set: { new in
            if prompts.typed.indices.contains(index) { prompts.typed[index] = new }
        }
        return TextField(field.placeholder, text: text)
            .keyboardType(field.keyboard)
            .textInputAutocapitalization(field.capitalization == UITextAutocapitalizationType.none ? .never : .sentences)
            .autocorrectionDisabled(field.correction == .no)
            // The alert this stands in for could empty such a field in one touch.
            .overlay(alignment: .trailing) {
                if field.clears, !text.wrappedValue.isEmpty { KitIconButton("Clear text", "xmark") { text.wrappedValue = "" } }
            }
    }

    private func button(_ button: BlockPrompt.Button) -> some View {
        let role: ButtonRole? = switch button.role {
        case .cancel: .cancel
        case .delete: .destructive
        case .main, .plain: nil
        }
        return Button(button.title, role: role) { prompts.choose(button) }
    }
}
