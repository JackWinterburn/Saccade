import SwiftUI

/// Ways to be paced through a PDF. Neither is on until the reader picks one; until then a PDF is just a PDF.
enum ReadingMode: String, CaseIterable {
    case words, follow

    var name: String { self == .words ? "Word by word" : "Follow along" }
    var summary: String { self == .words ? "One word at a time, at a fixed point" : "A red marker moves along the page" }
    var symbol: String { self == .words ? "text.word.spacing" : "text.line.first.and.arrowtriangle.forward" }
    var paceKey: String { self == .words ? "wpm" : "followPace" }
}

/// Starts reading in the chosen way. Before one is chosen a tap shows the choices; afterwards, holding does.
struct ReadButton: View {
    let model: EditorModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Only said once there's a place to start from, and never to someone who reads normally.
    private var label: LocalizedStringKey? {
        guard model.readingMode != nil else { return nil }
        switch model.startPoint {
        case .selection: return "Read from here"
        case .marker: return sizeClass == .regular ? "Resume" : nil
        case .page: return nil
        }
    }

    var body: some View {
        Group {
            if let mode = model.readingMode {
                Menu { choices } label: { face(mode.symbol) } primaryAction: { model.toggleReading() }
                    .accessibilityLabel(mode.name)
                    .accessibilityHint("Starts reading. Hold to change how.")
            } else {
                Menu { choices } label: { face("book") }
                    .accessibilityLabel("Reading mode")
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityIdentifier("reading")
    }

    private func face(_ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(model.readingMode == nil ? Theme.ink : Theme.accent)
            if let label { Text(label).font(.subheadline.weight(.medium)) }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, label == nil ? 0 : 16)
        .frame(minWidth: 48)
        .frame(height: 48)
        .floatingBar()
        .contentShape(.capsule)
    }

    @ViewBuilder private var choices: some View {
        Section("Reading mode") {
            choice(nil, "Normal", "Read the page at your own pace", "book")
            ForEach(ReadingMode.allCases, id: \.self) { choice($0, $0.name, $0.summary, $0.symbol) }
        }
        if model.readingMode != nil, let marker = model.marker, !model.markerIsVisible {
            Button("Go back to page \(marker.page + 1)", systemImage: "arrow.uturn.left") { model.showMarker() }
        }
    }

    private func choice(_ mode: ReadingMode?, _ name: String, _ summary: String, _ symbol: String) -> some View {
        Toggle(isOn: Binding { model.readingMode == mode } set: { _ in model.choose(mode) }) {
            Text(name)
            Text(summary)
            Image(systemName: symbol)
        }
    }
}

/// The controls while following along on the page. Everything else gets out of the way.
struct FollowBar: View {
    let model: EditorModel
    private var player: RSVPPlayer { model.player }

    var body: some View {
        HStack(spacing: 0) {
            BarButton("Stop following", "xmark") { model.stopReading() }
            BarButton("Highlight this sentence", "highlighter") { model.highlightCurrentSentence() }
                .symbolEffect(.bounce, value: model.highlightCount)
            Divider().frame(height: 22).padding(.horizontal, 4)
            BarButton("Previous sentence", "backward.end.fill") { player.step(-1) }
            BarButton(model.isPaused ? "Carry on" : "Pause", model.isPaused ? "play.fill" : "pause.fill", isOn: true) { model.togglePause() }
                .contentTransition(.symbolEffect(.replace))
                .accessibilityIdentifier("pauseFollowing")
            BarButton("Next sentence", "forward.end.fill") { player.step(1) }
            Divider().frame(height: 22).padding(.horizontal, 4)
            BarButton("Slower", "minus") { player.wpm -= 10 }
            VStack(spacing: 0) {
                Text("\(player.wpm)").font(.subheadline.weight(.semibold).monospacedDigit())
                Text("wpm").font(.caption2).foregroundStyle(Theme.quiet)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 36)
            .accessibilityElement(children: .combine)
            BarButton("Faster", "plus") { player.wpm += 10 }
        }
        .padding(4)
        .floatingBar()
    }
}
