import SwiftUI

/// The tools, with the settings of the one in hand on a bar above them. Tapping that tool hides or shows its settings.
struct ToolPalette: View {
    @Bindable var tools: ToolState
    let isBoard: Bool
    /// In a document, where ink goes by the system's appearance.
    var isDrawing = false
    /// Called when a popover of settings opens, before anything else moves, and once it's closed.
    var onSettings: (Bool) -> Void = { _ in }
    var onDone: (() -> Void)?
    @State private var showsRest = false
    @AppStorage("toolSettingsHidden") private var hidesSettings = false
    @AppStorage("toolNames") private var showsNames = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    /// The reader's own, from before the bar stops growing.
    @Environment(\.dynamicTypeSize) private var textSize

    /// Ink in a document changes with the system's appearance. On a page it stays as it was written.
    private var style: UIUserInterfaceStyle { isDrawing && colorScheme == .dark ? .dark : .light }
    private var penColor: String { isDrawing ? InkColor.adapted(tools.penColor, toDark: false) ?? tools.penColor : tools.penColor }

    private static let adjustable: [Tool] = [.pen, .highlighter, .eraser, .laser]
    private var showsSettings: Bool { !hidesSettings && Self.adjustable.contains(tools.tool) }

    private struct Entry {
        let tool: Tool, title: LocalizedStringKey, symbol: String
        /// Under the icon, when tools have names, where the title is too long.
        var short: LocalizedStringKey?
    }

    private var entries: [Entry] {
        [
            Entry(tool: .read, title: isBoard ? "Move around" : "Select", symbol: isBoard ? "hand.draw" : "character.cursor.ibeam"),
            Entry(tool: .pen, title: "Pen", symbol: "pencil.tip"),
            Entry(tool: .highlighter, title: "Highlighter", symbol: "highlighter", short: "Highlight"),
            Entry(tool: .eraser, title: "Eraser", symbol: "eraser"),
            Entry(tool: .lasso, title: "Lasso", symbol: "lasso"),
            Entry(tool: .text, title: "Text", symbol: "textformat"),
            Entry(tool: .laser, title: "Laser pointer", symbol: "smallcircle.filled.circle", short: "Laser"),
        ]
    }

    /// A narrow screen has room for five. The others are in a menu.
    private var shown: [Entry] { sizeClass == .compact ? Array(entries.prefix(5)) : entries }
    private var others: [Entry] { sizeClass == .compact ? Array(entries.dropFirst(5)) : [] }

    var body: some View {
        VStack(spacing: 8) {
            if showsSettings {
                ToolSettingsBar(tools: tools, penColor: penColor, style: style, isDrawing: isDrawing, showsRest: $showsRest, onSettings: onSettings)
                    .transition(.opacity)
            }
            bar
                .padding(5)
                .floatingBar()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .animation(.kitOpen, value: showsSettings)
        .onChange(of: showsRest) { _, shows in if !shows { onSettings(false) } }
        // The Pencil can change tools while the popover is open.
        .onChange(of: tools.tool) { showsRest = false }
        .onDisappear { if showsRest { onSettings(false) } }
    }

    @ViewBuilder private var bar: some View {
        if showsNames {
            Wrapping(spacing: 2) {
                ForEach(shown, id: \.tool) { named($0) }
                if !others.isEmpty { more }
                if let onDone { BarDone(action: onDone) }
            }
        } else if let onDone {
            // Where the word doesn't fit beside the tools, a tick stands for it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) {
                    buttons()
                    BarDone(action: onDone)
                }
                HStack(spacing: 2) {
                    buttons()
                    KitIconButton("Done", "checkmark", action: onDone)
                }
            }
        } else {
            // The chosen tool goes without its name where there isn't room, as beside "Resume" with the sidebar open.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) { buttons() }
                HStack(spacing: 2) { buttons(naming: false) }
            }
        }
    }

    @ViewBuilder private func buttons(naming: Bool = true) -> some View {
        ForEach(shown, id: \.tool) { entry in
            let isOn = tools.tool == entry.tool
            KitIconButton(entry.title, entry.symbol, isOn: isOn, showsName: naming && isOn && sizeClass == .regular) { pick(entry.tool) }
        }
        if !others.isEmpty { more }
    }

    private func named(_ entry: Entry) -> some View {
        let isOn = tools.tool == entry.tool
        return Button { pick(entry.tool) } label: { ToolFace(icon: entry.symbol, name: entry.short ?? entry.title, isOn: isOn) }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityLabel(Text(entry.title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Solid, with the tool's own icon, while one of its tools is in hand.
    private var more: some View {
        let inHand = others.first { $0.tool == tools.tool }
        return KitMenu {
            ForEach(others, id: \.tool) { entry in
                Toggle(isOn: Binding { tools.tool == entry.tool } set: { _ in pick(entry.tool) }) { Label(entry.title, kit: entry.symbol) }
                    .dynamicTypeSize(textSize)
            }
        } label: {
            if showsNames {
                ToolFace(icon: inHand?.symbol ?? "ellipsis", name: inHand.map { $0.short ?? $0.title } ?? "More", isOn: inHand != nil)
            } else {
                KitIconFace(icon: inHand?.symbol ?? "ellipsis", isOn: inHand != nil)
            }
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel(Text(inHand?.title ?? "More tools"))
        .accessibilityAddTraits(inHand != nil ? .isSelected : [])
    }

    private func pick(_ tool: Tool) {
        if tool == .eraser { tools.keepEraser() }
        if tools.tool == tool, Self.adjustable.contains(tool) { hidesSettings.toggle() } else { tools.tool = tool }
    }
}

/// A tool with its name under its icon.
private struct ToolFace: View {
    let icon: String
    let name: LocalizedStringKey
    let isOn: Bool

    var body: some View {
        VStack(spacing: 4) {
            KitIcon(icon, size: 22)
            Text(name).font(.kit(.detail)).multilineTextAlignment(.center).lineLimit(2)
        }
        .foregroundStyle(isOn ? Theme.onInk : Theme.ink)
        .padding(.vertical, 6)
        .frame(width: 76)
        .frame(minHeight: 60, maxHeight: .infinity)
        .background(isOn ? Theme.ink : .clear, in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
    }
}

/// Side by side, going on to another row where there's no more room.
private struct Wrapping: Layout {
    let spacing: CGFloat

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.midX - row.width / 2
            for index in row.items {
                let width = subviews[index].sizeThatFits(.unspecified).width
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: row.height))
                x += width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [], row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.items.isEmpty, row.width + spacing + size.width > width + 0.5 {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

private func points(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0...1)))) pt" }

/// What's changed most about the tool in hand: its colour and width. The rest is behind a button.
private struct ToolSettingsBar: View {
    @Bindable var tools: ToolState
    let penColor: String
    let style: UIUserInterfaceStyle
    let isDrawing: Bool
    @Binding var showsRest: Bool
    let onSettings: (Bool) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    /// Where the "…" is on the bar, for the popover to point at.
    @State private var moreFrame = CGRect.zero

    private var hasColors: Bool { tools.tool != .eraser }
    private var hasWidth: Bool { tools.tool == .pen || tools.tool == .highlighter || (tools.tool == .eraser && !tools.erasesWholeStrokes) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            oneRow(track: 140)
            // A shorter track keeps it to one line on an upright iPad with the sidebar beside the page.
            oneRow(track: 96)
            twoRows(inline: true)
            // With very large text the slider's words go above its track.
            twoRows(inline: false)
        }
        // Across the whole of a narrow screen.
        .frame(maxWidth: sizeClass == .compact ? .infinity : nil)
        .padding(5)
        .coordinateSpace(.named("toolSettings"))
        // Outside what's measured above: there'd be several of it, and then it may never open.
        .popover(isPresented: $showsRest, attachmentAnchor: .rect(.rect(moreFrame)), arrowEdge: .bottom) {
            // The bar stops growing; what opens from it doesn't.
            ToolSettingsRest(tools: tools, penColor: penColor, style: style).presentationCompactAdaptation(.popover).dynamicTypeSize(textSize)
        }
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tool settings")
    }

    private func oneRow(track: CGFloat) -> some View {
        HStack(spacing: 2) {
            if hasColors {
                colors
                BarDivider()
            }
            if hasWidth {
                width(inline: true, track: track).padding(.horizontal, 4)
            } else if tools.tool == .eraser {
                wholeStrokes
            }
            more
        }
    }

    private func twoRows(inline: Bool) -> some View {
        VStack(spacing: 2) {
            if hasColors, hasWidth { colors }
            HStack(spacing: 8) {
                if hasWidth {
                    width(inline: inline).padding(.horizontal, 8)
                } else if hasColors {
                    colors
                } else {
                    wholeStrokes
                }
                more
            }
        }
    }

    @ViewBuilder private var colors: some View {
        switch tools.tool {
        case .pen:
            ColorRow(hex: penColor, presets: isDrawing ? ToolState.penColors.filter { $0 != InkColor.white } : ToolState.penColors,
                     showsCustom: false, style: style) { tools.penColor = $0 }
        case .highlighter:
            ColorRow(hex: tools.highlighterColor, presets: ToolState.highlighterColors, showsCustom: false, style: style) { tools.highlighterColor = $0 }
        default:
            ColorRow(hex: tools.laserColor, presets: ToolState.laserColors, showsCustom: false) { tools.laserColor = $0 }
        }
    }

    @ViewBuilder private func width(inline: Bool, track: CGFloat = 140) -> some View {
        switch tools.tool {
        case .pen: KitSlider("Width", value: $tools.penWidth, in: 0.8...14, text: points, inline: inline, trackWidth: track)
        case .highlighter: KitSlider("Width", value: $tools.highlighterWidth, in: 8...40, text: points, inline: inline, trackWidth: track)
        default: KitSlider("Width", value: $tools.eraserWidth, in: ToolState.eraserWidths, text: points, inline: inline, trackWidth: track)
        }
    }

    private var wholeStrokes: some View { Text("Whole strokes").kitText(.body).padding(.horizontal, 8) }

    private var more: some View {
        KitIconButton("More settings", "ellipsis") {
            onSettings(true)
            showsRest = true
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("toolSettings")) } action: { moreFrame = $0 }
    }
}

/// The settings that are set once and left.
private struct ToolSettingsRest: View {
    @Bindable var tools: ToolState
    let penColor: String
    let style: UIUserInterfaceStyle

    private var neatens: Bool { tools.tool == .pen || tools.tool == .highlighter }

    var body: some View {
        PopoverForm {
            switch tools.tool {
            case .pen:
                KitSection("Pen") { KitSegments("Pen", selection: $tools.penStyle, options: PenStyle.allCases) { $0.label } }
                KitSection { CustomColor(hex: penColor, style: style, showsName: true) { tools.penColor = $0 } }
            case .highlighter:
                KitSection { CustomColor(hex: tools.highlighterColor, style: style, showsName: true) { tools.highlighterColor = $0 } }
            case .laser:
                KitSection { CustomColor(hex: tools.laserColor, showsName: true) { tools.laserColor = $0 } }
                KitSection("Fades after", footer: "For pointing things out. Nothing you draw with it is kept.") {
                    KitSegments("Fades after", selection: $tools.laserTime, options: ToolState.laserTimes) { $0 == 1 ? "1 second" : "\(Int($0)) seconds" }
                }
            default:
                KitSection("Erase") {
                    KitSegments("Erase", selection: $tools.erasesWholeStrokes, options: [false, true]) { $0 ? "Whole strokes" : "Part of a stroke" }
                }
            }
            if neatens || !EditorModel.isMac { switches }
        }
    }

    private var switches: some View {
        KitSection {
            if neatens {
                Toggle(isOn: $tools.neatShapes) {
                    Text("Hold to neaten shapes")
                    Text("Draw a shape, then keep still before lifting.")
                }
                .toggleStyle(.kit)
            }
            if !EditorModel.isMac {
                Toggle(isOn: $tools.fingerDraws) {
                    Text("Draw with finger")
                    Text(tools.fingerDraws ? "Scroll with two fingers while drawing." : "Only Apple Pencil draws. Your palm and fingers won’t leave marks.")
                }
                .toggleStyle(.kit)
            }
        }
    }
}
