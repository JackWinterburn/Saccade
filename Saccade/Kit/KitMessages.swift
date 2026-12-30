import SwiftUI

/// What just happened, in a few words, with the way back where there is one. The icon takes the colour of its surroundings.
struct KitNotice: View {
    private let text: String
    private let icon: String
    private let undo: (() -> Void)?

    init(_ text: String, icon: String, undo: (() -> Void)? = nil) {
        (self.text, self.icon, self.undo) = (text, icon, undo)
    }

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // One under another for very large text, or the words are cut in two to fit side by side.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            KitIcon(icon)
            Text(text).kitText(.body).frame(maxWidth: .infinity, alignment: .leading)
            if let undo {
                Button(action: undo) { Text("Undo").underline().kitText(.button).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                    .buttonStyle(KitBareStyle(radius: 8))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .kitFloating(radius: 16)
        .accessibilityElement(children: .contain)
        // It comes and goes by itself, so VoiceOver has to be told.
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// How far along something is, always with a number or words. Without a value it pulses, unless Reduce Motion is on.
struct KitProgress: View {
    private let title: Text
    private let value: Double?
    private let text: String
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isDim = false

    init(_ title: LocalizedStringKey, value: Double?, text: String) { (self.title, self.value, self.text) = (Text(title), value, text) }

    @_disfavoredOverload init(_ title: some StringProtocol, value: Double?, text: String) { (self.title, self.value, self.text) = (Text(title), value, text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    title.kitText(.body).fixedSize()
                    Spacer(minLength: 0)
                    words.fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) {
                    title.kitText(.body)
                    words
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.well)
                    Capsule().fill(Theme.ink)
                        .frame(width: space.size.width * min(max(value ?? 0.35, 0), 1))
                        .opacity(value == nil && isDim ? 0.3 : 1)
                }
                .overlay(Capsule().strokeBorder(Theme.edge))
            }
            .frame(height: 8)
        }
        .onAppear { pulse() }
        .onChange(of: value == nil) { pulse() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var words: some View { Text(text).kitText(.body).monospacedDigit() }

    private func pulse() {
        isDim = false
        if value == nil, !reducesMotion { withAnimation(.easeInOut(duration: 1).repeatForever()) { isDim = true } }
    }
}

/// A small wait, for inside a button. It takes the button's colour.
struct KitBusy: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isMoving = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 16, height: 16)
            .rotationEffect(.degrees(isMoving && !reducesMotion ? 360 : 0))
            .opacity(isMoving && reducesMotion ? 0.3 : 1)
            .onAppear {
                withAnimation(reducesMotion ? .easeInOut(duration: 1).repeatForever() : .linear(duration: 0.9).repeatForever(autoreverses: false)) { isMoving = true }
            }
            .accessibilityElement()
            .accessibilityLabel("Working")
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A place with nothing in it, and the way to put something there.
struct KitEmpty<Action: View>: View {
    private let title: Text
    private let icon: String
    private let text: Text
    private let button: Action

    init(_ title: LocalizedStringKey, icon: String, text: LocalizedStringKey, @ViewBuilder button: () -> Action) {
        (self.title, self.icon, self.text, self.button) = (Text(title), icon, Text(text), button())
    }

    @_disfavoredOverload init(_ title: some StringProtocol, icon: String, text: some StringProtocol, @ViewBuilder button: () -> Action) {
        (self.title, self.icon, self.text, self.button) = (Text(title), icon, Text(text), button())
    }

    var body: some View {
        VStack(spacing: 8) {
            KitIcon(icon, size: 32).foregroundStyle(Theme.inkThree)
            title.kitText(.panel).accessibilityAddTraits(.isHeader)
            text.kitText(.description, color: Theme.inkTwo)
            button.padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(24)
    }
}

extension KitEmpty where Action == EmptyView {
    init(_ title: LocalizedStringKey, icon: String, text: LocalizedStringKey) { self.init(title, icon: icon, text: text) {} }

    @_disfavoredOverload init(_ title: some StringProtocol, icon: String, text: some StringProtocol) { self.init(title, icon: icon, text: text) {} }
}

/// A small word about something, on its colour if it has one.
struct KitTag: View {
    private let text: String
    private let color: Color?
    private let isTight: Bool

    /// - Parameter isTight: For somewhere narrow, such as a day on a calendar, where the words need the room.
    init(_ text: String, color: Color? = nil, isTight: Bool = false) { (self.text, self.color, self.isTight) = (text, color, isTight) }

    var body: some View {
        Text(text)
            .kitText(.label, color: color.map { Color(Self.words(UIColor($0))) } ?? Theme.ink)
            .padding(.horizontal, isTight ? 6 : 12)
            .padding(.vertical, 4)
            .frame(minHeight: 28)
            .background(color.map { Color(Self.fill(UIColor($0))) } ?? Theme.well, in: .rect(cornerRadius: 10))
    }

    /// All of a tag has its colour: soft behind the words, and deep enough in them to be read.
    static func fill(_ color: UIColor) -> UIColor { Theme.uiCard.mixed(with: color, by: 0.28) }
    static func words(_ color: UIColor) -> UIColor { color.mixed(with: Theme.uiInk, by: 0.45) }
}
