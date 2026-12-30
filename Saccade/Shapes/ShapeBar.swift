import SwiftUI

/// What can be done to the selected shapes.
struct ShapeBar: View {
    let ink: (any InkEditing)?
    let shapes: ShapeSelection
    /// Whether the ink changes with the system's appearance, as it does in a document.
    var isDrawing = false
    /// Called when the colours open, and once they've closed.
    var onSettings: (Bool) -> Void = { _ in }
    @State private var showsStyle = false
    /// Joined shapes are usually different things, such as the boxes of a diagram, so one at a time unless asked.
    @State private var changesAll = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var textSize

    private var controller: ShapeController? { ink?.shapes }
    private var look: UIUserInterfaceStyle { isDrawing && colorScheme == .dark ? .dark : .light }

    var body: some View {
        HStack(spacing: 2) {
            // Outside what's measured below: there'd be two of it, and then its popover never opens.
            styleButton
            // Done goes underneath where one row doesn't fit.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) {
                    actions
                    done
                }
                VStack(spacing: 2) {
                    HStack(spacing: 2) { actions }
                    done
                }
            }
        }
        .padding(5)
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onChange(of: showsStyle) { _, shows in if !shows { onSettings(false) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(shapes.name) selected")
    }

    private var styleButton: some View {
        Button {
            onSettings(true)
            showsStyle = true
        } label: { styleIcon }
            .buttonStyle(KitBareStyle(radius: 22))
            .accessibilityLabel("Colours and thickness")
            .accessibilityIdentifier("shapeStyle")
            .help("Colours and thickness")
            // The bar stops growing; what opens from it doesn't.
            .popover(isPresented: $showsStyle, arrowEdge: .bottom) { style.presentationCompactAdaptation(.popover).dynamicTypeSize(textSize) }
    }

    @ViewBuilder private var actions: some View {
        if shapes.isTyping {
            KitIconButton("Smaller text", "textformat.size.smaller") { controller?.changeTextSize(by: -2) }
            KitIconButton("Larger text", "textformat.size.larger") { controller?.changeTextSize(by: 2) }
        } else {
            if !shapes.isOpen { KitIconButton(shapes.hasText ? "Edit text" : "Add text", "character.textbox") { controller?.beginTyping() } }
            if shapes.count > 1 { labelled("Separate", "square.on.square.dashed") { controller?.separate() } }
            if shapes.canJoin { labelled("Join", "link") { controller?.join() } }
            KitIconButton("Duplicate", "plus.square.on.square") { controller?.duplicate() }
            KitIconButton("Delete", "trash") { controller?.delete() }
        }
    }

    private var done: some View { BarDone { ink?.endEditing() } }

    /// The shape's own colours, so the button shows what it changes.
    private var styleIcon: some View {
        Circle().fill(shapes.fill.map { Color(UIColor(hex: $0.hex)).opacity($0.strength) } ?? .clear)
            .overlay(Circle().strokeBorder(Color(UIColor(hex: InkColor.converted(shapes.outline, from: .light, to: look))), lineWidth: 3))
            .background(Circle().fill(.white).padding(-1))
            .overlay(Circle().strokeBorder(Theme.edge, lineWidth: 1).padding(-1))
            .frame(width: 24, height: 24)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }

    /// In words where there's room.
    @ViewBuilder private func labelled(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        if sizeClass == .regular {
            BarWord(title: title, icon: symbol, action: action)
        } else {
            KitIconButton(title, symbol, action: action)
        }
    }

    // MARK: Style

    private static let fills = ["FFD21F", "5FD38A", "6FB7FF", "FF8FB4", "B58CFF"]

    private var style: some View {
        PopoverForm {
            if shapes.count > 1 {
                KitSection("Change") {
                    KitSegments("Change", selection: $changesAll, options: [false, true]) { $0 ? "All \(shapes.count)" : "This shape" }
                }
            }
            if !shapes.isOpen || changesAll { fillSection }
            outlineSection
        }
    }

    private var fillSection: some View {
        KitSection("Fill") {
            HStack(spacing: 0) {
                Button { controller?.setFill(nil, all: changesAll) } label: { NoSwatch(isOn: shapes.fill == nil) }
                    .buttonStyle(KitBareStyle(radius: 22))
                    .help("No fill")
                    .accessibilityLabel("No fill")
                    .accessibilityAddTraits(shapes.fill == nil ? .isSelected : [])
                ColorRow(hex: shapes.fill?.hex, presets: Self.fills, showsCustom: false) { fill($0) }
            }
            CustomColor(hex: shapes.fill?.hex, showsName: true) { fill($0) }
            // Always there, or picking the first colour would move the others out from under the finger.
            KitSlider("Strength", value: strength, in: 0.1...1, text: { "\(Int(($0 * 100).rounded()))%" })
                .disabled(shapes.fill == nil)
        }
    }

    private var outlineSection: some View {
        KitSection("Outline") {
            ColorRow(hex: shapes.outline, presets: isDrawing ? ToolState.penColors.filter { $0 != InkColor.white } : ToolState.penColors,
                     showsCustom: false, style: look) { controller?.setOutline($0, all: changesAll) }
            CustomColor(hex: shapes.outline, style: look, showsName: true) { controller?.setOutline($0, all: changesAll) }
            KitSlider("Thickness", value: thickness, in: 1...24, text: { "\($0.formatted(.number.precision(.fractionLength(0...1)))) pt" })
        }
    }

    private func fill(_ hex: String) {
        controller?.setFill(ShapeFill(hex: hex, strength: shapes.fill?.strength ?? ShapeFill(hex: hex).strength), all: changesAll)
    }

    private var strength: Binding<Double> {
        Binding { shapes.fill?.strength ?? ShapeFill(hex: "").strength } set: { strength in
            if let fill = shapes.fill { controller?.setFill(ShapeFill(hex: fill.hex, strength: strength), all: changesAll) }
        }
    }

    private var thickness: Binding<Double> {
        Binding { Double(min(max(shapes.thickness, 1), 24)) } set: { controller?.setThickness(CGFloat($0), all: changesAll) }
    }
}

/// No colour at all.
private struct NoSwatch: View {
    let isOn: Bool

    var body: some View {
        KitIcon("circle.slash", size: 24)
            .foregroundStyle(Theme.inkThree)
            .dynamicTypeSize(.large)
            .overlay { if isOn { Circle().strokeBorder(Theme.ink, lineWidth: 2).padding(-6) } }
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}

/// A few colours, and any other.
struct ColorRow: View {
    let hex: String?
    let presets: [String]
    /// Off where any other colour has a place of its own.
    var showsCustom = true
    /// How the ink will look, where it changes with the system's appearance. Colours are kept as they are in light mode.
    var style = UIUserInterfaceStyle.light
    let pick: (String) -> Void

    private func shown(_ hex: String) -> String { InkColor.converted(hex, from: .light, to: style) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(presets, id: \.self) { preset in
                Button { pick(preset) } label: { Swatch(hex: shown(preset), isOn: hex == preset) }
                    .buttonStyle(KitBareStyle(radius: 22))
                    .accessibilityLabel(UIColor(hex: shown(preset)).accessibilityName)
                    .accessibilityAddTraits(hex == preset ? .isSelected : [])
            }
            if showsCustom {
                Spacer(minLength: 0)
                CustomColor(hex: hex, style: style, pick: pick)
            }
        }
    }
}

/// Any other colour, from the system's picker.
struct CustomColor: View {
    let hex: String?
    var style = UIUserInterfaceStyle.light
    /// With its name beside it, as a row of its own.
    var showsName = false
    let pick: (String) -> Void

    private var color: Binding<Color> {
        Binding { Color(UIColor(hex: hex.map { InkColor.converted($0, from: .light, to: style) } ?? "FFFFFF")) }
        set: { pick(InkColor.converted(UIColor($0).hex, from: style, to: .light)) }
    }

    var body: some View {
        HStack(spacing: 12) {
            if showsName {
                Text("Custom colour").kitText(.body).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
            }
            ColorPicker("Custom colour", selection: color, supportsOpacity: false)
                .labelsHidden()
                .frame(minWidth: 44, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.edge).allowsHitTesting(false))
        }
    }
}
