import Foundation
import Observation

struct ReadingPosition: Hashable, Sendable {
    /// Index into the note's pages, and into that page's words.
    var page: Int
    var word: Int
}

/// Plays a document one word at a time.
@MainActor @Observable
final class RSVPPlayer {
    private(set) var position: ReadingPosition?
    private(set) var word: Word?
    private(set) var isPlaying = false
    private(set) var pageText = PageText()

    var wpm: Int {
        didSet {
            let clamped = min(max(wpm, Pacing.wpmRange.lowerBound), Pacing.wpmRange.upperBound)
            if wpm != clamped { wpm = clamped }
            UserDefaults.standard.set(wpm, forKey: paceKey)
        }
    }
    var skipsFurniture: Bool { didSet { UserDefaults.standard.set(skipsFurniture, forKey: "skipsFurniture") } }

    /// Each way of reading remembers its own speed.
    @ObservationIgnored var paceKey = "wpm" { didSet { if paceKey != oldValue { wpm = UserDefaults.standard.integer(forKey: paceKey) } } }

    @ObservationIgnored var onPage: (() -> Void)?
    @ObservationIgnored var onWord: (() -> Void)?
    @ObservationIgnored var onFinish: (() -> Void)?
    @ObservationIgnored private let index: TextIndex
    @ObservationIgnored private let pages: () -> [Page]
    @ObservationIgnored private var average = 1.0
    /// Extra time for the word now showing.
    @ObservationIgnored private var extra = 0.0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stepTask: Task<Void, Never>?

    init(index: TextIndex, pages: @escaping () -> [Page]) {
        self.index = index
        self.pages = pages
        UserDefaults.standard.register(defaults: ["wpm": 200, "followPace": 220, "skipsFurniture": true])
        wpm = UserDefaults.standard.integer(forKey: "wpm")
        skipsFurniture = UserDefaults.standard.bool(forKey: "skipsFurniture")
    }

    /// Takes in what was chosen in Settings while this note was open.
    func settingsChanged() {
        wpm = UserDefaults.standard.integer(forKey: paceKey)
        skipsFurniture = UserDefaults.standard.bool(forKey: "skipsFurniture")
    }

    /// Goes to a word, or the next readable one after it. Returns false at the end of the document.
    @discardableResult
    func go(to target: ReadingPosition) async -> Bool {
        var page = target.page, from = target.word
        while pages().indices.contains(page) {
            let text = await text(page)
            if Task.isCancelled { return false }
            if let found = text.words.indices.dropFirst(max(0, from)).first(where: { isReadable(text.words[$0]) }) {
                let turned = position?.page != page
                if turned || pageText.words.isEmpty {
                    pageText = text
                    average = Pacing.averageWeight(text.words)
                }
                position = ReadingPosition(page: page, word: found)
                word = text.words[found]
                if turned {
                    onPage?()
                    prefetch(page + 1)
                }
                onWord?()
                return true
            }
            page += 1
            from = 0
        }
        return false
    }

    func play() {
        guard !isPlaying, word != nil else { return }
        isPlaying = true
        task = Task {
            var deadline = ContinuousClock.now
            var shown = 0
            while !Task.isCancelled, let word, let position {
                // Ease in over the first few words, so the eye settles before full speed.
                let ramp = 1 + 0.7 * max(0, 1 - Double(shown) / 6)
                deadline += .seconds(Pacing.seconds(word, wpm: wpm, average: average) * ramp + extra)
                extra = 0
                try? await Task.sleep(until: deadline, tolerance: .milliseconds(2))
                guard !Task.isCancelled else { return }
                if self.position != position { // the reader stepped to another sentence meanwhile
                    deadline = .now
                    shown = 0
                    continue
                }
                let moved = await go(to: ReadingPosition(page: position.page, word: position.word + 1))
                guard !Task.isCancelled else { return }
                guard moved else {
                    isPlaying = false
                    onFinish?()
                    return
                }
                // After a slow page, carry on from now instead of racing to catch up.
                if ContinuousClock.now - deadline > .milliseconds(60) { deadline = .now }
                shown += 1
            }
        }
    }

    /// Gives the word now showing longer, once.
    func linger(_ seconds: Double) { extra = seconds }

    func pause() {
        extra = 0
        task?.cancel()
        task = nil
        stepTask?.cancel()
        isPlaying = false
    }

    /// Jumps to the next sentence, or back to the start of this one, then to earlier ones.
    func step(_ direction: Int) {
        guard let position else { return }
        stepTask?.cancel()
        stepTask = Task {
            if direction > 0 {
                let end = pageText.sentence(around: position.word)?.upperBound ?? position.word
                await go(to: ReadingPosition(page: position.page, word: end + 1))
            } else if let target = await sentenceStart(before: position) {
                await go(to: target)
            }
        }
    }

    private func sentenceStart(before position: ReadingPosition) async -> ReadingPosition? {
        let start = pageText.sentence(around: position.word)?.lowerBound ?? 0
        // A few words in means “say that again”; right at the start means “the one before”.
        if position.word - start > 3 { return ReadingPosition(page: position.page, word: start) }
        if let previous = pageText.words.indices.prefix(start).last(where: { isReadable(pageText.words[$0]) }) {
            return ReadingPosition(page: position.page, word: pageText.sentence(around: previous)?.lowerBound ?? previous)
        }
        for page in stride(from: position.page - 1, through: 0, by: -1) {
            let text = await text(page)
            guard let last = text.words.indices.last(where: { isReadable(text.words[$0]) }) else { continue }
            return ReadingPosition(page: page, word: text.sentence(around: last)?.lowerBound ?? last)
        }
        return ReadingPosition(page: position.page, word: start)
    }

    /// Where to pick up after a break: the start of the sentence, unless that is a long way back.
    func resumePoint(for position: ReadingPosition) async -> ReadingPosition {
        let text = await text(position.page)
        guard let sentence = text.sentence(around: position.word), position.word - sentence.lowerBound <= 25 else { return position }
        return ReadingPosition(page: position.page, word: sentence.lowerBound)
    }

    func text(_ page: Int) async -> PageText {
        guard pages().indices.contains(page), let pdfIndex = pages()[page].pdfIndex else { return PageText() }
        return await index.page(pdfIndex)
    }

    private func isReadable(_ word: Word) -> Bool { !(skipsFurniture && word.isFurniture) }

    private func prefetch(_ page: Int) {
        guard pages().indices.contains(page), let pdfIndex = pages()[page].pdfIndex else { return }
        Task.detached(priority: .utility) { [index] in _ = await index.page(pdfIndex) }
    }
}
