import SwiftUI

enum ReaderFont: String, CaseIterable {
    case sans, serif

    func uiFont(_ size: CGFloat) -> UIFont {
        UIFont(name: self == .sans ? "Inter-Medium" : "SourceSerif4-Regular", size: size) ?? .systemFont(ofSize: size, weight: .medium)
    }
}

/// Speed reading, laid over the page. The word leaves its place on the page, settles at a fixed point, and returns to
/// wherever reading stopped. A tap pauses; a swipe goes back to the page.
struct RSVPStage: View {
    let model: EditorModel
    @State private var settled = false
    @State private var showsSettings = false
    @State private var controlsHeight: CGFloat = 220
    /// How far a swipe has gone; nil when no finger is down.
    @GestureState private var pull: CGSize?
    @AppStorage("readerFont") private var font = ReaderFont.sans
    @AppStorage("readerSize") private var size = 46.0
    @AppStorage("letterMark") private var letterMark = LetterMark.both
    @AppStorage("showsSentence") private var showsSentence = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColour
    @Environment(\.dynamicTypeSize) private var textSize

    private var player: RSVPPlayer { model.player }

    var body: some View {
        ZStack {
            GeometryReader { words(in: $0) }
                .ignoresSafeArea()
            GeometryReader { chrome(in: $0) }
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

    /// The word at its fixed point, with the sentence under it.
    private func words(in geometry: GeometryProxy) -> some View {
        let space = geometry.size
        let focus = CGPoint(x: space.width / 2, y: space.height * 0.43)
        let top = focus.y + CGFloat(size) * 0.75 + 16
        let room = max(space.height - geometry.safeAreaInsets.bottom - controlsHeight - 20 - top, 0)
        return ZStack {
            backdrop
            if showsSentence, settled {
                sentence(width: max(min(space.width - 40, 620), 0), height: room)
                    .position(x: focus.x, y: top + room / 2)
                    .transition(.opacity)
            }
            if let word = player.word { flyingWord(word, focus: focus, width: space.width) }
        }
        .animation(.kitOpen, value: showsSentence)
    }

    // MARK: Pausing and leaving

    /// The page shows through as a swipe goes on, so it's clear what letting go will do.
    private var fade: Double {
        guard let pull else { return 0 }
        return min(1, hypot(pull.width, pull.height) / Self.exitDistance) * 0.45
    }

    private static let exitDistance: CGFloat = 110

    private var backdrop: some View {
        Theme.paper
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
        Button("Back to page", kit: "chevron.left") { model.stopReading() }
            .buttonStyle(.kit(.quiet))
            .accessibilityIdentifier("exitReading")
    }

    // MARK: The sentence

    private var currentSentence: String {
        guard let position = player.position, let range = player.pageText.sentence(around: position.word) else { return "" }
        return player.pageText.text(range)
    }

    @ViewBuilder private func sentence(width: CGFloat, height: CGFloat) -> some View {
        // With no room for a line, as on its side with very large text, it would run into the controls.
        if height >= UIFont.kit(.body).lineHeight, let text = sentenceText(width: width, height: height) {
            Text(text)
                .kitText(.body, color: Theme.inkTwo)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: width, height: height, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Up to three lines of the sentence, the current word in bold. The lines are broken here, so that they stay put as the
    /// bold moves along, and a long sentence turns over three lines at a time.
    private func sentenceText(width: CGFloat, height: CGFloat) -> AttributedString? {
        guard let position = player.position, let range = player.pageText.sentence(around: position.word) else { return nil }
        let words = player.pageText.words, font = UIFont.kit(.body)
        let measure: (String) -> CGFloat = { ($0 as NSString).size(withAttributes: [.font: font]).width }
        // Short of the full width, so there's room for a word to grow in bold.
        let lines = Self.lines(range, widths: range.map { measure(words[$0].text) }, space: measure(" "), width: width - 32)
        let count = min(3, max(1, Int(height / (font.lineHeight * 1.2))))
        let current = lines.firstIndex { $0.contains(position.word) } ?? 0
        let first = current / count * count
        var result = AttributedString()
        for line in lines[first..<min(first + count, lines.count)] {
            if line.lowerBound != lines[first].lowerBound { result += AttributedString("\n") }
            for index in line {
                if index != line.lowerBound { result += AttributedString(" ") }
                var word = AttributedString(words[index].text)
                if index == position.word {
                    word.font = Font.kit(.body, weight: .bold)
                    word.foregroundColor = Theme.ink
                }
                result += word
            }
        }
        return result
    }

    private static func lines(_ range: ClosedRange<Int>, widths: [CGFloat], space: CGFloat, width: CGFloat) -> [ClosedRange<Int>] {
        var lines: [ClosedRange<Int>] = [], start = range.lowerBound, used: CGFloat = 0
        for (index, wide) in zip(range, widths) {
            if index == start {
                used = wide
            } else if used + space + wide > width {
                lines.append(start...(index - 1))
                (start, used) = (index, wide)
            } else {
                used += space + wide
            }
        }
        lines.append(start...range.upperBound)
        return lines
    }

    // MARK: The word

    /// On the page the word is print, whatever the system's appearance.
    private static let pageInk = Color(UIColor(hex: InkColor.black))

    /// The line is there too for anyone who can't go by colour.
    private var showsLine: Bool { letterMark != .red || withoutColour }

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
            focusLetter(parts.focus, drop: CGFloat(size) * fit * 0.08)
            Text(parts.after).frame(width: width / 2 - middle * fit / 2, alignment: .leading)
        }
        .font(shown)
        .foregroundStyle(self.settled ? Theme.ink : Self.pageInk)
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

    /// The letter the eye rests on: red, underlined, or both. The line is laid over, so it moves nothing.
    private func focusLetter(_ letter: String, drop: CGFloat) -> some View {
        let colour = letterMark == .line ? Theme.ink : Theme.red
        return Text(letter)
            .foregroundStyle(settled ? colour : Self.pageInk)
            .overlay(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                if settled, showsLine {
                    colour.frame(height: 3).alignmentGuide(.firstTextBaseline) { _ in -drop }
                }
            }
    }

    // MARK: Controls

    private func chrome(in geometry: GeometryProxy) -> some View {
        let space = geometry.size, insets = geometry.safeAreaInsets
        // What is left under the word, which sits by the whole screen's height and not by what's inside the safe area.
        let focus = (space.height + insets.top + insets.bottom) * 0.43 - insets.top
        let below = space.height - focus - CGFloat(size) * 0.75 - 16
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                exitButton
                Spacer(minLength: 0)
                // Level with "Back to page" up there.
                if isNarrow(space) { settingsButton(height: 28) }
            }
            Spacer(minLength: 0)
            // Very large text can need more than there is, and the word has to stay in sight.
            ViewThatFits(in: .vertical) {
                measured(controls(in: space))
                measured(ScrollView { controls(in: space) })
            }
            .frame(maxWidth: .infinity, maxHeight: min(space.height * 0.6, max(below, 100)), alignment: .bottom)
            .layoutPriority(1)
        }
        .padding(.horizontal, isNarrow(space) ? 20 : 12)
        .padding(.vertical, 8)
        .overlayPreferenceValue(SettingsAnchor.self) { settingsSource($0) }
    }

    private func measured(_ view: some View) -> some View {
        view.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
    }

    /// An iPhone held upright. The settings button goes to the top there.
    private func isNarrow(_ space: CGSize) -> Bool { space.width < 640 }

    private func controls(in space: CGSize) -> some View {
        let isShort = space.height < 500
        return VStack(spacing: isShort ? 8 : 16) {
            progress
            buttons(in: space)
            if !isShort {
                Text(EditorModel.isMac ? (model.isPaused ? "Space to carry on, Esc to go back to the page" : "Space to pause, Esc to go back to the page")
                     : model.isPaused ? "Tap to carry on, swipe to go back to the page" : "Tap to pause, swipe to go back to the page")
                    .kitText(.detail, color: Theme.inkThree)
                    .multilineTextAlignment(.center)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: 960)
        .frame(maxWidth: .infinity)
    }

    /// One row where there's width for it, which also saves height on an iPhone held sideways. Otherwise it wraps.
    @ViewBuilder private func buttons(in space: CGSize) -> some View {
        let narrow = isNarrow(space)
        if space.width >= 920, !textSize.isAccessibilitySize {
            // As much room each side, so Play sits straight under the word.
            HStack(spacing: 12) {
                pace.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                transport(narrow: narrow).fixedSize()
                marking(narrow: narrow).frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    transport(narrow: narrow)
                    pace.fixedSize()
                    marking(narrow: narrow)
                }
                VStack(spacing: 12) {
                    transport(narrow: narrow)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            pace.fixedSize()
                            marking(narrow: narrow)
                        }
                        VStack(spacing: 12) {
                            pace
                            marking(narrow: narrow)
                        }
                    }
                }
            }
        }
    }

    private func transport(narrow: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                previousButton
                playButton(narrow: narrow)
                nextButton
            }
            VStack(spacing: 8) {
                playButton(narrow: narrow)
                HStack(spacing: 12) {
                    previousButton
                    nextButton
                }
            }
        }
    }

    private var previousButton: some View { square("Previous sentence", "backward.end.fill") { player.step(-1) } }

    private var nextButton: some View { square("Next sentence", "forward.end.fill") { player.step(1) } }

    private func playButton(narrow: Bool) -> some View {
        let icon = model.isPaused ? "play.fill" : "pause.fill"
        return Button { model.togglePause() } label: {
            HStack(spacing: 8) {
                KitIcon(icon).id(icon).transition(.opacity)
                Text(model.isPaused ? "Play" : "Pause")
            }
            .animation(.kitOpen, value: model.isPaused)
            // With the style's padding, 128 by 52, or 150 by 56 on an iPhone.
            .frame(minWidth: narrow ? 114 : 92, minHeight: narrow ? 40 : 36)
        }
        .buttonStyle(.kit(.main))
        .accessibilityIdentifier("pauseReading")
    }

    /// An outlined button with only a drawing, 52 points each way.
    private func square(_ title: LocalizedStringKey, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { KitIcon(icon, size: 16).frame(minWidth: 16, minHeight: 36) }
            .buttonStyle(.kit(.plain))
            .accessibilityLabel(Text(title))
            .help(Text(title))
    }

    private func marking(narrow: Bool) -> some View {
        HStack(spacing: 8) {
            square("Highlight this sentence", "highlighter") { model.highlightCurrentSentence() }
                // A blink, to say the sentence was marked.
                .phaseAnimator([1.0, 0.3], trigger: model.highlightCount) { button, strength in
                    button.opacity(strength)
                } animation: { _ in .kitPress }
            square("Add a note", "note.text.badge.plus") { model.noteCurrentSentence() }
            if !narrow { settingsButton(height: 36) }
        }
    }

    private var pace: some View {
        KitStepper("Words a minute", value: Binding { player.wpm } set: { player.wpm = $0 }, in: Pacing.wpmRange, step: 25)
    }

    private func settingsButton(height: CGFloat) -> some View {
        Button { showsSettings = true } label: { Text("Aa").frame(minWidth: 16, minHeight: height) }
            .buttonStyle(.kit(.plain))
            .accessibilityLabel("Reading settings")
            .help("Reading settings")
            .anchorPreference(key: SettingsAnchor.self, value: .bounds) { $0 }
    }

    /// The popover hangs from here and not from the button, which can sit inside `ViewThatFits`, where it may never open.
    private func settingsSource(_ anchor: Anchor<CGRect>?) -> some View {
        GeometryReader { space in
            if let anchor {
                let button = space[anchor]
                Color.clear
                    .frame(width: button.width, height: button.height)
                    .popover(isPresented: $showsSettings) { settings.presentationCompactAdaptation(.popover) }
                    .position(x: button.midX, y: button.midY)
                    .allowsHitTesting(false)
            }
        }
    }

    private var progress: some View {
        let page = player.position?.page ?? 0
        let at = player.position?.word ?? 0
        let count = max(1, player.pageText.words.count)
        let left = player.pageText.words.dropFirst(at + 1).filter { !(player.skipsFurniture && $0.isFurniture) }.count
        return VStack(spacing: 6) {
            Capsule().fill(Theme.hairline)
                .overlay(alignment: .leading) {
                    GeometryReader { bar in
                        Capsule().fill(Theme.progress)
                            .frame(width: bar.size.width * min(CGFloat(at + 1) / CGFloat(count), 1))
                    }
                }
                .frame(height: 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    detail("Page \(page + 1) of \(model.doc.note.pages.count)")
                    Spacer(minLength: 0)
                    detail(left == 1 ? "1 word left" : "\(left) words left")
                }
                VStack(spacing: 2) {
                    detail("Page \(page + 1) of \(model.doc.note.pages.count)")
                    detail(left == 1 ? "1 word left" : "\(left) words left")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }

    private func detail(_ words: String) -> some View {
        Text(words).kitText(.detail, color: Theme.inkThree).monospacedDigit()
    }

    // MARK: Settings

    private var settings: some View {
        let width: CGFloat = textSize.isAccessibilitySize ? 400 : 340
        return ViewThatFits(in: .vertical) {
            settingsRows
            ScrollView { settingsRows }
        }
        .frame(idealWidth: width, maxWidth: width)
        .presentationBackground(Theme.card)
    }

    private var settingsRows: some View {
        VStack(alignment: .leading, spacing: 16) {
            KitSegments("Typeface", selection: $font, options: ReaderFont.allCases) { $0 == .sans ? "Sans" : "Serif" }
            KitSlider("Word size", value: $size, in: 28...84, step: 1, text: { "\(Int($0.rounded())) pt" })
            VStack(alignment: .leading, spacing: 8) {
                Text("Show the letter with").kitText(.label).accessibilityHidden(true)
                KitSegments("Show the letter with", selection: $letterMark, options: LetterMark.allCases) { $0.label }
            }
            Toggle("Show the sentence", isOn: $showsSentence)
                .toggleStyle(.kit)
            Toggle("Skip headers and page numbers", isOn: Binding { player.skipsFurniture } set: { player.skipsFurniture = $0 })
                .toggleStyle(.kit)
        }
        .padding(20)
    }
}

/// Where the "Aa" button is, for its popover to point at.
private struct SettingsAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
