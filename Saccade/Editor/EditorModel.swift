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

    var currentPage = 0
    var selection: TextSelection?
    var activeMark: MarkReference?
    var editingItem: Item?
    var shapes: ShapeSelection?
    /// The highlight whose note is being written.
    var noteEditor: MarkReference?
    var errorMessage: String?
    /// Says what a finger gesture just did, because there's no button press to show it.
    private(set) var notice: Notice?

    /// Where speed reading stopped. Marked in red on the page.
    private(set) var marker: ReadingPosition?
    private(set) var markerIsVisible = false
    /// Set while the speed reader covers the page: where on screen the current word sits on the page beneath.
    private(set) var stage: StageEntry?
    private(set) var highlightCount = 0
    /// The reader stopped the words without leaving, so the whole sentence is shown.
    private(set) var isPaused = false

    struct Notice: Equatable {
        var text: LocalizedStringKey
        var symbol: String
        let id = UUID()
    }

    struct StageEntry: Equatable {
        var origin: CGRect
        var isLeaving = false
    }

    @ObservationIgnored weak var canvas: CanvasController?
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var markerRect: CGRect?

    static var isMac: Bool { ProcessInfo.processInfo.isMacCatalystApp }

    init(doc: NoteDocument, library: Library) {
        self.doc = doc
        self.library = library
        player = RSVPPlayer(index: doc.text) { [weak doc] in doc?.note.pages ?? [] }
        if doc.note.kind == .pdf { tools.tool = .read } else if tools.tool == .read { tools.tool = .pen }
        player.onPage = { [weak self] in self?.pageTurned() }
        player.onFinish = { [weak self] in self?.stopReading() }
        library.onExternalChange = { [weak self] in
            guard let self else { return }
            Task {
                self.canvas?.commitInk()
                await self.doc.reloadFromDisk()
            }
        }
    }

    var isReading: Bool { stage != nil }
    var canRead: Bool { doc.note.kind == .pdf }

    // MARK: Opening and closing

    /// Called once the canvas has its size: return to where this note was last read.
    func canvasReady() {
        guard canRead, let reading = library.readings[doc.note.id],
              let page = doc.note.pages.firstIndex(where: { $0.id == reading.pageID }) else { return }
        canvas?.scroll(toPage: page)
        Task {
            let words = await player.text(page).words
            guard words.indices.contains(reading.word) else { return }
            setMarker(ReadingPosition(page: page, word: reading.word), rect: words[reading.word].rect)
            canvas?.reveal(page: page, words[reading.word].rect)
        }
    }

    func close() async {
        if isReading { endReading() }
        canvas?.endEditing()
        canvas?.commitInk()
        library.onExternalChange = nil
        await doc.flush()
    }

    /// Saves without closing, when the app goes to the background.
    func suspend() {
        if isReading { stopReading() }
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

    // MARK: Speed reading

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
        guard !isReading, !starting, let canvas else { return }
        starting = true
        defer { starting = false }
        canvas.endEditing()
        guard await player.go(to: position), let start = player.position, let word = player.word else { return }
        canvas.reveal(page: start.page, word.rect)
        canvas.clearSelection()
        activeMark = nil
        highlightCount = 0
        isPaused = false
        UIApplication.shared.isIdleTimerDisabled = true
        saveReading()
        stage = StageEntry(origin: canvas.screenRect(page: start.page, word.rect))
    }

    func togglePause() {
        guard stage?.isLeaving == false else { return }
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
        if stage?.isLeaving == false, noteEditor == nil, !isPaused { player.play() }
    }

    /// Puts the page back exactly where reading stopped, then lets the word fly home.
    func stopReading() {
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
        isPaused = false
        UIApplication.shared.isIdleTimerDisabled = false
        tools.tool = .read
    }

    private func pageTurned() {
        guard isReading, let position = player.position, let word = player.word else { return }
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
        canvas?.showMarker(page: position.page, rect)
        updateMarkerVisibility()
    }

    private func updateMarkerVisibility() {
        let visible = marker.flatMap { marker in markerRect.map { canvas?.isOnScreen(page: marker.page, $0) ?? false } } ?? false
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

    // MARK: Undo

    func undo(showing: Bool = false) { replay(showing, "Undo", "arrow.uturn.backward", \.canUndo, doc.undoManager.undo) }
    func redo(showing: Bool = false) { replay(showing, "Redo", "arrow.uturn.forward", \.canRedo, doc.undoManager.redo) }

    private func replay(_ showing: Bool, _ name: LocalizedStringKey, _ symbol: String, _ check: KeyPath<UndoManager, Bool>, _ action: () -> Void) {
        canvas?.finishErasing()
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
        let paper = pages.last { $0.pdfIndex == nil }?.paper ?? .ruled
        // Match the neighbouring page so the column of pages stays even.
        doc.editPages { $0.insert(.blank(paper, size: pages[index].size), at: index + 1) }
        canvas?.scroll(toPage: index + 1, animated: true)
        if tools.tool == .read { tools.tool = .pen }
    }

    func deletePage(_ index: Int) {
        guard doc.note.pages.count > 1 else { return }
        doc.editPages { $0.remove(at: index) }
    }

    func setPaper(_ paper: Paper) {
        doc.editPages { pages in
            for index in pages.indices where pages[index].pdfIndex == nil { pages[index].paper = paper }
        }
    }
}
