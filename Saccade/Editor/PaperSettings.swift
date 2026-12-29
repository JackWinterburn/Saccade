import SwiftUI

/// The paper in this note. Changes show on the page as they're made.
struct PaperSettings: View {
    let model: EditorModel
    @Bindable var library: Library

    private var isBoard: Bool { model.doc.note.kind == .whiteboard }
    private var page: Page { model.paperPage ?? .blank(.plain) }

    /// New notes would start out just like this one.
    private var isDefault: Bool {
        let paper = page.paper, first = isBoard ? library.paper.whiteboard : library.paper.notebook
        return first == paper && page.isDark == library.usesDarkPaper && (paper == .plain || abs(page.a4Spacing - library.paper.spacing(paper)) < 0.05)
    }

    var body: some View {
        let paper = page.paper
        VStack(alignment: .leading, spacing: 16) {
            Picker("Paper", selection: Binding { paper } set: { model.setPaper($0) }) {
                ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if paper != .plain { SpacingSlider(paper: paper, spacing: Binding { page.a4Spacing } set: { model.setSpacing($0) }) }
            Text(isBoard ? "Changing this moves the pattern, not your writing." : "Changes every note page here, but doesn’t move your writing.")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Dark paper", isOn: Binding { model.usesDarkPaper } set: { model.setDarkPaper($0) })
            Divider()
            Button(isDefault ? "New \(isBoard ? "whiteboards" : "notebooks") look like this" : "Use for new \(isBoard ? "whiteboards" : "notebooks")", action: makeDefault)
                .disabled(isDefault)
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 330)
    }

    private func makeDefault() {
        let paper = page.paper
        if isBoard { library.paper.whiteboard = paper } else { library.paper.notebook = paper }
        if paper != .plain { library.paper.setSpacing(page.a4Spacing, for: paper) }
        library.paperTheme = page.isDark ? .dark : .light
    }
}

/// The paper of a drawing in a document. It has no colour of its own: it's as light or dark as the document.
struct DrawingPaper: View {
    let drawings: Drawings
    let library: Library

    var body: some View {
        // Read here, as the block itself isn't observed.
        let _ = drawings.editor?.state
        let page = drawings.paper ?? .blank(.plain), paper = page.paper
        VStack(alignment: .leading, spacing: 16) {
            Picker("Paper", selection: Binding { paper } set: { new in drawings.setPaper { $0.setPaper(new, spacing: library.paper.spacing(new)) } }) {
                ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if paper != .plain { SpacingSlider(paper: paper, spacing: Binding { page.a4Spacing } set: { spacing in drawings.setPaper { $0.a4Spacing = spacing } }) }
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 330)
    }
}

/// How far apart the lines, boxes or dots are. Here and in Settings.
struct SpacingSlider: View {
    let paper: Paper
    /// In points on an A4 page. Those mean nothing to anyone, and millimetres can be checked against real paper.
    @Binding var spacing: CGFloat

    private static let millimetre: CGFloat = 72 / 25.4
    private static let range: ClosedRange<CGFloat> = 4...20

    private var name: String { "\(Double(spacing / Self.millimetre).formatted(.number.precision(.fractionLength(0...1)))) mm" }

    var body: some View {
        if let title = paper.spacingTitle {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(name).monospacedDigit().foregroundStyle(Theme.quiet)
                }
                Slider(value: Binding { min(max(spacing / Self.millimetre, Self.range.lowerBound), Self.range.upperBound) }
                       set: { if abs($0 * Self.millimetre - spacing) > 0.01 { spacing = $0 * Self.millimetre } },
                       in: Self.range, step: 0.5) { Text(title) }
                    .accessibilityValue(name)
                    .accessibilityIdentifier("paperSpacing")
            }
        }
    }
}

private extension Paper {
    var spacingTitle: LocalizedStringKey? {
        switch self {
        case .plain: nil
        case .ruled: "Line height"
        case .grid: "Box size"
        case .dots: "Dot spacing"
        }
    }
}
