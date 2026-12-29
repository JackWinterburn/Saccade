import Observation
import SwiftUI
import UIKit

struct TextSelection: Hashable {
    var page: Int
    var range: ClosedRange<Int>
    var text: String
    var rects: [CGRect]
}

struct MarkReference: Hashable, Identifiable {
    var page: UUID
    var mark: Mark
    var id: UUID { mark.id }
}

/// State for one open note, shared by the canvas, the bars around it and the speed reader.
@MainActor @Observable
final class EditorModel {
    let doc: NoteDocument
    let library: Library
    let tools = ToolState()
    let player: RSVPPlayer

    /// The paper at the top of the screen is dark, whatever the system's own appearance.
    var topIsDark = false
    var currentPage = 0 { didSet { if currentPage != oldValue { matchInkToPaper() } } }
    var selection: TextSelection?
    var activeMark: MarkReference?
    var editingItem: Item?
    var shapes: ShapeSelection?
    /// The highlight whose note is being written.
    var noteEditor: MarkReference?
    var errorMessage: String?
    /// What's open beside the page.
    var panel: Panel?
    var photoSource: PhotoSource?
    private(set) var isExporting = false
    /// Says what a finger gesture just did, because there's no button press to show it.
    private(set) var notice: Notice?
    /// A stroke is being drawn, or has only just ended, so the tool bar stays out of the way.
    private(set) var barsAreFaded = false

    /// How the reading button reads. None means reading normally, which is where everyone starts.
    private(set) var readingMode: ReadingMode?
    /// The marker is moving along the page, or has been paused there.
    private(set) var isFollowing = false
    /// Where paced reading stopped. Marked in red on the page.
    private(set) var marker: ReadingPosition?
    private(set) var markerIsVisible = false
    /// Set while the speed reader covers the page: where on screen the current word sits on the page beneath.
    private(set) var stage: StageEntry?
    private(set) var highlightCount = 0
    /// The reader stopped the words without leaving, so the whole sentence is shown.
    private(set) var isPaused = false

    enum Panel { case pages, paper }

    struct Notice: Equatable {
        var text: String
        var symbol: String
        let id = UUID()
    }

    struct StageEntry: Equatable {
        var origin: CGRect
        var isLeaving = false
    }

    @ObservationIgnored weak var canvas: CanvasController?
    /// A page is on screen, and not only its outline.
    @ObservationIgnored var isDrawn = false
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var isReady = false
    /// Where to go once the canvas has its size, having followed a link here.
    @ObservationIgnored private var destination: NoteLink?
    @ObservationIgnored private var markerRect: CGRect?
    @ObservationIgnored private var paperWasDark: Bool?
    @ObservationIgnored private var rememberedPage: UUID?
    @ObservationIgnored private var unfading: Task<Void, Never>?

    static var isMac: Bool { ProcessInfo.processInfo.isMacCatalystApp }

    init(doc: NoteDocument, library: Library) {
        self.doc = doc
        self.library = library
        player = RSVPPlayer(index: doc.text) { [weak doc] in doc?.note.pages ?? [] }
        if doc.note.kind == .pdf { tools.tool = .read } else if [.read, .laser].contains(tools.tool) { tools.tool = .pen }
        readingMode = Self.savedMode
        matchInkToPaper()
        player.onWord = { [weak self] in self?.wordChanged() }
        player.onPage = { [weak self] in self?.pageTurned() }
        player.onFinish = { [weak self] in self?.stopReading() }
    }

    /// Takes in changes from other devices, until it's closed.
    func listen() {
        library.onExternalChange = { [weak self] in
            guard let self else { return }
            Task {
                self.canvas?.commitInk()
                await self.doc.reloadFromDisk()
            }
        }
    }

    var isReading: Bool { stage != nil || isFollowing }
    var canRead: Bool { doc.note.kind == .pdf }

    // MARK: Opening and closing

    /// Called once the canvas has its size: return to what was last on screen, or to where paced reading stopped if
    /// that was later, perhaps on another device.
    func canvasReady() {
        isReady = true
        let seen = library.lastSeen(doc.note.id), destination = destination
        if let destination { show(destination) } else if let seen, let page = doc.note.pages.firstIndex(where: { $0.id == seen.page }) { canvas?.scroll(toPage: page, down: seen.down) }
        guard canRead, let reading = library.readings[doc.note.id],
              let page = doc.note.pages.firstIndex(where: { $0.id == reading.pageID }) else { return }
        let goesThere = destination == nil && reading.updatedAt > (seen?.date ?? .distantPast)
        if goesThere { canvas?.scroll(toPage: page) }
        Task {
            let words = await player.text(page).words
            guard words.indices.contains(reading.word) else { return }
            setMarker(ReadingPosition(page: page, word: reading.word), rect: words[reading.word].rect)
            if goesThere { canvas?.reveal(page: page, words[reading.word].rect) }
        }
    }

    /// Goes to the page or highlight a link is to.
    func show(_ link: NoteLink) {
        guard isReady else { return destination = link }
        destination = nil
        guard let page = doc.note.pages.firstIndex(where: { $0.id == link.page }) else { return }
        if isReading { endReading() }
        canvas?.scroll(toPage: page)
        guard let mark = doc.content(doc.note.pages[page].id).marks.first(where: { $0.id == link.mark }) else { return }
        canvas?.reveal(page: page, mark.rects.first ?? .zero)
        activeMark = MarkReference(page: doc.note.pages[page].id, mark: mark)
    }

    private func rememberPlace() {
        let pages = doc.note.pages
        guard doc.note.kind != .whiteboard, let place = canvas?.place, pages.indices.contains(place.page), pages.indices.contains(place.reading) else { return }
        rememberedPage = pages[place.reading].id
        library.setLastSeen(pages[place.page].id, down: place.down, reading: rememberedPage, in: doc.note.id)
    }

    /// Scrolling has come to rest. Progress through a PDF follows the page on screen.
    func scrollSettled() {
        guard canRead, let place = canvas?.place, doc.note.pages.indices.contains(place.reading), doc.note.pages[place.reading].id != rememberedPage else { return }
        rememberPlace()
    }

    func close() async {
        if isReading { endReading() }
        rememberPlace()
        canvas?.endEditing()
        canvas?.commitInk()
        library.onExternalChange = nil
        await doc.flush()
        // What was typed on it can be searched for from now on.
        await library.readPages()
    }

    /// Saves without closing, when the app goes to the background.
    func suspend() {
        if isReading { stopReading() }
        rememberPlace()
        canvas?.commitInk()
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await doc.flush()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    func viewSettled() { updateMarkerVisibility() }

    func pagesChanged() {
        currentPage = min(currentPage, doc.note.pages.count - 1)
        marker = nil
        markerRect = nil
        canvas?.showMarker(page: 0, nil)
        guard let reading = library.readings[doc.note.id],
              let page = doc.note.pages.firstIndex(where: { $0.id == reading.pageID }) else { return }
        Task {
            let words = await player.text(page).words
            if words.indices.contains(reading.word) { setMarker(ReadingPosition(page: page, word: reading.word), rect: words[reading.word].rect) }
        }
    }

    // MARK: Paced reading

    /// Switching to a way of reading starts it. Going back to normal clears the red mark away too.
    func choose(_ mode: ReadingMode?) {
        readingMode = mode
        UserDefaults.standard.set(mode?.rawValue, forKey: "readingMode")
        canvas?.showMarker(page: marker?.page ?? 0, mode == nil ? nil : markerRect)
        updateMarkerVisibility()
        if mode != nil { toggleReading() }
    }

    func showMarker() {
        if let marker, let markerRect { canvas?.reveal(page: marker.page, markerRect) }
    }

    /// What the main button will do, so its label can say so.
    enum StartPoint { case selection, marker, page }

    var startPoint: StartPoint {
        if selection != nil { return .selection }
        return markerIsVisible ? .marker : .page
    }

    func toggleReading() {
        if isReading { return togglePause() }
        Task {
            switch startPoint {
            case .selection:
                guard let selection else { return }
                await startReading(at: ReadingPosition(page: selection.page, word: selection.range.lowerBound))
            case .marker: await resume()
            case .page:
                guard let start = await canvas?.firstVisibleWord() else {
                    errorMessage = "There’s no readable text on this page. Scroll to a page with text and try again."
                    return
                }
                await startReading(at: start)
            }
        }
    }

    func resume() async {
        guard let marker else { return }
        await startReading(at: player.resumePoint(for: marker))
    }

    func startReading(at position: ReadingPosition) async {
        guard !isReading, !starting, let canvas, let mode = readingMode else { return }
        starting = true
        defer { starting = false }
        canvas.endEditing()
        player.paceKey = mode.paceKey
        guard await player.go(to: position), let start = player.position, let word = player.word else { return }
        if mode == .words { canvas.reveal(page: start.page, word.rect) }
        canvas.clearSelection()
        activeMark = nil
        highlightCount = 0
        isPaused = false
        UIApplication.shared.isIdleTimerDisabled = true
        saveReading()
        guard mode == .words else {
            tools.tool = .read
            isFollowing = true
            wordChanged()
            // Time to find the marker before it sets off.
            player.linger(0.6)
            player.play()
            return
        }
        stage = StageEntry(origin: canvas.screenRect(page: start.page, word.rect))
    }

    /// Follows on from another word.
    func follow(from position: ReadingPosition) async {
        guard isFollowing else { return }
        if await player.go(to: position) { saveReading() }
    }

    private func wordChanged() {
        guard isFollowing, let position = player.position, let word = player.word else { return }
        if canvas?.follow(page: position.page, word.rect) == true { player.linger(0.45) }
    }

    /// Reading is going on and hasn't begun to wind up.
    private var isUnderWay: Bool { isReading && stage?.isLeaving != true }

    func togglePause() {
        guard isUnderWay else { return }
        isPaused.toggle()
        if isPaused {
            player.pause()
            saveReading()
        } else {
            release()
        }
    }

    /// Stops the words for a moment while something else has the reader's attention.
    func hold() { player.pause() }

    /// Carries on, unless the reader had paused.
    func release() {
        if isUnderWay, noteEditor == nil, !isPaused { player.play() }
    }

    /// Puts the page back exactly where reading stopped, then lets the word fly home.
    func stopReading() {
        guard !isFollowing else { return endReading() }
        guard stage?.isLeaving == false, let position = player.position, let word = player.word else { return }
        player.pause()
        canvas?.reveal(page: position.page, word.rect)
        setMarker(position, rect: word.rect)
        saveReading()
        stage = StageEntry(origin: canvas?.screenRect(page: position.page, word.rect) ?? .zero, isLeaving: true)
    }

    func stageLeft() {
        guard stage?.isLeaving == true else { return }
        endReading()
    }

    private func endReading() {
        player.pause()
        if let position = player.position, let word = player.word { setMarker(position, rect: word.rect) }
        saveReading()
        stage = nil
        isFollowing = false
        isPaused = false
        UIApplication.shared.isIdleTimerDisabled = false
        tools.tool = .read
    }

    private func pageTurned() {
        guard isReading, let position = player.position, let word = player.word else { return }
        guard !isFollowing else { return saveReading() }
        // Keep the page beneath in step, so leaving never has to wait for it to draw.
        canvas?.reveal(page: position.page, word.rect)
        saveReading()
    }

    private func saveReading() {
        guard let position = player.position, doc.note.pages.indices.contains(position.page) else { return }
        library.setReading(ReadingState(pageID: doc.note.pages[position.page].id, word: position.word), for: doc.note.id)
    }

    private func setMarker(_ position: ReadingPosition, rect: CGRect) {
        marker = position
        markerRect = rect
        canvas?.showMarker(page: position.page, readingMode == nil ? nil : rect)
        updateMarkerVisibility()
    }

    private func updateMarkerVisibility() {
        let visible = readingMode != nil && marker.flatMap { marker in markerRect.map { canvas?.isOnScreen(page: marker.page, $0) ?? false } } ?? false
        if visible != markerIsVisible { markerIsVisible = visible }
    }

    // MARK: Highlights

    @discardableResult
    private func addMark(page: Int, text: String, rects: [CGRect], color: MarkColor) -> MarkReference {
        let mark = Mark(rects: rects, text: text, color: color)
        let id = doc.note.pages[page].id
        doc.edit(id) { $0.marks.append(mark) }
        return MarkReference(page: id, mark: mark)
    }

    func highlightSelection(_ color: MarkColor) {
        guard let selection else { return }
        addMark(page: selection.page, text: selection.text, rects: selection.rects, color: color)
        canvas?.clearSelection()
    }

    func noteOnSelection() {
        guard let selection else { return }
        noteEditor = addMark(page: selection.page, text: selection.text, rects: selection.rects, color: .yellow)
        canvas?.clearSelection()
    }

    func copySelection() {
        UIPasteboard.general.string = selection?.text
        canvas?.clearSelection()
    }

    private func markCurrentSentence() -> MarkReference? {
        guard let position = player.position, let range = player.pageText.sentence(around: position.word) else { return nil }
        let rects = player.pageText.lineRects(range), id = doc.note.pages[position.page].id
        if let existing = doc.content(id).marks.first(where: { $0.rects == rects }) { return MarkReference(page: id, mark: existing) }
        highlightCount += 1
        return addMark(page: position.page, text: player.pageText.text(range), rects: rects, color: .yellow)
    }

    /// Marks the sentence being read without stopping.
    func highlightCurrentSentence() { _ = markCurrentSentence() }

    func noteCurrentSentence() {
        hold()
        saveReading()
        noteEditor = markCurrentSentence()
    }

    func noteEditorClosed() {
        canvas?.becomeFirstResponder()
        release()
    }

    func update(_ reference: MarkReference, _ change: (inout Mark) -> Void) {
        doc.edit(reference.page) { content in
            guard let index = content.marks.firstIndex(where: { $0.id == reference.id }) else { return }
            change(&content.marks[index])
            if activeMark?.id == reference.id { activeMark?.mark = content.marks[index] }
        }
    }

    func delete(_ reference: MarkReference) {
        doc.edit(reference.page) { $0.marks.removeAll { $0.id == reference.id } }
        activeMark = nil
    }

    // MARK: Drawing

    func strokeBegan() {
        unfading?.cancel()
        unfading = nil
        barsAreFaded = true
    }

    /// The bars come back a moment later, so they don't flicker between letters. Safe to call more than once.
    func strokeEnded() {
        guard barsAreFaded, unfading == nil else { return }
        unfading = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            barsAreFaded = false
            unfading = nil
        }
    }

    // MARK: Undo

    func undo(showing: Bool = false) { replay(showing, "Undo", "arrow.uturn.backward", \.canUndo, doc.undoManager.undo) }
    func redo(showing: Bool = false) { replay(showing, "Redo", "arrow.uturn.forward", \.canRedo, doc.undoManager.redo) }

    private func replay(_ showing: Bool, _ name: String, _ symbol: String, _ check: KeyPath<UndoManager, Bool>, _ action: () -> Void) {
        canvas?.finishInk()
        // Puts down a photo or text box first, so its frame can't be left behind by the change.
        canvas?.endEditing()
        let possible = doc.undoManager[keyPath: check]
        if possible { action() }
        guard showing else { return }
        let notice = Notice(text: possible ? name : "Nothing to \(symbol.hasSuffix("backward") ? "undo" : "redo")", symbol: symbol)
        self.notice = notice
        Task {
            try? await Task.sleep(for: .seconds(1))
            if self.notice == notice { self.notice = nil }
        }
    }

    /// Settings may have changed how and how fast to read.
    func settingsChanged() {
        readingMode = Self.savedMode
        canvas?.showMarker(page: marker?.page ?? 0, readingMode == nil ? nil : markerRect)
        updateMarkerVisibility()
        player.settingsChanged()
    }

    private static var savedMode: ReadingMode? { UserDefaults.standard.string(forKey: "readingMode").flatMap(ReadingMode.init) }

    func exportPDF() {
        canvas?.endEditing()
        canvas?.commitInk()
        isExporting = true
        Task {
            do { try await Exporter.share(doc) } catch { errorMessage = "The PDF couldn’t be exported. \(error.localizedDescription)" }
            isExporting = false
        }
    }

    // MARK: Photos and pages

    func addPhoto(_ data: Data) async {
        do {
            let photo = try await doc.addPhoto(data)
            canvas?.insertPhoto(named: photo.name, size: photo.size)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addPage() {
        let pages = doc.note.pages
        let index = min(currentPage, pages.count - 1)
        // Match the paper already in the note, and the size of the neighbouring page so the column stays even.
        let page = pages.last { $0.pdfIndex == nil }?.blankCopy(size: pages[index].size)
            ?? .blank(library.paper.notebook, size: pages[index].size, spacing: library.paper.spacing(library.paper.notebook))
        doc.editPages { $0.insert(page, at: index + 1) }
        canvas?.scroll(toPage: index + 1, animated: true)
        if tools.tool == .read { tools.tool = .pen }
    }

    func deletePage(_ index: Int) {
        guard doc.note.pages.count > 1 else { return }
        doc.editPages { $0.remove(at: index) }
    }

    /// The sheet that speaks for all the paper in this note.
    var paperPage: Page? { doc.note.pages.first { $0.pdfIndex == nil } }

    func setPaper(_ paper: Paper) { doc.editPaper { $0.setPaper(paper, spacing: library.paper.spacing(paper)) } }

    /// `spacing` is that of an A4 page.
    func setSpacing(_ spacing: CGFloat) { doc.editPaper { $0.a4Spacing = spacing } }

    var usesDarkPaper: Bool { doc.note.pages.contains(where: \.isDark) }

    /// Changes every sheet of paper in the note, and any ink that would disappear into it. Pages of a PDF stay as they are.
    func setDarkPaper(_ isDark: Bool) {
        canvas?.endEditing()
        canvas?.commitInk()
        let pages = doc.note.pages.filter { $0.pdfIndex == nil }
        for page in pages {
            if let drawing = doc.drawings[page.id], !drawing.strokes.isEmpty { doc.setDrawing(drawing.adapted(toDark: isDark), page: page.id) }
        }
        doc.editPages { pages in
            for index in pages.indices where pages[index].pdfIndex == nil { pages[index].dark = isDark ? true : nil }
        }
        matchInkToPaper()
    }

    /// Swaps a black pen for a white one on black paper, and back.
    private func matchInkToPaper() {
        guard doc.note.pages.indices.contains(currentPage) else { return }
        let isDark = doc.note.pages[currentPage].isDark
        guard paperWasDark != isDark else { return }
        paperWasDark = isDark
        if let hex = InkColor.adapted(tools.penColor, toDark: isDark) { tools.penColor = hex }
    }
}
