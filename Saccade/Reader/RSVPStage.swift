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
/// wherever reading stopped. Tapping anywhere goes back to the page.
struct RSVPStage: View {
    let model: EditorModel
    @State private var settled = false
    @State private var showsSettings = false
    @AppStorage("readerFont") private var font = ReaderFont.sans
    @AppStorage("readerSize") private var size = 46.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var player: RSVPPlayer { model.player }

    var body: some View {
        GeometryReader { geometry in
            let focus = CGPoint(x: geometry.size.width / 2, y: geometry.size.height * 0.43)
            ZStack {
                Theme.surface
                    .opacity(settled ? 1 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.stopReading() }
                    .accessibilityLabel("Back to the page")
                    .accessibilityAddTraits(.isButton)
                reticle(width: min(geometry.size.width - 48, 560), focus: focus)
                    .opacity(settled ? 1 : 0)
                if let word = player.word {
                    flyingWord(word, focus: focus, width: geometry.size.width)
                }
                VStack {
                    Spacer()
                    controls.padding(.bottom, max(geometry.safeAreaInsets.bottom, 20) + 8)
                }
                .opacity(settled ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.12)) {
                settled = true
            } completion: {
                model.stageEntered()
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
    }

    // MARK: The word

    private func flyingWord(_ word: Word, focus: CGPoint, width: CGFloat) -> some View {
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
        let settled = settled || reduceMotion
        return HStack(spacing: 0) {
            Text(parts.before).frame(width: width / 2 - middle * fit / 2, alignment: .trailing)
            Text(parts.focus).foregroundStyle(self.settled ? Theme.fixation : Theme.ink)
            Text(parts.after).frame(width: width / 2 - middle * fit / 2, alignment: .leading)
        }
        .font(shown)
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .fixedSize()
        .scaleEffect(settled ? 1 : home)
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

    private var controls: some View {
        VStack(spacing: 14) {
            progress
            HStack(spacing: 2) {
                BarButton("Previous sentence", "backward.end.alt") { player.step(-1) }
                BarButton("Highlight this sentence", "highlighter") { model.highlightCurrentSentence() }
                    .symbolEffect(.bounce, value: model.highlightCount)
                BarButton("Add a note", "note.text.badge.plus") { model.noteCurrentSentence() }
                BarButton("Next sentence", "forward.end.alt") { player.step(1) }
                Divider().frame(height: 22).padding(.horizontal, 6)
                BarButton("Reading settings", "textformat.size") { player.pause(); showsSettings = true }
                    .popover(isPresented: $showsSettings) { settings.presentationCompactAdaptation(.popover) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .floatingBar()
            HStack(spacing: 4) {
                BarButton("Slower", "minus") { player.wpm -= 25 }
                Text("\(player.wpm) wpm")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .frame(width: 84)
                BarButton("Faster", "plus") { player.wpm += 25 }
            }
            .foregroundStyle(Theme.ink)
            Text(EditorModel.isMac ? "Click anywhere or press Space to go back to the page" : "Tap anywhere to go back to the page")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
        }
        .onChange(of: showsSettings) { _, shown in
            if !shown { model.stageEntered() }
        }
    }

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
