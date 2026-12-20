import SwiftUI

/// The paper in this note, and what new notes start with. Changes show on the page as they're made.
struct PaperSettings: View {
    let model: EditorModel
    @Bindable var library: Library

    private var isBoard: Bool { model.doc.note.kind == .whiteboard }
    private var page: Page { model.paperPage ?? .blank(.plain) }

    /// What the slider moves in. A4 points mean nothing to anyone, and millimetres can be checked against real paper.
    private static let millimetre: CGFloat = 72 / 25.4
    private static let range: ClosedRange<CGFloat> = 4...20

    private func name(_ points: CGFloat) -> String {
        "\(Double(points / Self.millimetre).formatted(.number.precision(.fractionLength(0...1)))) mm"
    }

    var body: some View {
        let paper = page.paper, spacing = page.a4Spacing, usual = library.paper.spacing(paper)
        VStack(alignment: .leading, spacing: 16) {
            Picker("Paper", selection: Binding { paper } set: { model.setPaper($0) }) {
                ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if let title = paper.spacingTitle {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title)
                        Spacer()
                        Text(name(spacing)).monospacedDigit().foregroundStyle(Theme.quiet)
                    }
                    Slider(value: Binding { min(max(spacing / Self.millimetre, Self.range.lowerBound), Self.range.upperBound) }
                           set: { if abs($0 * Self.millimetre - spacing) > 0.01 { model.setSpacing($0 * Self.millimetre) } },
                           in: Self.range, step: 0.5) { Text(title) }
                        .accessibilityValue(name(spacing))
                        .accessibilityIdentifier("paperSpacing")
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Default for new \(paper == .dots ? "dotted" : paper.label.lowercased()) notes")
                        Spacer()
                        Text(name(usual)).monospacedDigit().foregroundStyle(Theme.quiet)
                    }
                    if abs(spacing - usual) > 0.05 {
                        HStack(spacing: 10) {
                            Button("Make \(name(spacing)) the default") { library.paper.setSpacing(spacing, for: paper) }
                                .buttonStyle(.borderedProminent)
                            Button("Use default") { model.setSpacing(usual) }
                                .buttonStyle(.bordered)
                        }
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }
                }
            }
            Divider()
            HStack {
                Text(isBoard ? "New whiteboards use" : "New notebooks use")
                Spacer()
                Picker("Paper for new notes", selection: isBoard ? $library.paper.whiteboard : $library.paper.notebook) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
            }
            Text(isBoard ? "Changing this moves the pattern, not your writing." : "Sizes are those of an A4 page. Changes every note page here, but doesn’t move your writing.")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 350)
        .animation(.snappy(duration: 0.2), value: abs(spacing - usual) > 0.05)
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
