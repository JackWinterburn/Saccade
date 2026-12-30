# Development

## Requirements

- Xcode 27 or later. The project was built with Xcode 27.3.
- iOS or iPadOS 18, or macOS 15.

- [Forme](https://github.com/JackWinterburn/Forme), the block editor, cloned beside this repository so that `Forme` and `Saccade` are in the same folder. Xcode finds it at `../Forme`, and changes made there show up here straight away.

There is nothing else to install.

## Build and test

In Xcode, ⌘R runs the app and ⌘U runs the tests. From the command line:

```bash
xcodebuild -project Saccade.xcodeproj -scheme Saccade -derivedDataPath build \
  -destination 'platform=iOS Simulator,name=iPhone 16' test
```

Use any simulator you have; `xcrun simctl list devices available` lists them. For the Mac, signed to run on this machine only:

```bash
xcodebuild -project Saccade.xcodeproj -scheme Saccade -derivedDataPath build \
  -destination 'platform=macOS,variant=Mac Catalyst' CODE_SIGN_IDENTITY=- build
```

The app is then in `build/Build/Products/Debug-maccatalyst`.

## Project layout

Xcode picks up files from the folders automatically, so adding a Swift file to `Saccade/` or `SaccadeTests/` is enough. `Config/` holds the Info.plist and the Mac sandbox entitlements.

`DEVELOPMENT_TEAM` is deliberately not set. If you choose a team in Xcode, it is written to `project.pbxproj`; leave that change out of commits.

## Tests

| File | Covers |
| --- | --- |
| `KitTests.swift` | The kit's parts: fonts and drawings are there, controls, menus, dialogs and fields behave, colours have enough contrast |
| `ReaderTests.swift` | Word order and positions, columns, rotated and scanned pages, hyphenation, pacing, resuming |
| `FolderTests.swift` | Folder trees, moving, deleting, merging; the paused sentence; the borrowed eraser |
| `ShapeTests.swift` | Recognising rough shapes, leaving handwriting alone, snapping, reshaping, joining, cutting with the eraser, ink undo |
| `PaperTests.swift` | Page layout, adding a page at the end, dark paper and ink colours, export, reading-mode speeds |
| `EditingTests.swift` | Finger taps beside a resting hand, spacing defaults, PDF progress, shape fills, words and thickness |
| `LassoTests.swift` | What the lasso picks up, turning and resizing ink and shapes, snapping, the selection box, the clipboard |
| `DocumentTests.swift` | Saving and reopening documents, search, merging two devices, changing sync folder, drawings, links between notes, collecting highlights, importing Markdown, export. The editor's own tests are in Forme. |
| `SyncedTests.swift` | Synced blocks: changes in every document that shows one, their pictures and drawings, moving, two devices, files that are missing or broken |
| `MediaTests.swift` | Fetching pages for bookmarks, without a network; adding, moving, pasting, syncing and exporting files |
| `CommandTests.swift` | Shortcuts that clash, with each other or the system; which commands are available; what the palette finds and in what order; preferences |
| `DatabaseTests.swift` | Fields and values, reading a typed line, filters and order, merging two devices, undo, databases in documents, their screens, printing |
| `GraphTests.swift` | What counts as a link, links made by hand and merging them, where notes go, choosing, dragging, zooming and undoing in the graph |
| `AssistantTests.swift` | What AI apps can see and change, undoing it, the server and its key, searching PDFs |
| `StorageTests.swift` | Saving, undo, merging, changing sync folder, live updates, photo limit, import and export |

The PDFs in `SaccadeTests/Fixtures` were generated for this project.

## The kit

`KitGallery` (`Saccade/Kit/KitGallery.swift`) shows every part on one screen, for looking at in light, dark and large text. In a debug build, launch the app with `-kitGallery YES`.

## Check by hand

The simulator can't cover these. Try them on real devices after changing the canvas, tools or storage:

- [ ] Pressure and tilt with Apple Pencil
- [ ] Resting a palm on the page while writing
- [ ] Pencil double-tap and squeeze, and the eraser changing back after one use
- [ ] Holding to neaten a shape with a Pencil, with a palm resting on the page, and with a mouse on the Mac
- [ ] Handwriting for a page or two without a letter turning into a shape
- [ ] The eraser ring with a Pencil, and with a mouse on the Mac
- [ ] Two-finger tap to undo and three-finger tap to redo, the moment you stop writing, with and without a palm resting on the page
- [ ] The laser pointer with a Pencil
- [ ] The lasso with a Pencil and a palm resting on the page; turning and resizing with two fingers
- [ ] Pinching and rotating a lasso selection with a Mac trackpad
- [ ] Writing past the last page with a Pencil, with a palm resting on the page
- [ ] Following along through a real book or paper, including one with columns
- [ ] Typing a document quickly on the on-screen keyboard, with autocorrect on, without losing words
- [ ] Typing a document with an iPad keyboard, and dictating
- [ ] Shortcuts and the ⌘K palette with an iPad keyboard, in the library, a document, a notebook and while reading
- [ ] Dragging a block by its dots with a pointer on the Mac, and clicking them for the menu
- [ ] Drawing in a document with a Pencil, then typing, then scrolling past the drawing with a finger
- [ ] Writing by hand into a document's text (Scribble) near a drawing or a table
- [ ] The graph with a real library: dragging and pinching with fingers, a Mac trackpad and a mouse; VoiceOver from note to note
- [ ] The same document changed on two devices while offline
- [ ] The same note open on two devices through iCloud Drive
- [ ] Choosing a sync folder on the Mac
- [ ] Making a bookmark of a real page, on the Mac as well
- [ ] Dragging a file in from Finder and from Files, and pasting one
- [ ] Playing audio and video, filling the screen with it, and closing the document meanwhile
- [ ] A file added on one device, opened on another through iCloud Drive before and after it has arrived
- [ ] Adding a video from Photos that's only in iCloud
- [ ] Saving an exported PDF on the Mac
- [ ] Adding several items to a database in a row, typed quickly with autocorrect on. The simulator types too fast for its own autocorrect, which drops words, in Reminders too.
- [ ] Dragging cards, rows and calendar items on the Mac
- [ ] The same database changed on two devices while offline
- [ ] Adding to a database with Siri and in Shortcuts
- [ ] Connecting an AI app from **Settings > AI apps** on the Mac, asking it to change a note that's open, and undoing that

The simulator can send two-finger taps, but not three-finger taps, Pencil input or a palm.

## Regenerating assets

`swift Tools/make-assets.swift`, run from the project folder, rebuilds the bundled guide, *Reading with Saccade*.

The app icon is `Saccade/Resources/AppIcon.icon`, which opens in Icon Composer. Its frog is the one in `design/saccade-app-icon.svg` without the background, so the system can shape and tint the icon itself.
