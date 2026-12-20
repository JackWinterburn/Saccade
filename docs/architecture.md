# Architecture

Saccade is one SwiftUI and UIKit app. It runs natively on iPad and iPhone, and on the Mac through Mac Catalyst. It has no server and no third-party dependencies: drawing is PencilKit, PDFs are PDFKit, text recognition is Vision, and sentence detection is NaturalLanguage.

```mermaid
flowchart TD
    App["App<br/>AppState, menus, root view"] --> LibraryUI["Library<br/>covers, deleted notes, sync sheet"]
    App --> EditorView["Editor<br/>EditorView, tool palette, pages sheet"]
    EditorView --> EditorModel
    EditorModel --> Canvas["CanvasController<br/>PencilKit canvas and pages"]
    EditorModel --> Player["RSVPPlayer<br/>timing and position"]
    EditorView --> Stage["RSVPStage<br/>the reading view"]
    Player --> TextIndex["TextIndex<br/>words and their positions"]
    EditorModel --> Doc["NoteDocument<br/>the open note"]
    Canvas --> Doc
    LibraryUI --> Library
    Doc --> Library["Library<br/>all notes, sync folder"]
    Doc --> Disk
    Library --> Disk["LibraryDisk<br/>coordinated file access"]
```

## Coordinates

Everything stored uses **page points with the origin at the top left**. `PDFPage.displayTransform` converts from PDF space, taking the crop box and rotation into account. Ink on the canvas is in canvas points and is moved into page points when it is saved, so adding or removing a page never touches the ink files of the others.

## Canvas

One `PKCanvasView` spans the whole document, so a stroke, lasso or scroll can cross pages freely. Beneath it is an underlay holding one `PageView` per page, created as it comes into view. Each shows the page background, then highlights, then photos and text.

- **Sharpness.** Pages are redrawn for the current zoom once scrolling or zooming settles, on the `PageRenderer` actor, which has its own copy of the PDF.
- **Saving ink.** `commitInk` sorts strokes by page and compares a signature per page. Only pages that changed are written.
- **Whiteboards.** A whiteboard is a single 10,000 × 10,000 point page. Its dots are drawn for the visible screen only.
- **Editing a photo or text box.** `ItemEditor` lifts the item above the ink while it is selected, then puts it back.
- **Palm rejection.** `ToolState.fingerDraws` sets PencilKit's drawing policy. It turns itself off the first time an Apple Pencil touches the page.

## Speed reading

Speed reading shows words one at a time at a fixed point, known as rapid serial visual presentation (RSVP).

1. **Find the words.** `TextIndex` reads each page's text layer into words with rectangles. Pages with almost no text are treated as scans and go through Vision instead.
2. **Clean them up.** Words hyphenated across lines are joined and keep both rectangles. Page numbers and headers repeated on nearby pages are marked as *furniture*: you can select them, but the reader skips them.
3. **Mark sentences.** A paragraph break always starts a new sentence, because headings have no full stop.
4. **Pace them.** `Pacing.weight` gives long words and the ends of clauses, sentences and paragraphs more time. Dividing by the page's average weight keeps the true speed at the chosen words per minute.
5. **Play.** `RSVPPlayer` schedules against a running deadline, so small delays don't add up.

The page stays in place beneath the reading view and turns as you read. That is what makes stopping instant: the current word flies back to its real position on a page that is already drawn. `EditorModel.StageEntry` carries that position. Resuming goes back to the start of the sentence if it is within 25 words.

## Storage

A library is a folder, with one folder per note:

```
<library>/<note id>/
    note.json             title, kind, page list
    source.pdf            the imported PDF, never modified
    reading.json          speed-reading position
    pages/<page id>.json  photos, text boxes, highlights
    ink/<page id>.ink     PencilKit drawing
    photos/<file>
```

Imported PDFs are never changed. `Exporter` draws a flattened copy when you export.

`NoteDocument` holds the open note in memory and saves one second after the last change, when the note closes, and when the app goes to the background.

## Sync

Saccade doesn't talk to iCloud itself. It keeps the library in a folder you choose, and iCloud Drive moves the files.

- **Safe access.** `LibraryDisk` makes its reads and writes of note files through `NSFileCoordinator`. `LibraryPresenter` hears about outside changes, and the open note reloads any page it has no unsaved edits on.
- **Conflicts.** When iCloud reports two versions of a file, `Merge` combines them: strokes by creation date, items and highlights by id, and page lists by keeping every page. Because it is a union, something erased on one device can come back if the same page was edited on another while offline. That is deliberate: it never loses work.
- **Changing folder.** `LibraryDisk.absorb` carries notes across when you start or stop syncing. It records which versions have already been folded in, so a side with nothing new gives way to the other, and only real divergence is merged.
- **Limits.** "Delete for good" removes a note from the current folder only. A copy left from before you started syncing comes back if you stop.

## Known limits

- Password-protected PDFs have to be unlocked before importing.
- Photos are limited to 10 MB each (`PhotoLimit.bytes`).
- Adding or deleting a page, or changing the paper, clears the undo history, because ink undo steps refer to positions on the old layout.
