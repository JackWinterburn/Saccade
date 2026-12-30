import SwiftUI

/// The whole row is the switch: title on the left, a second `Text` in the label as its description.
struct KitToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reducesMotion
        @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColour

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Group(subviews: configuration.label) { parts in
                            ForEach(parts) { part in
                                if part.id == parts.first?.id {
                                    part.kitText(.body)
                                } else {
                                    part.kitText(.detail, color: Theme.inkThree)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    mark
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            .compositingGroup()
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }

        private var mark: some View {
            Capsule()
                .fill(configuration.isOn ? Theme.ink : .clear)
                .overlay { if !configuration.isOn { Capsule().strokeBorder(Theme.edge, lineWidth: 2) } }
                .frame(width: 52, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? Theme.onInk : Theme.edge)
                        .frame(width: 18, height: 18)
                        .overlay { if configuration.isOn, withoutColour { KitIcon("checkmark", size: 12).foregroundStyle(Theme.ink).dynamicTypeSize(.large) } }
                        .padding(6)
                }
                .animation(reducesMotion ? nil : .kitOpen, value: configuration.isOn)
        }
    }
}

extension ToggleStyle where Self == KitToggleStyle {
    static var kit: KitToggleStyle { KitToggleStyle() }
}

/// A press and a focus ring, and nothing else, for controls that draw themselves.
struct KitBareStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View { Face(radius: radius, configuration: configuration) }

    private struct Face: View {
        let radius: CGFloat
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label.overlay { if isFocused { KitRing(radius: radius) } }.kitPressed(configuration.isPressed)
        }
    }
}

/// A slider that always says its value in words.
struct KitSlider: View {
    private let title: LocalizedStringKey
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double?
    private let text: (Double) -> String
    private let onEditing: (Bool) -> Void
    private let inline: Bool
    /// The track's width when it's on one line with its words.
    private let trackWidth: CGFloat
    @State private var isEditing = false
    @GestureState private var isDragging = false
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool
    /// Room for the longest value on one line, so the track doesn't move under the finger as the words change.
    @ScaledMetric(relativeTo: .body) private var wordsWidth: CGFloat = 52

    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, text: @escaping (Double) -> String,
         onEditing: @escaping (Bool) -> Void = { _ in }, inline: Bool = false, trackWidth: CGFloat = 140) {
        (self.title, self.range, self.step, self.text, self.onEditing, self.inline) = (title, range, step, text, onEditing, inline)
        self.trackWidth = trackWidth
        _value = value
    }

    /// The nearest step within the range.
    static func snapped(_ value: Double, in range: ClosedRange<Double>, step: Double?) -> Double {
        var value = value
        if let step, step > 0 { value = range.lowerBound + ((value - range.lowerBound) / step).rounded() * step }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Where a touch at `x` puts the value, on a track whose thumb stops half its width short of each end.
    static func value(at x: CGFloat, width: CGFloat, in range: ClosedRange<Double>, step: Double?) -> Double {
        let part = width > 24 ? Double((x - 12) / (width - 24)) : 0
        return snapped(range.lowerBound + min(max(part, 0), 1) * (range.upperBound - range.lowerBound), in: range, step: step)
    }

    /// One press of an arrow key, or a VoiceOver swipe.
    static func nudged(_ value: Double, by direction: Double, in range: ClosedRange<Double>, step: Double?) -> Double {
        snapped(value + direction * (step ?? (range.upperBound - range.lowerBound) / 20), in: range, step: step)
    }

    var body: some View {
        Group {
            if inline {
                HStack(spacing: 12) {
                    Text(title).kitText(.body).fixedSize().accessibilityHidden(true)
                    track.frame(width: trackWidth)
                    words.fixedSize().frame(minWidth: wordsWidth, alignment: .leading).accessibilityHidden(true)
                }
            } else {
                stacked
            }
        }
        .compositingGroup()
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(title).kitText(.body).fixedSize()
                    Spacer(minLength: 0)
                    words.fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).kitText(.body)
                    words
                }
            }
            .accessibilityHidden(true)
            track
        }
    }

    private var words: some View { Text(text(value)).kitText(.body).monospacedDigit() }

    private var track: some View {
        GeometryReader { space in
            let width = space.size.width, span = range.upperBound - range.lowerBound
            let part = span > 0 ? (Self.snapped(value, in: range, step: nil) - range.lowerBound) / span : 0
            let x = 12 + CGFloat(part) * max(width - 24, 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.edge).frame(height: 4)
                Capsule().fill(Theme.ink).frame(width: x, height: 4)
                Circle().fill(Theme.ink).frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.card).padding(-3))
                    .overlay { if isFocused { KitRing(radius: 12) } }
                    .offset(x: x - 12)
            }
            .frame(width: width, height: space.size.height)
            .contentShape(.rect)
            .onTapGesture { set(Self.value(at: $0.x, width: width, in: range, step: step)) }
            // Far enough to tell it from the start of a scroll.
            .gesture(DragGesture(minimumDistance: 6).updating($isDragging) { _, dragging, _ in dragging = true }.onChanged { drag in
                if !isEditing {
                    guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                    isEditing = true
                    onEditing(true)
                }
                value = Self.value(at: drag.location.x, width: width, in: range, step: step)
            })
        }
        .frame(height: 44)
        // Also when the drag is taken away rather than ended.
        .onChange(of: isDragging) { _, dragging in
            if !dragging, isEditing {
                isEditing = false
                onEditing(false)
            }
        }
        .focusable(isEnabled, interactions: .edit)
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in nudge(-1) }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in nudge(1) }
        .accessibilityElement()
        .accessibilityLabel(Text(title))
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { _ = nudge($0 == .increment ? 1 : -1) }
    }

    /// A change in one go, told to whoever saves when a drag ends.
    private func set(_ new: Double) {
        onEditing(true)
        value = new
        onEditing(false)
    }

    private func nudge(_ direction: Double) -> KeyPress.Result {
        set(Self.nudged(value, by: direction, in: range, step: step))
        return .handled
    }
}

/// A whole number with a button either side of it.
struct KitStepper: View {
    private let title: LocalizedStringKey
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let step: Int
    private let text: (Int) -> String
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, text: @escaping (Int) -> String = { "\($0)" }) {
        (self.title, self.range, self.step, self.text) = (title, range, step, text)
        _value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                Text(title).kitText(.body).fixedSize()
                Spacer(minLength: 0)
                buttons
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).kitText(.body)
                buttons
            }
        }
        .frame(minHeight: 44)
        .compositingGroup()
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement()
        .accessibilityLabel(Text(title))
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            button("minus", by: -1).disabled(value <= range.lowerBound)
            Text(text(value)).kitText(.body).monospacedDigit().frame(minWidth: 56)
            button("plus", by: 1).disabled(value >= range.upperBound)
        }
    }

    private func button(_ icon: String, by direction: Int) -> some View {
        Button { move(direction) } label: { KitStepFace(icon: icon) }.buttonStyle(KitBareStyle(radius: 12))
    }

    private func move(_ direction: Int) { value = min(max(value + direction * step, range.lowerBound), range.upperBound) }
}

private struct KitStepFace: View {
    let icon: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        KitIcon(icon)
            .foregroundStyle(isEnabled ? Theme.ink : Theme.edge)
            .frame(minWidth: 44, minHeight: 44)
            .background(isEnabled ? Theme.card : Theme.well, in: .rect(cornerRadius: 12))
            .overlay { if isEnabled { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.edge) } }
            .contentShape(.rect)
    }
}

/// A few choices side by side. Where they don't fit, or the text is very large, they're a list.
struct KitSegments<Value: Hashable>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let options: [Value]
    private let name: (Value) -> String
    @Environment(\.dynamicTypeSize) private var textSize

    init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [Value], name: @escaping (Value) -> String) {
        (self.title, self.options, self.name) = (title, options, name)
        _selection = selection
    }

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                list
            } else {
                ViewThatFits(in: .horizontal) {
                    bar
                    list
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }

    private var bar: some View {
        KitEqualWidths {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button { selection = option } label: {
                    Text(name(option))
                        .kitText(.button, color: isOn ? Theme.onInk : Theme.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isOn ? Theme.ink : .clear, in: .rect(cornerRadius: 11))
                        .contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 11))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.well, in: .rect(cornerRadius: 14))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    HStack(spacing: 12) {
                        KitCheck(isOn: option == selection, isRadio: true)
                        Text(name(option)).kitText(.body).multilineTextAlignment(.leading)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 10))
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        }
    }
}

/// Side by side, each as wide as the widest needs.
private struct KitEqualWidths: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let widest = ideals.map(\.width).max() ?? 0
        // Asked for its ideal, it says so, which is how `ViewThatFits` learns whether the words fit.
        return CGSize(width: proposal.width.map { max($0, 0) } ?? widest * CGFloat(subviews.count), height: ideals.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width / CGFloat(max(subviews.count, 1))
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * width, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// A form row showing what's chosen, which opens a menu of the choices.
struct KitChoice<Value: Hashable>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let options: [Value]
    private let name: (Value) -> String

    init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [Value], name: @escaping (Value) -> String) {
        (self.title, self.options, self.name) = (title, options, name)
        _selection = selection
    }

    var body: some View {
        KitMenu {
            KitMenuChoice(title, selection: $selection, options: options, name: name)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(title).kitText(.body).fixedSize()
                    Spacer(minLength: 0)
                    chosen.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).kitText(.body)
                    chosen
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityLabel(Text(title))
        .accessibilityValue(name(selection))
    }

    private var chosen: some View {
        HStack(spacing: 6) {
            Text(name(selection)).kitText(.body, color: Theme.inkThree)
            KitIcon("chevron.up.chevron.down", size: 16).foregroundStyle(Theme.inkThree)
        }
    }
}

/// The mark beside something that can be chosen: a box to tick, or a dot where only one can be. A control draws it; it
/// isn't one itself.
struct KitCheck: View {
    let isOn: Bool
    var isRadio = false

    var body: some View {
        Group {
            if isRadio {
                Circle().fill(isOn ? Theme.ink : .clear)
                    .overlay { if isOn { Circle().fill(Theme.onInk).frame(width: 8, height: 8) } else { Circle().strokeBorder(Theme.edge, lineWidth: 2) } }
            } else {
                RoundedRectangle(cornerRadius: 6).fill(isOn ? Theme.ink : .clear)
                    .overlay {
                        if isOn {
                            KitIcon("checkmark", size: 18).foregroundStyle(Theme.onInk).dynamicTypeSize(.large)
                        } else {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge, lineWidth: 2)
                        }
                    }
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// Colours to choose from, five to a row. The chosen one has a ring and a tick.
struct KitColorDots<Value: Hashable>: View {
    @Binding private var selection: Value?
    private let options: [Value]
    private let color: (Value) -> Color
    private let name: (Value) -> String

    init(selection: Binding<Value?>, options: [Value], color: @escaping (Value) -> Color, name: @escaping (Value) -> String) {
        (self.options, self.color, self.name) = (options, color, name)
        _selection = selection
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 12), count: 5), spacing: 4) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button { selection = option } label: {
                    Circle().fill(color(option)).frame(width: 30, height: 30)
                        .overlay { if isOn { KitIcon("checkmark", size: 18).foregroundStyle(Theme.onInk).dynamicTypeSize(.large) } }
                        .overlay { if isOn { Circle().strokeBorder(Theme.ink, lineWidth: 2).padding(-6) } }
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(KitBareStyle(radius: 22))
                .help(name(option))
                .accessibilityLabel(name(option))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .fixedSize()
    }
}
