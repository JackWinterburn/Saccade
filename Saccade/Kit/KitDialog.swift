import SwiftUI

/// A question over the screen, in place of an alert, with the same shapes.
extension View {
    func kitDialog(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() }))
    }

    @_disfavoredOverload func kitDialog(_ title: some StringProtocol, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() }))
    }

    func kitDialog(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> some View,
                   @ViewBuilder message: @escaping () -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: actions, message: message))
    }

    @_disfavoredOverload func kitDialog(_ title: some StringProtocol, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> some View,
                                        @ViewBuilder message: @escaping () -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: actions, message: message))
    }

    func kitDialog<T>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: @escaping (T) -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: { if let data { actions(data) } }, message: { EmptyView() }))
    }

    @_disfavoredOverload func kitDialog<T>(_ title: some StringProtocol, isPresented: Binding<Bool>, presenting data: T?,
                                           @ViewBuilder actions: @escaping (T) -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: { if let data { actions(data) } }, message: { EmptyView() }))
    }

    func kitDialog<T>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: @escaping (T) -> some View,
                      @ViewBuilder message: @escaping (T) -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: { if let data { actions(data) } }, message: { if let data { message(data) } }))
    }

    @_disfavoredOverload func kitDialog<T>(_ title: some StringProtocol, isPresented: Binding<Bool>, presenting data: T?,
                                           @ViewBuilder actions: @escaping (T) -> some View, @ViewBuilder message: @escaping (T) -> some View) -> some View {
        modifier(KitDialog(title: Text(title), isPresented: isPresented, actions: { if let data { actions(data) } }, message: { if let data { message(data) } }))
    }
}

/// What a dialog on screen knows.
@MainActor @Observable final class KitDialogModel {
    /// A button as Return and Esc see it, brought up to date each time it's drawn.
    @MainActor final class Choice {
        var role: ButtonRole?
        var y: CGFloat = 0
        var isEnabled = true
        var action: () -> Void = {}
    }

    @ObservationIgnored var choices: [UUID: Choice] = [:]
    /// The first button without a role, which is the only solid one.
    private(set) var main: UUID?
    /// Puts the dialog away. Set by whatever is showing it.
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored private var pending: (() -> Void)?
    @ObservationIgnored private var isClosing = false
    /// The first field has the keyboard.
    @ObservationIgnored fileprivate var hasFocused = false

    nonisolated init() {}

    func open() { (choices, main, pending, isClosing, hasFocused) = ([:], nil, nil, false, false) }

    func place(_ choice: Choice, as id: UUID) {
        choices[id] = choice
        let first = choices.filter { $0.value.role == nil }.min { $0.value.y < $1.value.y }?.key
        if main != first { main = first }
    }

    /// Keeps the action until the dialog has gone, or a sheet or dialog it opens would be dropped. Only the first counts.
    func choose(_ action: (() -> Void)?) {
        guard !isClosing else { return }
        isClosing = true
        pending = action
        close()
    }

    /// Esc, or a touch outside: what Cancel does.
    func cancel() { choose(choices.values.first { $0.role == .cancel && $0.isEnabled }?.action) }

    /// Return: the main button, when there is one. Never one that deletes.
    func submit() {
        if let choice = main.flatMap({ choices[$0] }), choice.isEnabled { choose(choice.action) }
    }

    func gone() {
        guard let action = pending else { return }
        pending = nil
        // A turn later, when UIKit has finished taking the cover down.
        Task { action() }
    }
}

struct KitDialog<Actions: View, Message: View>: ViewModifier {
    let title: Text
    @Binding var isPresented: Bool
    let actions: () -> Actions
    let message: () -> Message
    @State private var model: KitDialogModel
    @State private var covers = false

    init(title: Text, isPresented: Binding<Bool>, model: KitDialogModel? = nil, @ViewBuilder actions: @escaping () -> Actions,
         @ViewBuilder message: @escaping () -> Message) {
        (self.title, self.actions, self.message) = (title, actions, message)
        _isPresented = isPresented
        _model = State(initialValue: model ?? KitDialogModel())
    }

    func body(content: Content) -> some View {
        content
            // Presented from a view of its own, so turning the system's animation off reaches nothing else.
            .background {
                Color.clear
                    .fullScreenCover(isPresented: $covers, onDismiss: model.gone) {
                        KitDialogCover(model: model, title: title, actions: actions, message: message) {
                            covers = false
                            isPresented = false
                        }
                        .presentationBackground(.clear)
                    }
                    .transaction(value: covers) { $0.disablesAnimations = true }
            }
            .onChange(of: isPresented, initial: true) { _, shows in
                if shows, !covers { model.open() }
                covers = shows
            }
    }
}

private struct KitDialogCover<Actions: View, Message: View>: View {
    let model: KitDialogModel
    let title: Text
    let actions: () -> Actions
    let message: () -> Message
    let close: () -> Void

    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AccessibilityFocusState private var readsTitle: Bool

    /// The same in light and dark: something behind has to get darker, not paler.
    private static var scrim: Color { Color(Theme.uiInk.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))).opacity(0.4) }

    var body: some View {
        ZStack {
            Self.scrim.ignoresSafeArea().opacity(isShown ? 1 : 0).accessibilityHidden(true)
            GeometryReader { space in
                ScrollView {
                    card
                        .opacity(isShown ? 1 : 0)
                        .scaleEffect(isShown || reducesMotion ? 1 : 0.96)
                        .padding(20)
                        .frame(maxWidth: .infinity, minHeight: space.size.height)
                        // A touch beside the card.
                        .background(Color.clear.contentShape(.rect).onTapGesture { model.cancel() }.accessibilityHidden(true))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background {
            Group {
                Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
                Button("OK") { model.submit() }.keyboardShortcut(.defaultAction)
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onAppear {
            model.close = {
                withAnimation(.kitOpen) { isShown = false } completion: { close() }
            }
            withAnimation(.kitOpen) { isShown = true }
            readsTitle = true
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            title.kitText(.panel).accessibilityAddTraits(.isHeader).accessibilityFocused($readsTitle)
            message().kitText(.description, color: Theme.inkTwo).padding(.top, 8)
            KitDialogColumn {
                actions()
                    .buttonStyle(KitDialogButtonStyle())
                    .textFieldStyle(KitDialogFieldStyle(title: title))
                    .onSubmit { model.submit() }
            }
            .padding(.top, 20)
        }
        .multilineTextAlignment(.leading)
        .padding(24)
        .frame(maxWidth: 360, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture {}
        .kitFloating(radius: 16)
        .environment(model)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { model.cancel() }
    }
}

/// Where each kind of thing goes: fields first, then the main button, the one that deletes and Cancel.
private struct KitDialogRank: LayoutValueKey {
    static let defaultValue = 0
}

private struct KitDialogColumn: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 312
        return CGSize(width: width, height: rows(subviews, width: width).last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in rows(subviews, width: bounds.width) {
            row.view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + row.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(view: LayoutSubview, y: CGFloat, height: CGFloat)] {
        var y: CGFloat = 0, last: Int?
        let ordered = subviews.enumerated().sorted { ($0.element[KitDialogRank.self], $0.offset) < ($1.element[KitDialogRank.self], $1.offset) }
        return ordered.map { _, view in
            let rank = view[KitDialogRank.self], height = view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            // A field's focus ring needs more room than lies between two buttons.
            if let last { y += last == 0 ? 16 : 8 }
            defer { (y, last) = (y + height, rank) }
            return (view, y, height)
        }
    }
}

private struct KitDialogButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(KitDialogModel.self) private var model: KitDialogModel?
        @Environment(\.isEnabled) private var isEnabled
        @State private var id = UUID()
        @State private var choice = KitDialogModel.Choice()

        var body: some View {
            let configuration = configuration
            (choice.role, choice.isEnabled, choice.action) = (configuration.role, isEnabled, { configuration.trigger() })
            // Taken apart out here: inside the button below, `configuration.label` would mean that button's own.
            return Group(subviews: configuration.label) { parts in button(parts) }
        }

        private func button(_ parts: SubviewsCollection) -> some View {
            let role = configuration.role
            return Button(role: role) { model?.choose(choice.action) } label: { HStack(spacing: 8) { ForEach(parts) { $0 } }.frame(maxWidth: .infinity) }
                .buttonStyle(.kit(role == .destructive ? .delete : role == nil && model?.main.map { $0 == id } != false ? .main : .plain, fills: true))
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                    choice.y = y
                    model?.place(choice, as: id)
                }
                .layoutValue(key: KitDialogRank.self, value: role == .cancel ? 3 : role == .destructive ? 2 : 1)
        }
    }
}

/// `TextFieldStyle` has no public way to make one; this is the one everybody uses.
private struct KitDialogFieldStyle: TextFieldStyle {
    /// The name for VoiceOver of a field with no prompt of its own, which otherwise reads only what's in it.
    let title: Text

    func _body(configuration: TextField<Self._Label>) -> some View { Face(field: configuration, title: title) }

    private struct Face<Field: View>: View {
        let field: Field
        let title: Text
        @Environment(KitDialogModel.self) private var model: KitDialogModel?
        @FocusState private var isFocused: Bool
        @State private var prompt = ""

        var body: some View {
            field.focused($isFocused).kitFieldLook(isFocused: isFocused)
                .accessibilityLabel(prompt.isEmpty ? title : Text(prompt))
                .background(KitPrompt { prompt = $0 }.accessibilityHidden(true))
                .onAppear {
                    guard model?.hasFocused == false else { return }
                    model?.hasFocused = true
                    isFocused = true
                }
        }
    }
}

/// Reads the prompt of the field it lies behind, which SwiftUI doesn't let a style ask for.
private struct KitPrompt: UIViewRepresentable {
    let found: (String) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) { view.found = found }

    final class Finder: UIView {
        var found: (String) -> Void = { _ in }

        override func layoutSubviews() {
            super.layoutSubviews()
            // A turn later, when the field is in place beside it.
            Task { [weak self] in self?.look() }
        }

        /// The nearest field over this one's own ground.
        private func look() {
            var around = superview
            while let view = around {
                if let field = field(in: view) { return found(field.placeholder ?? "") }
                around = view.superview
            }
        }

        private func field(in view: UIView) -> UITextField? {
            if let field = view as? UITextField, field.convert(field.bounds, to: self).intersects(bounds) { return field }
            return view.subviews.lazy.compactMap { self.field(in: $0) }.first
        }
    }
}
