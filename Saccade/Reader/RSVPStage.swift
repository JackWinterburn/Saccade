import SwiftUI

enum ReaderFont: String, CaseIterable {
    case sans, serif

    var design: UIFontDescriptor.SystemDesign { self == .sans ? .default : .serif }

    func uiFont(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        return base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? base
    }
}

/// Speed reading, laid over the page. The word leaves its place on the page, settles at a fixed point, and returns to
/// wherever reading stopped. A tap pauses and shows the whole sentence; a swipe goes back to the page.
struct RSVPStage: View {
    let model: EditorModel
    @State private var settled = false
    @State private var showsSettings = false
    @State private var controlsHeight: CGFloat = 220
    /// How far a swipe has gone; nil when no finger is down.
    @GestureState private var pull: CGSize?
    @AppStorage("readerFont") private var font = ReaderFont.sans
    @AppStorage("readerSize") private var size = 46.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var player: RSVPPlayer { model.player }
    /// Settings keep the single word up, so its size and typeface can be judged.
    private var showsSentence: Bool { model.isPaused && settled && !showsSettings }

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                let focus = CGPoint(x: geometry.size.width / 2, y: geometry.size.height * 0.43)
                let top = geometry.safeAreaInsets.top + 76, bottom = geometry.size.height - geometry.safeAreaInsets.bottom - controlsHeight - 20
                let sentence = showsSentence ? sentence(width: min(geometry.size.width - 40, 680), above: focus.y - top, below: bottom - focus.y) : nil
                ZStack {
                    backdrop
                    reticle(width: min(geometry.size.width - 48, 560), focus: focus)
                        .opacity(settled && !showsSentence ? 1 : 0)
                    if let sentence {
                        ForEach(sentence.words, id: \.spot.word) { word in
                            Text(word.text)
                                .font(Font(sentence.font))
                                .fixedSize()
                                .position(x: focus.x + word.spot.x + word.width / 2, y: focus.y + CGFloat(word.spot.line) * sentence.lineHeight)
                        }
                        .foregroundStyle(Theme.ink.opacity(0.36))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                    }
                    if let word = player.word {
                        flyingWord(word, focus: focus, width: geometry.size.width, pausedSize: sentence?.font.pointSize)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: showsSentence)
            }
            .ignoresSafeArea()
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    exitButton.frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    controls(in: geometry.size)
                        .frame(maxWidth: .infinity)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .opacity(settled ? 1 - fade : 0)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.12)) {
                settled = true
            } completion: {
                model.release()
            }
        }
        .onChange(of: model.stage?.isLeaving) { _, leaving in
            guard leaving == true else { return }
            showsSettings = false
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.34, bounce: 0)) {
                settled = false
            } completion: {
                model.stageLeft()
            }
        }
        // Hold the words from the moment a swipe starts, so the place kept is the one the reader meant to stop at.
        .onChange(of: pull == nil) { _, lifted in if lifted { model.release() } else { model.hold() } }
        .onChange(of: showsSettings) { _, shown in if shown { model.hold() } else { model.release() } }
    }

    // MARK: Pausing and leaving

    /// The page shows through as a swipe goes on, so it's clear what letting go will do.
    private var fade: Double {
        guard let pull else { return 0 }
        return min(1, hypot(pull.width, pull.height) / Self.exitDistance) * 0.45
    }

    private static let exitDistance: CGFloat = 110

    private var backdrop: some View {
        Theme.surface
            .opacity(settled ? 1 - fade : 0)
            .contentShape(Rectangle())
            .onTapGesture { model.togglePause() }
            .gesture(
                DragGesture(minimumDistance: 18)
                    .updating($pull) { value, pull, _ in pull = value.translation }
                    .onEnded { value in
                        let moved = hypot(value.translation.width, value.translation.height)
                        let flung = hypot(value.predictedEndTranslation.width, value.predictedEndTranslation.height)
                        if moved > Self.exitDistance || (moved > 40 && flung > Self.exitDistance * 2) { model.stopReading() }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(model.isPaused ? Text("Paused. \(currentSentence)") : Text("Reading"))
            .accessibilityHint(model.isPaused ? "Carries on reading" : "Pauses and shows the sentence")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.escape) { model.stopReading() }
            // First in order, which puts it beneath the buttons for anyone exploring the screen by touch.
            .accessibilitySortPriority(1)
    }

    private var exitButton: some View {
        Button { model.stopReading() } label: {
            Label("Back to page", systemImage: "chevron.left")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.leading, 18)
                .padding(.trailing, 22)
                .frame(height: 52)
                .floatingBar()
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("exitReading")
    }

    // MARK: The sentence

    private struct Sentence {
        struct Placed { var text: String, width: CGFloat, spot: SentenceLayout.Spot }
        var words: [Placed]
        var font: UIFont
        var lineHeight: CGFloat
    }

    private var currentSentence: String {
        guard let position = player.position, let range = player.pageText.sentence(around: position.word) else { return "" }
        return player.pageText.text(range)
    }

    /// The other words of the sentence, at the largest size that fits the space.
    private func sentence(width: CGFloat, above: CGFloat, below: CGFloat) -> Sentence? {
        guard let position = player.position, let word = player.word, let range = player.pageText.sentence(around: position.word) else { return nil }
        let texts = player.pageText.words[range].map(\.text), current = position.word - range.lowerBound
        let parts = Pacing.split(word.text)
        var points = min(max(size * 0.66, 22), 44).rounded()
        while true {
            let font = font.uiFont(points), lineHeight = (font.lineHeight * 1.3).rounded()
            let measure = { (text: String) in (text as NSString).size(withAttributes: [.font: font]).width }
            let widths = texts.map(measure), middle = measure(parts.focus) / 2
            let spots = SentenceLayout.arrange(widths: widths, current: current, reach: (measure(parts.before) + middle, measure(parts.after) + middle),
                                               space: measure(" "), width: width)
            let isRoom = { (line: Int) in CGFloat(abs(line)) * lineHeight + lineHeight / 2 <= (line < 0 ? above : below) }
            if points <= 15 || spots.allSatisfy({ isRoom($0.line) }) {
                // Only text with no sentences in it, such as a long table, can still be too big. Show the part around the word.
                let words = spots.filter { $0.word != current && isRoom($0.line) }.map { Sentence.Placed(text: texts[$0.word], width: widths[$0.word], spot: $0) }
                return Sentence(words: words, font: font, lineHeight: lineHeight)
            }
            points -= 1
        }
    }

    // MARK: The word

    /// On the page the word is print, whatever the system's appearance.
    private static let pageInk = Color(UIColor(hex: InkColor.black))

    private func flyingWord(_ word: Word, focus: CGPoint, width: CGFloat, pausedSize: CGFloat?) -> some View {
        let parts = Pacing.split(word.text)
        let full = font.uiFont(size)
        let measure = { (text: String) in (text as NSString).size(withAttributes: [.font: full]).width }
        let before = measure(parts.before), middle = measure(parts.focus), after = measure(parts.after)
        // Long words shrink to fit either side of the focus letter, which never moves.
        let fit = min(1, (width / 2 - 20) / (max(before, after) + middle / 2))
        let shown = Font(font.uiFont(size * fit))
        let origin = model.stage?.origin ?? .zero
        // On the page the word is centred; on stage its focus letter is.
        let drift = (after - before) / 2 * fit
        let home = max(0.05, origin.height / (full.lineHeight * fit))
        let onStage = pausedSize.map { $0 / (size * fit) } ?? 1
        let settled = settled || reduceMotion
        return HStack(spacing: 0) {
            Text(parts.before).frame(width: width / 2 - middle * fit / 2, alignment: .trailing)
            Text(parts.focus).foregroundStyle(self.settled ? Theme.fixation : Self.pageInk)
            Text(parts.after).frame(width: width / 2 - middle * fit / 2, alignment: .leading)
        }
        .font(shown)
        .foregroundStyle(self.settled ? Theme.ink : Self.pageInk)
        .lineLimit(1)
        .fixedSize()
        .scaleEffect(settled ? onStage : home)
        .position(x: settled ? focus.x : origin.midX - drift * home, y: settled ? focus.y : origin.midY)
        .opacity(self.settled || !reduceMotion ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Word changes must be instant; only the flight is animated.
        .transaction(value: word) { $0.animation = nil }
    }

    /// Two rules with a tick above and below the focus letter, to rest the eye on.
    private func reticle(width: CGFloat, focus: CGPoint) -> some View {
        let reach = size * 0.95 + 10
        return Canvas { context, _ in
            for side in [-1.0, 1.0] {
                let y = focus.y + side * reach
                var rule = Path()
                rule.move(to: CGPoint(x: focus.x - width / 2, y: y))
                rule.addLine(to: CGPoint(x: focus.x + width / 2, y: y))
                context.stroke(rule, with: .color(Theme.hairline), lineWidth: 1)
                var tick = Path()
                tick.move(to: CGPoint(x: focus.x, y: y))
                tick.addLine(to: CGPoint(x: focus.x, y: y - side * 10))
                context.stroke(tick, with: .color(Theme.fixation), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Controls

    /// One row where there's width for it, which also saves height on an iPhone held sideways. Otherwise two.
    private func controls(in space: CGSize) -> some View {
        let isWide = space.width >= 640, isShort = space.height < 500
        return VStack(spacing: isShort ? 8 : 16) {
            progress
            if isWide {
                // Three buttons' width each side, so Pause sits straight under the word.
                HStack(spacing: 20) {
                    HStack(spacing: 4) { settingsButton; marking }.padding(6).floatingBar()
                    transport
                    HStack(spacing: 4) { pace }.padding(6).floatingBar()
                }
            } else {
                transport
                HStack(spacing: 0) { marking; pace; settingsButton }.padding(6).floatingBar()
            }
            if !isShort {
                Text(EditorModel.isMac ? (model.isPaused ? "Space to carry on, Esc to go back to the page" : "Space to pause, Esc to go back to the page")
                     : model.isPaused ? "Tap to carry on, swipe to go back to the page" : "Tap to pause, swipe to go back to the page")
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .allowsHitTesting(false)
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 18) {
            BarButton("Previous sentence", "backward.end.fill", size: 60) { player.step(-1) }.floatingBar()
            Button { model.togglePause() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(Theme.accent, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPaused ? "Carry on" : "Pause")
            .accessibilityIdentifier("pauseReading")
            BarButton("Next sentence", "forward.end.fill", size: 60) { player.step(1) }.floatingBar()
        }
    }

    @ViewBuilder private var marking: some View {
        BarButton("Highlight this sentence", "highlighter", size: Self.buttonSize) { model.highlightCurrentSentence() }
            .symbolEffect(.bounce, value: model.highlightCount)
        BarButton("Add a note", "note.text.badge.plus", size: Self.buttonSize) { model.noteCurrentSentence() }
    }

    @ViewBuilder private var pace: some View {
        BarButton("Slower", "minus", size: Self.buttonSize) { player.wpm -= 25 }
        VStack(spacing: 0) {
            Text("\(player.wpm)").font(.headline.monospacedDigit())
            Text("wpm").font(.caption2).foregroundStyle(Theme.quiet)
        }
        .foregroundStyle(Theme.ink)
        .frame(width: 52)
        .accessibilityElement(children: .combine)
        BarButton("Faster", "plus", size: Self.buttonSize) { player.wpm += 25 }
    }

    private var settingsButton: some View {
        BarButton("Reading settings", "textformat.size", size: Self.buttonSize) { showsSettings = true }
            .popover(isPresented: $showsSettings) { settings.presentationCompactAdaptation(.popover) }
    }

    private static let buttonSize: CGFloat = 52

    private var progress: some View {
        let page = player.position?.page ?? 0
        let count = max(1, player.pageText.words.count)
        return VStack(spacing: 6) {
            Capsule().fill(Theme.hairline)
                .overlay(alignment: .leading) {
                    GeometryReader { bar in
                        Capsule().fill(Theme.fixation)
                            .frame(width: bar.size.width * CGFloat((player.position?.word ?? 0) + 1) / CGFloat(count))
                    }
                }
                .frame(width: 180, height: 3)
            Text("Page \(page + 1) of \(model.doc.note.pages.count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.quiet)
        }
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("Typeface", selection: $font) {
                Text("Sans").tag(ReaderFont.sans)
                Text("Serif").tag(ReaderFont.serif)
            }
            .pickerStyle(.segmented)
            LabeledContent("Size") { Slider(value: $size, in: 28...84).frame(width: 170) }
            LabeledContent("Speed") {
                Slider(value: Binding { Double(player.wpm) } set: { player.wpm = Int($0 / 10) * 10 },
                       in: Double(Pacing.wpmRange.lowerBound)...Double(Pacing.wpmRange.upperBound)).frame(width: 170)
            }
            Toggle("Skip headers and page numbers", isOn: Binding { player.skipsFurniture } set: { player.skipsFurniture = $0 })
        }
        .font(.subheadline)
        .padding(20)
        .frame(width: 310)
    }
}
