import PDFKit
import Testing
@testable import Saccade

private final class Token {}

func fixture(_ name: String) throws -> URL {
    let url = Bundle(for: Token.self).url(forResource: name, withExtension: "pdf") ?? Bundle.main.url(forResource: name, withExtension: "pdf")
    return try #require(url)
}

private func index(_ name: String) throws -> TextIndex { TextIndex(pdf: try Data(contentsOf: fixture(name))) }

struct ExtractionTests {
    @Test func readsTheGuideInOrderWithoutItsHeader() async throws {
        let page = try await index("Reading with Saccade").page(0)
        let read = page.words.filter { !$0.isFurniture }.map(\.text)
        #expect(read.prefix(8) == ["Why", "your", "eyes", "jump", "When", "you", "read", "a"])
        #expect(!read.joined(separator: " ").contains("Reading with Saccade"))
        #expect(page.words.filter(\.isFurniture).map(\.text) == ["Reading", "with", "Saccade", "1"] || page.words.filter(\.isFurniture).count == 4)
        #expect(read.allSatisfy { !$0.hasSuffix("-") }, "hyphenated line ends are joined: \(read.filter { $0.hasSuffix("-") })")
    }

    @Test func wordRectanglesMatchTheTextUnderThem() async throws {
        let url = try fixture("Reading with Saccade")
        let pdf = try #require(PDFDocument(url: url)), page = try #require(pdf.page(at: 1))
        let back = page.displayTransform.inverted()
        for word in try await index("Reading with Saccade").page(1).words where word.rects.count == 1 {
            let found = page.selectionForWord(at: word.rect.center.applying(back))?.string ?? ""
            #expect(!found.isEmpty && (word.text.contains(found) || found.contains(word.text)), "\(word.text) vs \(found)")
        }
    }

    @Test(arguments: 0..<4) func rotatedAndCroppedPagesKeepWordsOnThePage(_ number: Int) async throws {
        let pdf = try #require(PDFDocument(url: fixture("Rotated"))), page = try #require(pdf.page(at: number))
        let text = try await index("Rotated").page(number)
        #expect(text.words.count > 100)
        let bounds = CGRect(origin: .zero, size: page.displaySize).insetBy(dx: -1, dy: -1)
        #expect(text.words.filter { !$0.isFurniture }.allSatisfy { bounds.contains($0.rect.center) })
    }

    @Test func readsColumnsOneAfterTheOther() async throws {
        let words = try await index("Two columns").page(0).words.map(\.text)
        #expect(words.firstIndex(of: "Right") ?? 0 >= 80)
    }

    @Test func skipsAlternatingRunningHeadsAndPageNumbers() async throws {
        let page = try await index("Long book").page(250)
        #expect(page.words.first { !$0.isFurniture }?.text == "Page")
        #expect(page.words.last?.isFurniture == true)
    }

    @Test func readsScannedPages() async throws {
        let page = try await index("Scanned").page(0)
        #expect(page.isScanned)
        let text = page.words.map(\.text).joined(separator: " ")
        #expect(text.contains("Each leap is called a saccade"), "\(text)")
        let word = try #require(page.words.firstIndex { $0.text.hasPrefix("saccade") })
        let sentence = page.text(try #require(page.sentence(around: word)))
        #expect(sentence.hasPrefix("Each leap") && sentence.hasSuffix("word or two."), "\(sentence)")
    }

    @Test func joinsHyphenatedWordsButKeepsRealHyphens() {
        #expect(TextIndex.join("exam-", "ple") == "example")
        #expect(TextIndex.join("Anglo-", "Saxon") == nil)
        #expect(TextIndex.join("1914-", "18") == nil)
    }
}

struct PacingTests {
    @Test func paceMatchesTheChosenSpeed() async throws {
        let words = try await index("Reading with Saccade").page(1).words.filter { !$0.isFurniture }
        let average = Pacing.averageWeight(words)
        let seconds = words.reduce(0) { $0 + Pacing.seconds($1, wpm: 300, average: average) }
        #expect(abs(Double(words.count) / seconds * 60 - 300) < 1)
    }

    @Test func focusLetterSitsLeftOfCentreAndSkipsPunctuation() {
        #expect(Pacing.split("reading").focus == "a")
        #expect(Pacing.split("“I").focus == "I")
        #expect(Pacing.split("a").focus == "a")
        let parts = Pacing.split("(extraordinary)")
        #expect(parts.before + parts.focus + parts.after == "(extraordinary)")
    }
}

@MainActor struct PlayerTests {
    private func player(_ name: String, mix: Bool = false) throws -> RSVPPlayer {
        var pages = try Library.pages(ofPDFAt: fixture(name))
        if mix { pages.insert(.blank(.ruled), at: 1) }
        let index = try index(name)
        return RSVPPlayer(index: index) { pages }
    }

    @Test func crossesBlankNotePagesBetweenPDFPages() async throws {
        let player = try player("Reading with Saccade", mix: true)
        let last = await player.text(0).words.count
        #expect(await player.go(to: ReadingPosition(page: 0, word: last)))
        #expect(player.position?.page == 2)
    }

    @Test func stopsAtTheEnd() async throws {
        let player = try player("Reading with Saccade")
        #expect(await player.go(to: ReadingPosition(page: 2, word: 100_000)) == false)
    }

    @Test func resumesAtTheStartOfTheSentence() async throws {
        let player = try player("Reading with Saccade")
        let words = await player.text(0).words
        let jump = try #require(words.firstIndex { $0.text == "glide" })
        let point = await player.resumePoint(for: ReadingPosition(page: 0, word: jump))
        #expect(words[point.word].text == "When")
    }

    @Test func playsAtRoughlyTheRightSpeed() async throws {
        let player = try player("Long book")
        player.wpm = 600
        await player.go(to: ReadingPosition(page: 0, word: 2))
        let start = try #require(player.position)
        player.play()
        try await Task.sleep(for: .seconds(4))
        player.pause()
        let now = try #require(player.position)
        // 40 words in four seconds at 600, less the gentle start.
        #expect(now.page == start.page && (30...44).contains(now.word - start.word), "read \(now.word - start.word)")
        player.wpm = 300
    }
}
