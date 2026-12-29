import SwiftUI

/// A text field with its name above and, when something's wrong, why below.
struct KitField: View {
    private let label: LocalizedStringKey
    @Binding private var text: String
    private let prompt: String
    private let problem: String?
    private let showsLabel: Bool
    @FocusState private var isFocused: Bool

    init(_ label: LocalizedStringKey, text: Binding<String>, prompt: String = "", problem: String? = nil, showsLabel: Bool = true) {
        (self.label, self.prompt, self.problem, self.showsLabel) = (label, prompt, problem, showsLabel)
        _text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsLabel { Text(label).kitText(.label).accessibilityHidden(true) }
            TextField(text: $text, prompt: Text(prompt).foregroundStyle(Theme.inkThree)) { Text(label) }
                .focused($isFocused)
                .kitFieldLook(problem: problem != nil, isFocused: isFocused)
                .accessibilityLabel(Text(label))
                .accessibilityHint(problem ?? "")
            if let problem { Text(problem).kitText(.detail, color: Theme.red).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

extension View {
    /// What every place to type looks like.
    func kitFieldLook(problem: Bool = false, isFocused: Bool = false) -> some View {
        textFieldStyle(.plain)
            .kitText(.body)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Theme.card, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(problem ? Theme.red : Theme.edge, lineWidth: problem ? 2 : 1).allowsHitTesting(false))
            .overlay { if isFocused { KitRing(radius: 12) } }
    }
}

/// The search box, with a button to clear it.
struct KitSearchField: View {
    private let prompt: String
    @Binding private var text: String
    private let focused: FocusState<Bool>.Binding

    init(_ prompt: String, text: Binding<String>, focused: FocusState<Bool>.Binding) {
        (self.prompt, self.focused) = (prompt, focused)
        _text = text
    }

    var body: some View {
        HStack(spacing: 8) {
            KitIcon("magnifyingglass", size: 17).foregroundStyle(Theme.inkThree)
            TextField(text: $text, prompt: Text(prompt).foregroundStyle(Theme.inkThree)) { Text(prompt) }
                .textFieldStyle(.plain)
                .kitText(.body)
                .focused(focused)
                .submitLabel(.search)
                .accessibilityLabel(prompt)
                .accessibilityAddTraits(.isSearchField)
                .frame(minHeight: 44)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = true
                } label: {
                    KitIcon("xmark.circle.fill").foregroundStyle(Theme.inkThree).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 12))
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty ? 14 : 0)
        .background(Theme.card, in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .onTapGesture { focused.wrappedValue = true }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.edge).allowsHitTesting(false))
        .overlay { if focused.wrappedValue { KitRing(radius: 12) } }
    }
}
