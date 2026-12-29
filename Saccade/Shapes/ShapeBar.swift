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

    private var controller: ShapeController? { ink?.shapes }
    private var look: UIUserInterfaceStyle { isDrawing && colorScheme == .dark ? .dark : .light }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                onSettings(true)
                showsStyle = true
            } label: { styleIcon }
                .buttonStyle(.plain)
                .accessibilityLabel("Colours and thickness")
                .accessibilityIdentifier("shapeStyle")
                .popover(isPresented: $showsStyle) { style.presentationCompactAdaptation(.popover) }
            if shapes.isTyping {
                BarButton("Smaller text", "textformat.size.smaller") { controller?.changeTextSize(by: -2) }
                BarButton("Larger text", "textformat.size.larger") { controller?.changeTextSize(by: 2) }
            } else {
                if !shapes.isOpen { BarButton(shapes.hasText ? "Edit text" : "Add text", "character.textbox") { controller?.beginTyping() } }
                if shapes.count > 1 { labelled("Separate", "square.on.square.dashed") { controller?.separate() } }
                if shapes.canJoin { labelled("Join", "link") { controller?.join() } }
                BarButton("Duplicate", "plus.square.on.square") { controller?.duplicate() }
                BarButton("Delete", "trash") { controller?.delete() }
            }
            Button { ink?.endEditing() } label: {
                Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).padding(.horizontal, 14).frame(height: 40).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .floatingBar()
        .onChange(of: showsStyle) { _, shows in if !shows { onSettings(false) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(shapes.name) selected")
    }

    /// The shape's own colours, so the button shows what it changes.
    private var styleIcon: some View {
        Circle().fill(shapes.fill.map { Color(UIColor(hex: $0.hex)).opacity($0.strength) } ?? .clear)
            .overlay(Circle().strokeBorder(Color(UIColor(hex: InkColor.converted(shapes.outline, from: .light, to: look))), lineWidth: 3))
            .background(Circle().fill(.white).padding(-1))
            .overlay(Circle().strokeBorder(Color.gray.opacity(0.5), lineWidth: 0.5).padding(-1))
            .frame(width: 22, height: 22)
            .frame(width: 40, height: 40)
            .contentShape(.circle)
    }

    /// In words where there's room.
    @ViewBuilder private func labelled(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        if sizeClass == .regular {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            BarButton(title, symbol, action: action)
        }
    }

    // MARK: Style

    private static let fills = ["FFD21F", "5FD38A", "6FB7FF", "FF8FB4", "B58CFF"]

    private var style: some View {
        VStack(alignment: .leading, spacing: 16) {
            if shapes.count > 1 {
                Picker("Change", selection: $changesAll) {
                    Text("This shape").tag(false)
                    Text("All \(shapes.count)").tag(true)
                }
                .pickerStyle(.segmented)
            }
            if !shapes.isOpen || changesAll {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fill").foregroundStyle(Theme.quiet)
                    HStack(spacing: 2) {
                        Button { controller?.setFill(nil, all: changesAll) } label: { NoSwatch(isOn: shapes.fill == nil) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("No fill")
                            .accessibilityAddTraits(shapes.fill == nil ? .isSelected : [])
                        ColorRow(hex: shapes.fill?.hex, presets: Self.fills) { hex in
                            controller?.setFill(ShapeFill(hex: hex, strength: shapes.fill?.strength ?? ShapeFill(hex: hex).strength), all: changesAll)
                        }
                    }
                }
                // Always there, or picking the first colour would move the others out from under the finger.
                LabeledContent("Strength") {
                    Slider(value: Binding { shapes.fill?.strength ?? ShapeFill(hex: "").strength } set: { strength in
                        if let fill = shapes.fill { controller?.setFill(ShapeFill(hex: fill.hex, strength: strength), all: changesAll) }
                    }, in: 0.1...1)
                    .frame(width: 200)
                }
                .disabled(shapes.fill == nil)
                .opacity(shapes.fill == nil ? 0.4 : 1)
                Divider()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Outline").foregroundStyle(Theme.quiet)
                ColorRow(hex: shapes.outline, presets: isDrawing ? ToolState.penColors.filter { $0 != InkColor.white } : ToolState.penColors, style: look) { controller?.setOutline($0, all: changesAll) }
            }
            LabeledContent("Thickness") {
                Slider(value: Binding { min(max(shapes.thickness, 1), 24) } set: { controller?.setThickness($0, all: changesAll) }, in: 1...24).frame(width: 200)
            }
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 340)
    }
}

/// No colour at all.
private struct NoSwatch: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: "circle.slash")
            .font(.system(size: 22))
            .foregroundStyle(Theme.quiet)
            .padding(4)
            .overlay(Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2))
            .frame(width: 40, height: 40)
            .contentShape(.circle)
    }
}

/// A few colours, and any other.
struct ColorRow: View {
    let hex: String?
    let presets: [String]
    /// How the ink will look, where it changes with the system's appearance. Colours are kept as they are in light mode.
    var style = UIUserInterfaceStyle.light
    let pick: (String) -> Void

    private func shown(_ hex: String) -> String { InkColor.converted(hex, from: .light, to: style) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(presets, id: \.self) { preset in
                Button { pick(preset) } label: { Swatch(hex: shown(preset), isOn: hex == preset) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(UIColor(hex: shown(preset)).accessibilityName)
                    .accessibilityAddTraits(hex == preset ? .isSelected : [])
            }
            Spacer(minLength: 0)
            ColorPicker("Custom colour", selection: Binding { Color(UIColor(hex: hex.map(shown) ?? "FFFFFF")) } set: { pick(InkColor.converted(UIColor($0).hex, from: style, to: .light)) }, supportsOpacity: false)
                .labelsHidden()
        }
    }
}
