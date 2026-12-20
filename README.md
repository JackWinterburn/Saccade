# Saccade

Notes, PDF annotation and speed reading for iPad, iPhone and Mac. One native app, one codebase.

<p>
  <img src="docs/images/page.png" width="49%" alt="A PDF page with a highlight, a typed note and a red mark on the word where reading stopped">
  <img src="docs/images/reading.png" width="49%" alt="Speed reading: a single word at a fixed point with one letter in red, and controls for pace, highlights and notes">
</p>

- **Read without moving your eyes.** Words from a PDF appear one at a time at a fixed point. Stop at any word and you are back on the page, exactly there.
- **Mark up PDFs.** Highlight, draw, type, add photos, and put blank note pages between PDF pages. The original file is never changed.
- **Write your own notes.** Ruled, grid, dotted or plain notebooks, and large whiteboards.
- **Use Apple Pencil.** Pressure, tilt and palm rejection come from Apple's PencilKit.
- **Sync through your own iCloud Drive.** No account and no server.

**Status:** an early version, tested in the iOS simulator and on a Mac. Apple Pencil and iCloud sync between real devices [still need checking by hand](docs/development.md#check-by-hand).

## Put it on your devices

You need Xcode and an Apple ID. A paid developer account is optional.

1. Clone this repository and open `Saccade.xcodeproj`.
2. Select the **Saccade** target, open **Signing & Capabilities** and choose your team. Add your Apple ID under Xcode's Settings > Accounts if no team is listed. If Xcode says the bundle identifier is taken, change it to anything unique.
3. Pick a destination in the toolbar and press Run:
   - **iPad or iPhone:** connect it by cable and turn on Developer Mode when asked (Settings > Privacy & Security).
   - **Mac:** choose **My Mac (Mac Catalyst)**.

With a free Apple ID, the iPad and iPhone copies stop opening after 7 days until you press Run again. Your notes are kept. A paid account extends that to a year.

Requires iOS or iPadOS 18, or macOS 15.

## Sync

On each device: **More (…) > Sync between devices > Choose a sync folder**, then pick **iCloud Drive**. The folder picker starts in Saccade's own folder, so go back to the list of locations first.

Notes are kept in a `Saccade` folder there. Each page is its own file, so editing different pages on two devices never conflicts. If two devices change the same page while offline, both sets of changes are kept.

## Speed reading

Open a PDF and press **Speed read** (Space on a Mac). To start at a particular word, tap it first and the button becomes **Read from here**. Stop at any moment and the page comes back with that word marked. Highlight, draw or write, then press **Resume reading** to carry on from the start of that sentence.

Scanned PDFs are read with on-device text recognition.

| Mac key | While reading |
| --- | --- |
| Space | Stop, or start |
| ← → | Previous or next sentence |
| ↑ ↓ | Speed |
| H | Highlight this sentence |
| N | Add a note |

| Mac key | On the page |
| --- | --- |
| V P M E L T | Select, pen, highlighter, eraser, lasso, text |
| ⌘+ ⌘- | Zoom |
| ⌘Z ⇧⌘Z | Undo, redo |

## Apple Pencil

Fingers draw until a Pencil first touches the page. From then on only the Pencil draws, and fingers scroll and zoom. Change this with **Draw with finger** in the pen settings.

## Photos

Photos can be up to 10 MB each. The limit is `PhotoLimit.bytes` in `Saccade/Model/Library.swift`.

## Code

| Folder | Holds |
| --- | --- |
| `Saccade/App` | Start-up, menus, colours |
| `Saccade/Model` | Notes, storage, sync and merging |
| `Saccade/Editor` | Canvas, pages, tools, PDF export |
| `Saccade/Reader` | Word extraction, pacing, the reading view |
| `Saccade/Library` | Library screen, deleted notes, sync settings |

- [Architecture](docs/architecture.md): how the canvas, reader, storage and sync work, and why
- [Development](docs/development.md): building, testing and what to check by hand
