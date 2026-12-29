import SwiftUI

/// The tools. Tapping the tool already in hand opens its settings.
struct ToolPalette: View {
    @Bindable var tools: ToolState
    let isBoard: Bool
    /// Only what a drawing inside a document needs.
    var isDrawing = false
    /// Called when a tool's settings open, before anything else moves, and once they've closed.
    var onSettings: (Bool) -> Void = { _ in }
    var onDone: (() -> Void)?
    @State private var settingsFor: Tool?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme

    /// Ink in a document changes with the system's appearance. On a page it stays as it was written.
    private var style: UIUserInterfaceStyle { isDrawing && colorScheme == .dark ? .dark : .light }
    private var penColor: String { isDrawing ? InkColor.adapted(tools.penColor, toDark: false) ?? tools.penColor : tools.penColor }

    private struct Entry { let tool: Tool, title: LocalizedStringKey, symbol: String }

    private var entries: [Entry] {
        all.filter { !isDrawing || [.pen, .highlighter, .eraser].contains($0.tool) }
    }

    private var all: [Entry] {
        [
            Entry(tool: .read, title: isBoard ? "Move around" : "Read and select", symbol: isBoard ? "hand.draw" : "character.cursor.ibeam"),
            Entry(tool: .pen, title: "Pen", symbol: "pencil.tip"),
            Entry(tool: .highlighter, title: "Highlighter", symbol: "highlighter"),
            Entry(tool: .eraser, title: "Eraser", symbol: "eraser"),
            Entry(tool: .lasso, title: "Lasso", symbol: "lasso"),
            Entry(tool: .text, title: "Text", symbol: "textformat"),
            Entry(tool: .laser, title: "Laser pointer", symbol: "smallcircle.filled.circle"),
        ]
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(entries, id: \.tool) { entry in
                BarButton(entry.title, entry.symbol, isOn: tools.tool == entry.tool, size: sizeClass == .regular ? 40 : 37) { pick(entry.tool) }
                    .overlay(alignment: .bottom) { colorTick(entry.tool) }
                    .popover(isPresented: Binding { settingsFor == entry.tool } set: { if !$0 { settingsFor = nil } }) {
                        settings(entry.tool).presentationCompactAdaptation(.popover)
                    }
            }
            if let onDone {
                Button("Done", action: onDone).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).padding(.horizontal, 12).frame(height: 40)
            }
        }
        .buttonStyle(.plain)
        .padding(4)
        .floatingBar()
        .onChange(of: settingsFor) { _, tool in if tool == nil { onSettings(false) } }
    }

    private func pick(_ tool: Tool) {
        if tool == .eraser { tools.keepEraser() }
        if tools.tool == tool, [.pen, .highlighter, .eraser, .laser].contains(tool) {
            onSettings(true)
            settingsFor = tool
        } else { tools.tool = tool }
    }

    @ViewBuilder private func colorTick(_ tool: Tool) -> some View {
        let hex: String? = switch tool {
        case .pen: penColor
        case .highlighter: tools.highlighterColor
        case .laser: tools.laserColor
        default: nil
        }
        if let hex {
            Capsule().fill(Color(UIColor(hex: InkColor.converted(hex, from: .light, to: style))))
                .overlay(Capsule().strokeBorder(Color.gray.opacity(0.6), lineWidth: 0.5))
                .frame(width: 16, height: 4)
                .offset(y: -3)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private func settings(_ tool: Tool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            switch tool {
            case .pen:
                Picker("Pen", selection: $tools.penStyle) { ForEach(PenStyle.allCases, id: \.self) { Text($0.label) } }
                    .pickerStyle(.segmented)
                ColorRow(hex: penColor, presets: isDrawing ? ToolState.penColors.filter { $0 != InkColor.white } : ToolState.penColors, style: style) { tools.penColor = $0 }
                LabeledContent("Width") { Slider(value: $tools.penWidth, in: 0.8...14).frame(width: 200) }
            case .highlighter:
                ColorRow(hex: tools.highlighterColor, presets: ToolState.highlighterColors, style: style) { tools.highlighterColor = $0 }
                LabeledContent("Width") { Slider(value: $tools.highlighterWidth, in: 8...40).frame(width: 200) }
            case .laser:
                ColorRow(hex: tools.laserColor, presets: ToolState.laserColors) { tools.laserColor = $0 }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Fades after")
                    Picker("Fades after", selection: $tools.laserTime) {
                        ForEach(ToolState.laserTimes, id: \.self) { Text($0 == 1 ? "1 second" : "\(Int($0)) seconds").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                note("For pointing things out. Nothing you draw with it is kept.")
            default:
                Picker("Erase", selection: $tools.erasesWholeStrokes) {
                    Text("Part of a stroke").tag(false)
                    Text("Whole strokes").tag(true)
                }
                .pickerStyle(.segmented)
                if !tools.erasesWholeStrokes {
                    LabeledContent("Width") { Slider(value: $tools.eraserWidth, in: ToolState.eraserWidths).frame(width: 200) }
                }
            }
            if !isDrawing, tool == .pen || tool == .highlighter {
                Divider()
                Toggle("Hold to neaten shapes", isOn: $tools.neatShapes)
                note("Draw a shape, then keep still before lifting.")
            }
            if !EditorModel.isMac {
                Divider()
                Toggle("Draw with finger", isOn: $tools.fingerDraws)
                note(tools.fingerDraws ? "Scroll with two fingers while drawing." : "Only Apple Pencil draws. Your palm and fingers won’t leave marks.")
            }
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 330)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}
