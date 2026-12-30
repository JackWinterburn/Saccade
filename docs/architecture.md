# Architecture

Saccade is one SwiftUI and UIKit app. It runs natively on iPad and iPhone, and on the Mac through Mac Catalyst. It has no server of its own, though the Mac app can answer AI apps on the same Mac. Drawing is PencilKit, PDFs are PDFKit, text recognition is Vision, and sentence detection is NaturalLanguage. Its one dependency is [Forme](https://github.com/JackWinterburn/Forme), the block editor made for it, which is in its own repository.

```mermaid
flowchart TD
    App["App<br/>AppState, preferences, root view"] --> LibraryUI["Library<br/>folders, covers, deleted notes"]
    Commands["Commands<br/>AppAction, menu bar, palette"] --> App
    App --> Settings["Settings"]
    App --> EditorView["Editor<br/>EditorView, tool palette, pages sheet"]
    App --> TextNoteView["Documents<br/>TextNoteView"]
    TextNoteView --> TextNote["TextNote<br/>the open document"]
    TextNote --> Forme["Forme package<br/>block editor"]
    TextNote --> Library
    TextNote --> Disk
    EditorView --> EditorModel
    EditorModel --> Canvas["CanvasController<br/>PencilKit canvas and pages"]
    EditorModel --> Player["RSVPPlayer<br/>timing and position"]
    EditorView --> Stage["RSVPStage<br/>word by word"]
    Player --> TextIndex["TextIndex<br/>words and their positions"]
    EditorModel --> Doc["NoteDocument<br/>the open note"]
    Canvas --> Doc
    LibraryUI --> Library
    LibraryUI --> DatabaseUI["Databases<br/>table, list, board, calendar"]
    TextNoteView --> DatabaseUI
    DatabaseUI --> Databases["Databases<br/>items and fields"]
    Databases --> Disk
    Assistant["Assistant<br/>Shortcuts, AI apps"] --> Library
    Assistant --> Databases
    Doc --> Library["Library<br/>all notes, sync folder"]
    Doc --> Disk
    LibraryUI --> Kit["Kit<br/>colours, type, icons, controls"]
    EditorView --> Kit
    TextNoteView --> Kit
    Settings --> Kit
    Commands --> Kit
    Library --> Disk["LibraryDisk<br/>coordinated file access"]
```

## Interface

The app draws its own controls, from `Saccade/Kit`, instead of using Apple's. `Theme` holds the colours, and `docs/design-kit.md` says what each part is for and what stays the system's. Forme knows nothing of the kit: `DocumentTheme` hands it the colours, typefaces and drawings.

## Coordinates

Everything stored uses **page points with the origin at the top left**. `PDFPage.displayTransform` converts from PDF space, taking the crop box and rotation into account. Ink on the canvas is in canvas points and is moved into page points when it is saved, so adding or removing a page never touches the ink files of the others.

## Canvas

One `PKCanvasView` spans the whole document, so a stroke, lasso or scroll can cross pages freely. Beneath it is an underlay holding one `PageView` per page, created as it comes into view. Each shows the page background, then highlights, then photos and text.

- **Edge to edge.** The smallest zoom is the one at which the widest page fills the window. Pages touch, with a hairline between them. `fillEdges` carries the paper on above the first page, and narrower pages get a surround in their own paper colour.
- **The spare page.** A blank page is always drawn after the last one. It isn't part of the note until something is put on it; then `addSpare` appends it with `NoteDocument.append`, which leaves the undo history alone. It counts towards the canvas's content size, because PencilKit ignores strokes that begin outside it, and a negative inset stops it being scrolled to.
- **Dark paper.** Each page stores whether it is dark, and `Page.isDark` is always false for a PDF page. Ink colours really change when the paper does (`InkColor`), so what is saved is what is seen and exported. The canvas is kept in light mode, because PencilKit would otherwise swap colours itself.
- **Spacing.** Each page stores its own line height or gap, so changing the default never moves lines under existing handwriting. It is in proportion to the page's width, because every page fills the screen; `Page.a4Spacing` is what people see and what `PaperDefaults` keeps. Defaults stay on the device.
- **Status bar.** Its colour follows the paper beneath it, not the system's appearance. Beside the list of notes it lies over both, so it goes by the system.
- **Sharpness.** Pages are redrawn for the current zoom once scrolling or zooming settles, on the `PageRenderer` actor, which has its own copy of the PDF.
- **Saving ink.** `commitInk` sorts strokes by page and compares a signature per page. Only pages that changed are written.
- **Whiteboards.** A whiteboard is a single 10,000 × 10,000 point page. Its dots are drawn for the visible screen only.
- **Editing a photo or text box.** `ItemEditor` lifts the item above the ink while it is selected, then puts it back.
- **Eraser ring.** `EraserRing` follows the touch or pointer. `PKEraserTool(.bitmap)` changes width with speed, which no ring could show, so the eraser is `.fixedWidthBitmap`. PencilKit measures that width on screen, not on the page. The whole-stroke eraser has no public size; its 10-point reach was measured.
- **Borrowed eraser.** An eraser chosen with the Pencil goes back when a stroke ends and the ink has changed. `TouchWatcher` reports touches without taking part in recognition.
- **Cutting neat lines.** PencilKit erases by masking, and on perfectly straight strokes its masks leave sides that fade away. `NeatCut` replaces those with shorter strokes. It waits for a quarter-second pause, because PencilKit drops a touch that lands while its ink is being swapped.
- **Undo.** PencilKit's own undo steps stop working once the app puts ink on the canvas itself. `InkCanvas` hides the undo manager from PencilKit, and `InkChange` records each change as the run of strokes that differs.
- **PencilKit's tap menu.** It takes the keyboard from a new text box, so the app's own tap goes first everywhere.
- **Lasso.** The app has its own (`Lasso`, `LassoController`, `LassoView`). PencilKit's lasso can move ink but not turn or resize it, and only iOS 27 says which strokes it has picked up. The loop follows touches from `TouchWatcher`, because PencilKit's gesture view stops the app's own recognisers from starting. While ink is moving, its strokes are off the canvas and a picture of them follows the finger. When it's put down, each stroke goes back to its place in the drawing order with a new transform, as one step to undo. Shapes follow without any change to their records.
- **Holding a selection with two fingers.** Turning off the scroll view's pinch isn't enough, as PencilKit's canvas can still zoom. So the page is pinned: its zoom limits are set to the current zoom and its scroll position is held until both fingers lift.
- **Tap to undo.** UIKit's tap recogniser counts a resting palm as another finger, so it misses most taps made straight after writing. `FingerTaps` instead follows each touch from `TouchWatcher`. One counts if it lands with the Pencil off the page, is no bigger than a fingertip, and is brief and still. If something else is down, it waits 0.6 seconds to see whether that was a hand.
- **Laser pointer.** `LaserView` is layers above the canvas. It never touches the note.
- **Keyboard.** The canvas works out for itself how far to scroll for a text box or shape. `scrollRectToVisible` ignores the negative inset that hides the spare page.
- **Palm rejection.** `ToolState.fingerDraws` sets PencilKit's drawing policy. It turns itself off the first time an Apple Pencil touches the page.

## Shapes

A shape is an ordinary PencilKit stroke, so the lasso, eraser, export and older versions all treat it as ink. Beside it, the page's JSON holds a `Shape`: its geometry, its group, and the stroke's creation date in milliseconds, which is how the two find each other.

- **Recognising.** `ShapeController` watches the touch. After 450 ms within 5 points it passes the path to `ShapeRecognizer`, which has no state and no UIKit. It prefers to find nothing over finding the wrong thing, because handwriting often pauses.
- **Holding on.** PencilKit's live stroke is cancelled and `ShapePreview` draws the neat one until the touch lifts.
- **Fill and words.** Both are in the `Shape` record and drawn by `PageView` beneath the ink, so they move and turn with it. `ShapeGeometry.textArea` is the largest sensible box inside the outline, and `ShapeText.fitted` shrinks words that don't fit it. They are black or white, whichever is easier to read on the fill.
- **Thickness.** A pen draws a line about twice its stated width less 4 points, and nothing at 2 or under (measured). `ShapeStyle.drawnWidth` converts, so the slider means what is seen.
- **Weight.** PencilKit's point sizes don't match its tool widths. `PenMemory` copies the weight of the last real stroke from the same pen, and measured factors stand in until there is one.
- **Moving.** Geometry is kept in the stroke's own coordinates. When the lasso moves a stroke it changes only the transform, so the record needs no update.
- **Snapping.** `ShapeSnap.fit` slides one corner onto an anchor, then turns and stretches the shape slightly if a second corner can reach one too. That is how a roof lands on both corners of a house.
- **Joining.** Shapes are joined if they share a group *and* still touch. A piece carried off with the lasso has therefore left, with nothing to clean up.
- **Reshaping.** `ShapeSnap.reshape` moves one handle and brings attached ends along. A handle that snaps goes exactly to the anchor, even if a square ends up slightly off square.
- **Erasing.** A partly erased shape is plain ink, and its words become a text box. Its record stays while the note is open, so undo can bring the shape back, and is dropped the next time the note opens if it is more than a day old.

## Documents

A typed document has no pages, canvas or ink, so it has its own screen (`TextNoteView`) and its own open-note class (`TextNote`) beside `EditorView` and `NoteDocument`. `OpenNote` decides which one opens. Folders, search, covers, deleting and sync treat it like any other note.

Forme does the editing, merging and drawing. Saccade gives it files: `TextNote` saves a second after the last change, keeps photos and other files in the note's folder, and hands over the copy on disk when another device changes it.

`LibraryDisk.save` merges with what is on disk before writing, so a change that arrives between two saves isn't lost. A document that can't be read, or that a newer version of the app wrote, is never overwritten.

`Library.words` holds the text of each note for search: a document's blocks, a PDF's own words, and whatever is typed on pages. A PDF's words are read once and kept in the caches folder (`NoteText`). Scanned PDFs and handwriting aren't searched, and neither is a PDF that's still in iCloud.

- **Drawings.** `DrawingEmbed` is a Forme block of Saccade's own. The block holds a height and the name of an ink file, which sits with the ink of ordinary pages, so sync merges its strokes in the same way. Every drawing is 720 points wide on paper and scaled to fit, so it looks the same on a phone. `Drawings` holds the ink of the open document. If a block is duplicated, both share a file until one is drawn on, which then gets a copy.
- **Everything else in a drawing.** Shapes, text boxes, photos and paper are kept in the block (`Block.drawn`, `Block.drawingPage`), so copying, moving, syncing and exporting carry them along. Photos are also listed in its `files`. If two devices add to one drawing at once, `BlockDocument.merge` keeps what both added. `Drawings.drew` records ink and the rest as one step to undo.
- **One set of tools.** `ShapeController` and `LassoController` work on anything that is an `InkPages`: a notebook (`NoteDocument`) or a drawing (`DrawingView`). The bars at the bottom work on an `InkEditing`. So a change to a tool is a change everywhere. The one difference is that a drawing goes by the system's light or dark appearance, and a page has a paper colour of its own.
- **Drawing past the bottom.** The canvas is taller than its box, so the box can grow while the pen is still down. PencilKit blanks its ink when its canvas changes size, so that waits for a pause in writing, and a picture of the ink covers it. PencilKit also says the pen has lifted shortly *before* it adds the stroke. Nothing may set `canvas.drawing` in between, or the stroke vanishes from the screen.
- **Replacing a photo** uses a picker of its own. With the usual one, giving up would leave the next photo added going in the old one's place.
- **Synced blocks.** Each is a document of its own in `synced`, with its pictures, drawings and other files beside it, as no one note owns them. The note a file was added in keeps its copy too. `Library.synced` has those in documents that have been read. `TextNote.flush` copies new files there with `LibraryDisk.copy`, saves the synced blocks, and then the document, which has a copy of the words. A file that's still in iCloud isn't waited for. If its note is deleted first, `LibraryDisk.delete` moves it there. The files are never deleted, because nothing says whether another device still shows one. Notes that aren't open are indexed with what their synced blocks say now, but their covers aren't redrawn until they're next changed.
- **Files.** They're kept with the photos, under names of their own, and treated the same: copied when blocks move, carried along by `absorb`, and deleted only with the note, because undo may want them back. `StoredFiles` copies them from disk to disk and never reads them in, and moves each into place only once it's whole. There's no limit but the room on the device; `FileLimit.asks` is the size to ask about first.
- **Files that aren't here.** `LibraryDisk.state` tells one that's in iCloud and not downloaded from one that hasn't been heard of yet. In a library that doesn't sync, that one is missing.
- **Bookmarks.** `LinkFetching` is the only thing that uses the network, and only when a bookmark is made or refreshed. `WebLinkFetcher` sends a plain request over HTTPS with no cookies, language or app name, and stops after 12 seconds, 2 MB of page or 8 MB of picture. Apple's LinkPresentation has no description, site name or size limit, and runs the page's scripts. The Mac app has the `network.client` entitlement for this alone.
- **Links.** `NoteLink` is an ordinary link in the text, `saccade://note/<id>`, with a page and highlight if it leads to one, or `#<block id>` for a block in a document. `Library.links` is worked out from the documents themselves with the search words, so **Linked from** needs no file and can't fall out of step.
- **Moving blocks.** `TextNote.move` writes the blocks to the other document first, with copies of their files under new names, and only then takes them away here. Undoing brings them back here and leaves the others there.
- **Folded sections** and toggles are kept in user defaults, not in the document, so that folding on one device doesn't change what another shows.
- **Contents.** Forme lists the headings in the text and beside it. `Preferences.floatingContents` is the default for the list beside it, and the switch in the outline is a document's own setting. `TextNote.printed` marks the title it adds with `isTitle`, so that the contents leave it out.
- **Equations** are all Forme's. A block's LaTeX is its text, and in a line it's in the words between dollar signs, so `Library.words` finds both.
- **Page style.** The font, small text and full width belong to each document, in Forme's `PageStyle`. `Library.pageStyle` is what new ones start with. `createDocument` writes it into them, so changing it later leaves older documents alone.
- **Icon and cover.** Both are settings of the document, kept by Forme. A cover's picture is a file with the note's photos, and stays when the cover is changed, so that can be undone. `TextNote.flush` copies the icon into `Note.icon`, so lists show it before any document is read. `Library.icon(of:)` prefers what the document itself said when it was indexed, because older versions of the app drop it from the note.
- **Template buttons.** `TextNote.template` is the draft being changed, with an editor of its own. Photos added there go with the note's others. Drawings in a template are shown but not drawn on, as `Drawings` belongs to one editor.
- **Importing.** `MarkdownImport` takes the title from the file's front matter or first heading, and Forme reads the rest.

## Graph

`Library.graph` is worked out each time it's asked for, from what documents say, the databases they show, synced blocks, databases' fields, and `HandLink`, which is a link made in the graph. Only the last has a file. `GraphScreen` asks for it only once every document has been read, and not while a note covers it.

- **`NoteGraph`** is a plain value: notes, and one line between any two that are linked, with all the reasons for it.
- **`GraphLayout`** finds places. The same graph always comes out the same, and notes that have a place keep it, so a new note doesn't disturb the map someone knows. Only close pairs push each other apart, found by a grid, so a large library stays quick.
- **`GraphModel`** has what's chosen, hidden and being dragged, and outlives the screen. Places are kept in user defaults, as a small screen and a large one want different ones, and dragging shouldn't write to the sync folder.
- **`GraphCanvas`** draws everything in one `Canvas`. The model is read before drawing, because a change to something read only inside a `Canvas` isn't noticed. VoiceOver gets an element for each note through `accessibilityChildren`. Gestures are UIKit's, since SwiftUI can't tell a trackpad's scroll from a drag.

## Databases and AI access

These have [a page of their own](databases.md): what's stored, how changes are merged and undone, and how AI apps and Shortcuts get in.

## The sidebar and opening a note

There is one sidebar, `Sidebar`, in one `NavigationSplitView`. The library is never taken down: `RootView` draws an open note over the detail side of it, so the sidebar stays as it is while notes come and go. On a narrow window or an iPhone the note covers everything. While it's covered, the library is hidden and disabled, and doesn't load covers.

**Showing and hiding the sidebar.** Everything goes through `AppState.showSidebar`: the sidebar's button and swipe, the button over a note, and the shortcut. An open note takes its new width at once and then slides by the sidebar's width (`AppState.slide`), since animating the width would wrap its words afresh with every frame. The slide starts a moment after the sidebar does. The system calls the binding from inside its own animation, where a change to the note would be animated twice, and a second change made there stops the app. `noteSlide` lets the floating bars reach the window's edge meanwhile, and in Forme a cover carries on past the side of the page. Forme also keeps the line being read, or the caret, where it is whenever the page's width changes.

`AppState.show` adds the next note's screen unseen, waits until it says it's drawn, and only then animates it, so an animation never waits for a file or shows a blank page. The note before it closes afterwards, and `run` waits for it to be saved before opening another. A note that can't be read leaves you where you were.

Two things keep it from jumping:

- `Growth` scales what's drawn without changing the layout. UIKit still changes `safeAreaInsets` for a view that's scaled, so both editors are given the safe area by a `GeometryReader` outside them.
- On a Mac, the navigation bar uses the iPad's style. The Mac's own puts the search box and buttons in the window's toolbar, which moves the whole window's contents when it goes. Search boxes are the kit's own `KitSearchField`.

**Scrolling.** The system decides what a wheel or trackpad scrolls when the scrolling begins, and keeps to it until there's a pause. Nothing done to that view changes it, not even removing it. As the library is still there under a note, clicking a note in the middle of a scroll would leave the hidden library scrolling and the note stuck. `ScrollHandover` listens to scrolling on the window. When nothing that got a scroll is still using it, it moves whatever is under the pointer.

**Dragging.** A SwiftUI list keeps drops from `onDrop` and `dropDestination`, both on its rows and on itself. `SidebarDrops` therefore takes over as drop delegate of the collection view behind the list, which it finds from `DropMark`, a clear view behind each row that also says where the row is. SwiftUI may put its own delegate back, so it's checked again whenever something is picked up. `Library.canDrop` decides what may go where. An open note has its own copy of `Note`, so moving it goes through `OpenNote.file(like:)`, or its next save would put it back.

## Reading modes

`ReadingMode` is either unset, which means normal reading, *word by word* or *follow along*. Word by word shows words one at a time at a fixed point, known as rapid serial visual presentation (RSVP). Both modes share the same words, pacing and player, so a position in one is a position in the other. Only the speed is kept separately.

1. **Find the words.** `TextIndex` reads each page's text layer into words with rectangles. Pages with almost no text are treated as scans and go through Vision instead.
2. **Clean them up.** Words hyphenated across lines are joined and keep both rectangles. Page numbers and headers repeated on nearby pages are marked as *furniture*: you can select them, but the reader skips them.
3. **Mark sentences.** A paragraph break always starts a new sentence, because headings have no full stop.
4. **Pace them.** `Pacing.weight` gives long words and the ends of clauses, sentences and paragraphs more time. Dividing by the page's average weight keeps the true speed at the chosen words per minute.
5. **Play.** `RSVPPlayer` schedules against a running deadline, so small delays don't add up.

**Follow along** stays on the page. `CanvasController.follow` moves the marker to each word, gliding along a line and jumping between lines. It scrolls only when the marker leaves the comfortable middle of the screen, then holds that word a little longer (`RSVPPlayer.linger`) so the eye can find it again.

**Word by word** covers the page with `RSVPStage`. Pausing shows the sentence. Up to three lines of the sentence sit under the word, which stays where the eye already is, with that word in bold. The lines are broken once, so they don't move as the bold does.

The controls sit in one row where there is 640 points of width, including an iPhone held sideways, and in two rows otherwise.

The page stays in place beneath the reading view and turns as you read. That is what makes stopping instant: the current word flies back to its real position on a page that is already drawn. `EditorModel.StageEntry` carries that position. Resuming goes back to the start of the sentence if it is within 25 words.

## Storage

A library is a folder, with one folder per note and one file per library folder:

```
<library>/folders/<folder id>.json   name, colour, parent
<library>/synced/<id>.json          a synced block, with its files in synced/ink and synced/photos
<library>/links/<id>_<id>.json      a link between two notes, made in the graph
<library>/databases/<id>/           database.json, and a file for each item in items/
<library>/<note id>/
    note.json             title, kind, page list, paper, folder
    source.pdf            the imported PDF, never modified
    reading.json          where paced reading stopped
    place.json            the page last on screen, for PDFs
    document.json         the blocks of a typed document
    pages/<page id>.json  photos, text boxes, highlights, shapes
    ink/<page id>.ink     PencilKit drawing, on a page or in a document
    photos/<file>         photos, and other files in a document
```

Notes and folders each point at the folder they are in, so moving a folder changes one small file however much it holds. `FolderTree` builds the tree from those pointers. Unsorted isn't a folder: it is every note whose folder is missing or not set.

Imported PDFs are never changed. `Exporter` draws a flattened copy when you export.

The page last on screen is kept in user defaults. PDFs also save it to `place.json`, which is what the library's progress line goes by, so it follows you between devices. `Library.progress` falls back on `reading.json` only when that is newer, which means another device has an older version of the app.

`NoteDocument` holds the open note in memory and saves one second after the last change, when the note closes, and when the app goes to the background.

## Sync

Saccade doesn't talk to iCloud itself. It keeps the library in a folder you choose, and iCloud Drive moves the files.

- **Safe access.** `LibraryDisk` makes its reads and writes of note files through `NSFileCoordinator`. The app's own folder is the exception for reading: nothing else touches it, files are only replaced whole, and coordinating takes over a millisecond a file. Notes whose files have the same date and size as last time aren't read again. `LibraryPresenter` hears about outside changes, and the open note reloads any page it has no unsaved edits on.
- **Conflicts.** When iCloud reports two versions of a file, `Merge` combines them: strokes by creation date, items, highlights and shapes by id, and page lists by keeping every page. Because it is a union, something erased on one device can come back if the same page was edited on another while offline. That is deliberate: it never loses work.
- **Documents.** Merged block by block, by version instead of as a union, so deleted blocks stay deleted. If both devices changed the same block, both copies are kept. Forme's [design notes](https://github.com/JackWinterburn/Forme/blob/main/docs/design.md#merging) have the rules.
- **Folders.** The later change to a folder wins. A deleted folder leaves a marker behind, so a device that was offline can't bring it back. If two devices each move one folder into the other, both show at the top level. A note's folder is merged separately from its contents (`filedAt`), so writing on one device doesn't undo filing on another.
- **Links made in the graph.** The file is named after both notes, so two devices that make the same link end up with one. The later change wins, and a removed link leaves a marker behind, as a folder does.
- **Databases.** Each value has the date it was set, and the later one stands. Each item is a file of its own.
- **Changing folder.** `LibraryDisk.absorb` carries notes across when you start or stop syncing. It records which versions have already been folded in, so a side with nothing new gives way to the other, and only real divergence is merged.
- **Limits.** "Delete for good" removes a note from the current folder only. A copy left from before you started syncing comes back if you stop.

## Commands and shortcuts

`AppAction` lists everything the app can be told to do, with its name, symbol, shortcut, whether it's available now, and what it does. The menu bar, the ⌘K palette, the in-app menus and the list in Settings are all made from it, so a new command is added once.

- **Keys with ⌘ or ⌃** are in the main menu (`MenuBar`), which iPadOS shows when ⌘ is held. **Plain keys** such as `P` come from `CanvasController.keyCommands` instead. In the menu they would fire while typing.
- **A clash loses a whole menu.** If a menu contains a key that another one has, iPadOS leaves all of it out without a word. “Use Selection for Find” has ⌘E there, which did this to Forme's Format menu. `FormatMenu` takes that item out, and puts links on ⇧⌘K because ⌘K is the palette. It has Forme's other keys as they are, so change both together.
- **Availability.** Nothing is available while a sheet or popover is up, because a command would act behind it.
- **The keyboard.** The palette takes it from the note. `AppState.returnFocus` gives it back, before the command runs.

## Themes

`Preferences` holds the app's theme and the documents' theme. The app's is set on the window, so that sheets and menus follow it. The documents' is set on the document's own view. Notebooks and whiteboards store their paper in each page, so `Library.paperTheme` is only what new ones start with.

## Known limits

- Pages can't be made narrower than the window, so in a very wide window only part of a page fits. Narrow the window to see more.
- Hexagons are the hardest shape to recognise. A very rough one may come out as a pentagon or circle.
- A shape belongs to one page, so shapes on different pages can't be joined.
- A drawing in a document can't be zoomed on its own, as it scrolls with the text.
- A database on a page, whiteboard or PDF isn't possible, only in a document.
- AI apps can only get in while Saccade is open on that Mac.
- A table is merged as one block. If it's changed on two devices while offline, both copies are kept.
- Password-protected PDFs have to be unlocked before importing.
- Photos are limited to 10 MB each (`PhotoLimit.bytes`).
- A page that needs a script or a sign-in to say what it is makes a bookmark with only its address.
- Folders, and documents that are really folders, can't be attached unless they're compressed.
- Fills and words in shapes are always beneath the ink, so a shape can't cover handwriting.
- Adding or deleting a page from a menu clears the undo history, because ink undo steps refer to positions on the old layout.
