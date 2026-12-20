import NaturalLanguage
import PDFKit
import Vision

/// Turns PDF pages into words with positions. Pages without a text layer are read with on-device recognition.
actor TextIndex {
    private let data: Data?
    private lazy var pdf: PDFDocument? = data.flatMap(PDFDocument.init(data:))
    private var cache: [Int: PageText] = [:]
    private var lineCache: [Int: [Line]] = [:]

    init(pdf: Data?) { data = pdf }

    var pageCount: Int { pdf?.pageCount ?? 0 }

    func page(_ index: Int) -> PageText {
        if let hit = cache[index] { return hit }
        guard let page = pdf?.page(at: index) else { return PageText() }
        var lines = lines(index)
        var scanned = false
        if lines.reduce(0, { $0 + $1.words.count }) < 4 {
            let recognised = Self.recognise(page)
            if !recognised.isEmpty {
                lines = recognised
                scanned = true
            }
        }
        let furniture = scanned
            ? Self.pageNumbers(lines, height: page.displaySize.height)
            : furniture(index, lines, height: page.displaySize.height)
        let result = PageText(words: Self.assemble(lines, furniture: furniture), isScanned: scanned)
        cache[index] = result
        return result
    }

    // MARK: Text layer

    struct Line: Sendable {
        var words: [(text: String, rect: CGRect)]
        var rect: CGRect { words.dropFirst().reduce(words[0].rect) { $0.union($1.rect) } }
        var text: String { words.map(\.text).joined(separator: " ") }
    }

    private func lines(_ index: Int) -> [Line] {
        if let hit = lineCache[index] { return hit }
        let result = pdf?.page(at: index).map(Self.extract) ?? []
        lineCache[index] = result
        return result
    }

    static func extract(_ page: PDFPage) -> [Line] {
        guard let string = page.string as NSString?, string.length > 0 else { return [] }
        let toPage = page.displayTransform
        var lines: [Line] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byLines) { _, range, _, _ in
            var words: [(String, CGRect)] = []
            for token in tokens(in: string, range) {
                guard let selection = page.selection(for: token) else { continue }
                let rect = selection.bounds(for: page).applying(toPage)
                guard rect.width > 0.1, rect.height > 0.1, rect.width.isFinite, rect.height.isFinite else { continue }
                words.append((clean(string.substring(with: token)), rect))
            }
            if !words.isEmpty { lines.append(Line(words: words)) }
        }
        return lines
    }

    /// Splits on white space, and after a dash that joins two words (“eye—and”).
    static func tokens(in string: NSString, _ range: NSRange) -> [NSRange] {
        var result: [NSRange] = []
        var start: Int?
        func close(_ end: Int) {
            if let from = start, end > from { result.append(NSRange(location: from, length: end - from)) }
            start = nil
        }
        for index in range.location..<NSMaxRange(range) {
            let unit = string.character(at: index)
            let isSpace = Unicode.Scalar(unit).map { CharacterSet.whitespacesAndNewlines.contains($0) || $0.value == 0 } ?? false
            if isSpace {
                close(index)
            } else {
                if start == nil { start = index }
                if unit == 0x2014, let from = start, index > from { close(index + 1) }
            }
        }
        close(NSMaxRange(range))
        return result
    }

    /// Typeset ligatures are single characters in many PDFs; spell them out so words measure and read correctly.
    static func clean(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0xFB00...0xFB06).contains($0.value) }) else { return text }
        return text.precomposedStringWithCompatibilityMapping
    }

    // MARK: Scanned pages

    private static func recognise(_ page: PDFPage) -> [Line] {
        let size = page.displaySize
        let scale = min(3, 3000 / max(size.width, size.height))
        guard let image = PageRenderer.bitmap(size: size * scale, draw: { context in
            context.scaleBy(x: scale, y: scale)
            page.drawUpright(in: context)
        }) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            let string = text as NSString
            let words: [(String, CGRect)] = tokens(in: string, NSRange(location: 0, length: string.length)).compactMap { token in
                guard let range = Range(token, in: text),
                      let box = try? candidate.boundingBox(for: range)?.boundingBox else { return nil }
                let rect = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                                  width: box.width * size.width, height: box.height * size.height)
                return (String(text[range]), rect)
            }
            return words.isEmpty ? nil : Line(words: words)
        }
    }

    // MARK: Headers, footers, page numbers

    private func furniture(_ index: Int, _ lines: [Line], height: CGFloat) -> Set<Int> {
        var result = Self.pageNumbers(lines, height: height)
        // Facing pages often carry different heads, so compare with the page after next as well.
        let neighbours = [index - 2, index - 1, index + 1, index + 2].filter { $0 >= 0 && $0 < pageCount }
        let repeated = Set(neighbours.flatMap { neighbour -> [String] in
            let other = self.lines(neighbour)
            let otherHeight = pdf?.page(at: neighbour)?.displaySize.height ?? height
            return Self.marginLines(other, height: otherHeight).map { Self.signature(other[$0].text) }
        })
        for line in Self.marginLines(lines, height: height) where repeated.contains(Self.signature(lines[line].text)) {
            result.insert(line)
        }
        return result
    }

    private static func marginLines(_ lines: [Line], height: CGFloat) -> [Int] {
        lines.indices.filter { lines[$0].rect.maxY < height * 0.11 || lines[$0].rect.minY > height * 0.89 }
    }

    private static func signature(_ text: String) -> String {
        text.lowercased().filter { !$0.isNumber && !$0.isWhitespace }
    }

    private static func pageNumbers(_ lines: [Line], height: CGFloat) -> Set<Int> {
        Set(marginLines(lines, height: height).filter { index in
            let text = lines[index].text.lowercased().filter { !$0.isWhitespace && !"-–—|.".contains($0) }
            return text.count <= 6 && (text.allSatisfy(\.isNumber) || text.allSatisfy { "ivxlc".contains($0) })
        })
    }

    // MARK: Assembly

    static func assemble(_ lines: [Line], furniture: Set<Int>) -> [Word] {
        var words: [Word] = []
        let rightEdge = lines.map(\.rect.maxX).max() ?? 0
        // Measured between line centres: recognised text boxes hug the letters, so their edges are uneven.
        let steps = zip(lines, lines.dropFirst()).map { $1.rect.midY - $0.rect.midY }.filter { $0 > 0 }.sorted()
        let usualStep = steps.isEmpty ? .infinity : steps[steps.count / 2]
        for (index, line) in lines.enumerated() {
            let isFurniture = furniture.contains(index)
            for (position, token) in line.words.enumerated() {
                if position == 0, !isFurniture, let last = words.last, !last.isFurniture,
                   let joined = join(last.text, token.text) {
                    words[words.count - 1].text = joined
                    words[words.count - 1].rects.append(token.rect)
                } else {
                    words.append(Word(text: token.text, rects: [token.rect], isFurniture: isFurniture))
                }
            }
            guard !isFurniture, !words.isEmpty else { continue }
            let next = lines.indices.contains(index + 1) ? lines[index + 1] : nil
            let step = next.map { $0.rect.midY - line.rect.midY } ?? .infinity
            let indented = next.map { $0.rect.minX > line.rect.minX + line.rect.height * 0.8 } ?? false
            let short = line.rect.maxX < rightEdge - line.rect.width * 0.15
            let closes = line.text.last.map { ".!?”\"’:".contains($0) } ?? false
            if step > usualStep * 1.25 || (closes && (indented || short)) {
                words[words.count - 1].endsParagraph = true
            }
        }
        markSentences(&words)
        return words
    }

    /// “exam-” + “ple” → “example”. Leaves real hyphens before capitals and digits alone.
    static func join(_ first: String, _ second: String) -> String? {
        guard let hyphen = first.last, "-\u{00AD}\u{2010}".contains(hyphen), first.count > 2,
              first.dropLast().last?.isLetter == true, second.first?.isLowercase == true else { return nil }
        return first.dropLast() + second
    }

    private static func markSentences(_ words: inout [Word]) {
        let body = words.indices.filter { !words[$0].isFurniture }
        guard !body.isEmpty else { return }
        var text = ""
        var starts: [Int: Int] = [:] // utf16 offset → word
        var length = 0
        for index in body {
            starts[length] = index
            text += words[index].text + " "
            length += words[index].text.utf16.count + 1
        }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if let word = starts[NSRange(range, in: text).location] { words[word].startsSentence = true }
            return true
        }
        words[body[0]].startsSentence = true
        // A heading has no full stop, so a paragraph break also starts a sentence.
        for (index, next) in zip(body, body.dropFirst()) where words[index].endsParagraph { words[next].startsSentence = true }
    }
}
