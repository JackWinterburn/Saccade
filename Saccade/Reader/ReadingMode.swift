import SwiftUI

/// Ways to be paced through a PDF. Neither is on until the reader picks one; until then a PDF is just a PDF.
enum ReadingMode: String, CaseIterable {
    case words, follow

    var name: String { self == .words ? "Word by word" : "Follow along" }
    var summary: String { self == .words ? "One word at a time, at a fixed point" : "A red marker moves along the page" }
    var symbol: String { self == .words ? "text.word.spacing" : "text.line.first.and.arrowtriangle.forward" }
    var paceKey: String { self == .words ? "wpm" : "followPace" }
}

/// How the letter the eye rests on is picked out in word-by-word reading.
enum LetterMark: String, CaseIterable {
    case red, line, both

    var label: String {
        switch self {
        case .red: "Red"
        case .line: "Line"
        case .both: "Both"
        }
    }
}

/// Starts reading in the chosen way. Before one is chosen a tap shows the choices; afterwards, the chevron or a hold does.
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

    /// The word beside the book. A narrow screen only has room when it says something particular.
    private var word: LocalizedStringKey? {
        if let label { return label }
        return sizeClass == .regular ? "Read" : nil
    }

    var body: some View {
        Group {
            if let mode = model.readingMode {
                HStack(spacing: 0) {
                    Button { model.toggleReading() } label: { face }
                        .buttonStyle(KitBareStyle(radius: 17))
                        .contextMenu { choices }
                        .accessibilityLabel(mode.name)
                        .accessibilityHint("Starts reading. Hold to change how.")
                        .accessibilityIdentifier("reading")
                    Theme.hairline.frame(width: 1, height: 24).accessibilityHidden(true)
                    KitMenu { choices } label: { chevron }
                        .buttonStyle(KitBareStyle(radius: 17))
                        .accessibilityLabel("Reading mode")
                        .help("Reading mode")
                }
            } else {
                KitMenu { choices } label: { face }
                    .buttonStyle(KitBareStyle(radius: 17))
                    .accessibilityLabel("Reading mode")
                    .accessibilityIdentifier("reading")
            }
        }
        .menuOrder(.fixed)
        .floatingBar()
    }

    private var face: some View {
        HStack(spacing: 8) {
            KitIcon("book", size: word == nil ? 22 : 19)
            if let word { Text(word).font(.kit(.button)) }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, word == nil ? 0 : 16)
        .frame(minWidth: 48, minHeight: 48)
        .contentShape(.rect)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer {
            KitIcon("book", size: 22)
            Text(word ?? "Read")
        }
    }

    private var chevron: some View {
        KitIcon("chevron.up", size: 16)
            .foregroundStyle(Theme.ink)
            .frame(minWidth: 44, minHeight: 48)
            .contentShape(.rect)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder private var choices: some View {
        Section("Reading mode") {
            choice(nil, "Normal", "Read the page at your own pace", "book")
            ForEach(ReadingMode.allCases, id: \.self) { choice($0, $0.name, $0.summary, $0.symbol) }
        }
        if model.readingMode != nil, let marker = model.marker, !model.markerIsVisible {
            Button("Go back to page \(marker.page + 1)", kit: "arrow.uturn.left") { model.showMarker() }
        }
    }

    private func choice(_ mode: ReadingMode?, _ name: String, _ summary: String, _ symbol: String) -> some View {
        Toggle(isOn: Binding { model.readingMode == mode } set: { _ in model.choose(mode) }) {
            Label(name, kit: symbol)
            Text(summary)
        }
    }
}

/// The controls while following along on the page. Everything else gets out of the way.
struct FollowBar: View {
    let model: EditorModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var player: RSVPPlayer { model.player }

    var body: some View {
        // On an iPhone the pace goes on a second line.
        let layout = sizeClass == .regular ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 4))
        layout {
            HStack(spacing: 0) {
                transport
                if sizeClass == .regular { divider }
            }
            pace
        }
        .padding(4)
        .floatingBar()
    }

    @ViewBuilder private var transport: some View {
        KitIconButton("Stop following", "xmark") { model.stopReading() }
        KitIconButton("Highlight this sentence", "highlighter") { model.highlightCurrentSentence() }
            // A blink, to say the sentence was marked.
            .phaseAnimator([1.0, 0.3], trigger: model.highlightCount) { button, strength in
                button.opacity(strength)
            } animation: { _ in .kitPress }
        divider
        KitIconButton("Previous sentence", "backward.end.fill") { player.step(-1) }
        KitIconButton(model.isPaused ? "Carry on" : "Pause", model.isPaused ? "play.fill" : "pause.fill", isOn: true) { model.togglePause() }
            .contentTransition(.opacity)
            .animation(.kitOpen, value: model.isPaused)
            .accessibilityIdentifier("pauseFollowing")
        KitIconButton("Next sentence", "forward.end.fill") { player.step(1) }
    }

    private var divider: some View {
        Theme.hairline.frame(width: 1, height: 22).padding(.horizontal, 4).accessibilityHidden(true)
    }

    private var pace: some View {
        HStack(spacing: 0) {
            KitIconButton("Slower", "minus") { player.wpm -= 10 }
            VStack(spacing: 0) {
                Text("\(player.wpm)").kitText(.section).monospacedDigit()
                Text("words a minute").kitText(.detail, color: Theme.inkThree)
            }
            .padding(.horizontal, 4)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .combine)
            KitIconButton("Faster", "plus") { player.wpm += 10 }
        }
    }
}
