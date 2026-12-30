# Saccade

Notes and PDFs for iPad, iPhone and Mac, with optional paced reading. One native app, one codebase.

<p>
  <img src="docs/images/library.png" width="32%" alt="The library: a sidebar, then coloured folders above a grid of notes">
  <img src="docs/images/page.png" width="32%" alt="Following along: a PDF page filling the screen, with a red marker on the current word">
  <img src="docs/images/reading.png" width="32%" alt="Word by word, paused: the current word in the middle, one letter red and underlined, and its sentence below">
</p>

- **Mark up PDFs.** Highlight, draw, type, add photos, and put blank note pages between PDF pages. The original file is never changed.
- **Read at your own pace, or be paced.** PDFs open as ordinary pages. If you want a pace to keep to, follow a red marker down the page, or see one word at a time at a fixed point.
- **Draw neat shapes.** Hold still at the end of a rough line, circle, box or arrow and it straightens itself out. Shapes snap together at their corners, and can be filled with colour and written in.
- **Write your own notes.** Ruled, grid, dotted or plain notebooks, and large whiteboards, on white or black paper. Pages fill the screen from edge to edge.
- **Type documents.** Headings, lists, to-dos, code and photos, in blocks you can drag around. Made for a keyboard, with room for handwriting too.
- **Keep track of things.** Databases show the same items as a table, a list, a board or a calendar, on their own or inside documents.
- **Make them yours.** Give a document an emoji and a cover, and add buttons that put in blocks you use often.
- **Connect them.** Link one note to another, and collect a PDF's highlights in a document that leads back to each page.
- **Point things out.** A laser pointer draws glowing lines that fade by themselves.
- **Keep them in folders.** Nest folders as deep as you like, colour them, and mix any kinds of note inside.
- **Use Apple Pencil.** Pressure, tilt and palm rejection come from Apple's PencilKit.
- **Let AI help, if you want.** AI apps on your Mac can search your notes, add to them and keep databases up to date. It's off until you turn it on.
- **Sync through your own iCloud Drive.** No account and no server.

**Status:** an early version, tested in the iOS simulator and on a Mac. Apple Pencil and iCloud sync between real devices [still need checking by hand](docs/development.md#check-by-hand).

## Put it on your devices

You need Xcode and an Apple ID. A paid developer account is optional.

1. Clone this repository and [Forme](https://github.com/JackWinterburn/Forme), its document editor, into the same folder. Open `Saccade.xcodeproj`.
2. Select the **Saccade** target, open **Signing & Capabilities** and choose your team. Add your Apple ID under Xcode's Settings > Accounts if no team is listed. If Xcode says the bundle identifier is taken, change it to anything unique.
3. Pick a destination in the toolbar and press Run:
   - **iPad or iPhone:** connect it by cable and turn on Developer Mode when asked (Settings > Privacy & Security).
   - **Mac:** choose **My Mac (Mac Catalyst)**.

With a free Apple ID, the iPad and iPhone copies stop opening after 7 days until you press Run again. Your notes are kept. A paid account extends that to a year.

Requires iOS or iPadOS 18, or macOS 15.

## Finding and doing things

Press ⌘K, or choose **More (…) > Commands**, and type a few letters. It finds notes, folders, databases and their items, and words inside documents and PDFs, and does nearly everything the buttons and menus do: make, open, rename, move, delete or export a note, change tool, go to a page, or change the theme. Type a name that isn't taken to make a document called that. The arrow keys and Return choose.

| Keys | |
| --- | --- |
| ⌘K | Search and commands |
| ⌘N ⌃⌘N ⇧⌘N ⌥⌘N | New notebook, document, whiteboard, folder |
| ⌘O | Import a file |
| ⌘1 to ⌘5 | All notes, Favourites, Unsorted, Recently deleted, Graph |
| ⇧⌘F ⇧⌘L | Search all notes, back to the library |
| ⇧⌘R ⇧⌘D ⇧⌘M ⇧⌘E | Rename, favourite, move, export as PDF |
| ⌃⌘S ⌘, ⌘/ | Sidebar, settings, all the shortcuts |

Shortcuts work on a Mac, and with a keyboard on iPad and iPhone. **Settings > Keyboard shortcuts** lists them all. On an iPad, hold ⌘ to see the ones you can use.

## Settings

**Settings** is at the bottom of the sidebar, in the library's **More (…)** menu, and on ⌘,.

- **Appearance:** light or dark for the app, for documents, and for new notebooks and whiteboards, each on its own. Also the size of text in documents.
- **New notes:** the font and width that new documents start with, and the paper and spacing of other new notes.
- **Drawing:** drawing with a finger, neat shapes, the eraser and the laser pointer.
- **Reading:** the reading mode, its speeds, and how words look.
- **AI apps**, on a Mac: whether they can use Saccade, what they may see, and what they've changed.
- **Keyboard shortcuts**, **Sync** and **About**.

## Folders

Folders hold notebooks, documents, whiteboards, PDFs and other folders. Make one from **+ > Folder** or the sidebar, and touch and hold it to rename, colour, move or delete it. Anything you haven't filed is under **Unsorted**.

To file a note, drag it onto a folder, here or in the sidebar, or touch and hold it and choose **Move to…**. To file several, choose **More (…) > Select notes**. New notes go in the folder you are looking at.

Deleting a folder asks whether to keep the notes inside.

## The sidebar

On an iPad or Mac, the library's sidebar stays beside a note while you work on it. The arrows next to **Favourites**, **Unsorted** and each folder show the notes inside, in order of name. Choose a note to open it in place of the one you have open, or choose a place to go back to the library there.

The arrow next to **Databases** folds the list of them away.

Drag notes and folders within the sidebar to move them. On an iPad, touch and hold one first, then drag before its menu opens.

- Drop something on a folder, or on a note inside it, to put it in that folder. Hold it over a closed folder to open it.
- Drop a note on **Unsorted** to take it out of its folder, or a folder on **Folders** or **New folder** to bring it to the top level.
- Drop a note on **Favourites** to add it, or anything on **Recently deleted** to delete it. A folder with something in it asks first. The note you have open can be moved but not deleted.

The button in the top corner, or ⌃⌘S, shows and hides it. It's there from the start in a wide window, and hidden in a narrower one until you ask for it. Under 700 points wide, and on iPhone, there's no room for it beside a note.

## The graph

**Graph**, in the sidebar or on ⌘5, shows every note and database as a light, with a line between any two that are linked. The more links it has, the larger the light. Choose one to make it and what it's linked to stand out, and see at the side what each link is: a link in the words, a collected highlight, a synced block, a database that's shown or a field of one. **More (…) > Show in graph** in a note goes straight to it.

- **Link two notes:** choose one, press **Link to a note**, then choose the other, or find it by name. Neither note's words change. The cross beside a link you made removes it. The rest go when you change what the note says.
- **Move things:** drag a light, and it stays where you put it. Drag the background or scroll to move around, and pinch to zoom. **More (…) > Tidy up** lays everything out afresh. All of it can be undone. Where things are is kept on each device.
- With a mouse or trackpad, lights tremble a little as the pointer goes by. **Reduce Motion** in the system's settings keeps them still.
- **Colours** show the kind of note, or its folder. Press one underneath to hide what has it. **Steps away** is how many links from the chosen note stand out.
- **List** has the same in words.

With a keyboard, the arrow keys go from light to light and Return opens the note. If **Differentiate Without Colour** is on in the system's settings, each kind has a shape of its own.

## Sync

On each device: **Settings > Sync > Choose a sync folder**, then pick **iCloud Drive**. The folder picker starts in Saccade's own folder, so go back to the list of locations first.

Notes are kept in a `Saccade` folder there. Each page is its own file, so editing different pages on two devices never conflicts. If two devices change the same page while offline, both sets of changes are kept.

Documents are combined block by block. If both devices changed the same paragraph, you get both versions, one after the other, to choose between.

Update Saccade on every device at the same time. A version from before the graph existed doesn't show the links you make in it, and leaves them alone. A version from before databases existed doesn't show them, and shows a placeholder where one is in a document. A version from before tables, drawings or toggles existed shows a placeholder for them in documents, and keeps them. A version from before documents existed doesn't show them. A version from before folders existed leaves the folder out when it saves a note, and the note goes back to Unsorted. A version from before shapes existed leaves them as plain ink, which looks the same but can no longer be reshaped. A version from before dark paper existed turns the paper white again when it saves the note, and white ink can't be seen on it. A version from before shapes could be filled drops their colours and words, and your line spacing, when it saves a page or note.

## Pages and paper

Pages are always at least as wide as the screen, with a thin line between them. To add a page at the end of a notebook, carry on writing past the last one.

**More (…) > Paper** changes how the pages of a notebook or whiteboard look.

**Dark paper** turns them black, and black ink and text white so that you can still read them. Ink that is too dark to see on black is made brighter. PDF pages always keep their own colours, but note pages added to a PDF can be dark.

You can also choose ruled, grid, dotted or plain, and how far apart the lines, boxes or dots are: from 4 to 20 mm, measured on an A4 page. It changes every note page in that notebook, and moves the pattern but not your writing.

Press **Use for new notebooks** to start new ones with the same paper, or choose in **Settings > New notes** and **Settings > Appearance**. Notes you already have never change by themselves.

Notes open where you left them on that device. PDFs open where you last were on any device.

The red line under a PDF in the library shows how far through it you are. It goes by the page you were last on, however you were reading.

## Documents

Choose **+ > Document**, or press ⌃⌘N. Each paragraph, heading or list item is a block.

- **Add a block:** press `/` and choose, or type what you want in Markdown: `# ` for a heading, `- ` for a list, `[] ` for a to-do, `> ` for a quote, `>> ` for a toggle list.
- **Style words:** use the bar at the bottom, or type `**bold**`, `*italic*` or `` `code` ``.
- **Colour words or blocks:** the palette button in the same bar colours the words you've selected, or what's behind them. For a whole block, type `/red` or `/blue background`, or use its menu.
- **Move a block:** drag the dots beside it. Anything indented beneath it comes too.
- **Change or delete a block:** tap or click the dots. You can also copy a link to the block there, or move it to another document with everything indented beneath it.
- **Change a callout:** tap its icon to choose another, or an emoji, and a colour.
- **Export:** **More (…)**, as a PDF or Markdown. With photos, drawings or files, Markdown comes as a zip.

Text pasted from a website, Notion or Markdown keeps its formatting. Search in the library looks inside documents, PDFs and typed text on pages, but not inside scanned PDFs or handwriting.

**Drawings.** Press the squiggle button at the top, or type `/drawing`. An Apple Pencil draws in the box straight away. With a finger or mouse, tap the box first, so that you can still scroll past it. It grows as you near the bottom, and the grip there changes its height. Press **Done** to go back to typing. The tools are the same as in a notebook or whiteboard: every pen, neat shapes, the lasso, text boxes, the laser pointer and photos. **More (…) → Paper** gives a drawing lines, a grid or dots.

**Tables.** Type `/table`. Tab and Return move on, and add a row at the end. The table button in the bar at the bottom adds, moves and deletes rows and columns, colours cells, merges them, and adds header rows and columns. Drag a column's edge to change its width, and double-click it to go back. To select several cells, drag across them with a mouse, use Shift with a click or an arrow, or choose **Select cells** and drag the corner.

**Equations.** Type `$$` on an empty line, or `/equation`, then write LaTeX such as `\frac{a}{b}` and press Return. For one among the words, type `$x^2$`, or select the words and press ⌥⌘E. Tap an equation to change it. Prices such as $5 stay as they are.

**Photos.** Tap or click a photo, then drag either side to resize it, or press **…** to align it, add a caption, describe it for VoiceOver, replace it or see it full screen. Esc closes the full-screen view.

**Web bookmarks.** Type `/bookmark` and give an address, or paste one on an empty line and press **Show as bookmark**. The page is looked up then, and again only if you choose **Refresh**. What it said is kept in the document, so it shows offline and on your other devices. The website sees an ordinary request from your connection, with nothing about you or the document.

**Files.** Type `/file`, `/pdf`, `/audio` or `/video`, or drag files in. Tap one to open it, and press **…** to share it or save a copy, or to show a PDF's pages or a player in the document. Files are copied into the document and sync with it, however large. Saccade asks first about any over 250 MB, because of the room they take on every device.

**Page style.** **More (…) > Page style** has the font, small text and full width, for this document only. The number of words is at the bottom of the same menu, or of the words selected.

**Tabs.** Type `/tabs`. Each tab holds blocks of its own, with one tab on show at a time. Press **+** to add one, and press the open tab, or hold any of them, to rename, move or delete it. Drop a block on a tab to put it there. ⌃Tab goes to the next one. Which tab is open is remembered on that device only, and exports have all of them, one after another.

**Synced blocks.** The same blocks in several places, in one document or many: change one and they all change. Type `/synced`, or choose **Turn into synced block** beside a block. Then copy it from its menu and paste it wherever else it should be. The menu also lists the other documents it's in. **Unsync here** makes ordinary blocks of one place and leaves the rest.

**Code.** Type three backticks, and the language if you like, then Return. The buttons in the corner change the language and copy the code.

**Dates and emoji.** Type `@` and a date, such as `@friday` or `@3 March`, and choose it from the list. Tap a date to change it. For an emoji, type `:` and the start of its name.

**Folding.** The arrow beside a heading hides everything under it, and the triangle beside a toggle hides what's indented beneath it. The **Outline** button at the top lists the headings, to go to one or to fold everything. What you fold stays folded on that device only.

**Links between notes.** Type `[[` and choose a note, or make a new one. The note it leads to has **Linked from** in its **More (…)** menu, to go back. Links keep working when a note is renamed or moved.

**From a PDF.** Press **Pages and highlights**, then **Highlights**, then **Add to a document**. Each highlight becomes a quote with your note beneath it, and a link back to its page. Do it again later and only new highlights are added.

**Markdown and text files.** **+ > Import a file** makes a document from one. Pictures stored beside the file aren't brought in; their descriptions are left in their place.

| Keys | |
| --- | --- |
| ⌘B ⌘I ⌘U | Bold, italic, underline |
| ⇧⌘X ⇧⌘H ⌘E ⇧⌘K | Strikethrough, highlight, code, link |
| ⇧⌘C | Last colour used |
| ⌥⌘E | Equation in the line |
| ⌥⌘0 to ⌥⌘9 | Text, headings 1 to 3, to-do, bullets, numbers, quote, code, callout |
| Tab ⇧Tab | Indent, outdent |
| ⌥⌘↑ ⌥⌘↓ | Move the block |
| ⌘D ⌘↩ | Duplicate, mark as done |
| ⌥⌘T | Fold or unfold the section or toggle |
| ⇧⌘O | Outline |
| Esc | Select the block |

These work with a keyboard on iPad too, and are in the **Format** menu on a Mac.

## Databases

A database is a set of items to keep track of, such as coursework, books or jobs. It isn't a note: it has its own place in the sidebar, under **Databases**. Choose **New database** there, or type `/database` in a document.

**Ways of showing it.** The four buttons at the top switch between a table, a list, a board and a calendar. The items are the same in each.

**Adding.** Type a line and press Return. `Lab report fri #physics` makes an item called *Lab report*, due on Friday and tagged *physics*. What it understood shows underneath before you add it; tap one of those to leave it as plain words. On a board or calendar, add straight into a column or a day.

**Changing.** Tap any value to change it. Drag a card to another column, an item to another day, or a row to another place. Touch and hold first on iPad and iPhone. Tap an item's name, or the arrows beside it in a table, to see everything about it. Each item can also have a page to write on, which is an ordinary document.

**Fields.** A new database has a name, status, date and tags. Press **+** at the end of a table, or **More (…) > Fields…**, to add text, numbers, choices, dates, tick boxes, web links and links to notes.

**Filter and sort** with the button beside the ways of showing it. An item added while something is filtered gets what it needs to show there.

**In documents.** One database can be in as many documents as you like. A change in one place shows in all of them, but each keeps its own way of showing it. Taking it out of a document doesn't delete it. Exports show it as a table.

Deleted items and databases go to **Recently deleted**.

## AI apps and Shortcuts

**On a Mac**, turn on **Settings > AI apps**. Copy the command for Claude Code, or the settings for any other app that connects to MCP servers over HTTP. The app can then search and read your notes, write documents, and add to or change databases. Saccade has to be open.

- Choose which folders it can see, and whether it can make changes or use databases.
- Only apps with your key get in, and only from that Mac. What an app reads is sent to whichever AI it uses.
- Whatever it changes shows a bar with **Keep** and **Undo**, and is listed in the settings. It can't delete anything for good.

**In Shortcuts and with Siri**, on any device: Add to Database, New Document, Add to Document and Search Saccade.

## Reading modes

The round button beside the tools chooses how you read a PDF:

| Mode | What it does |
| --- | --- |
| **Normal** | Nothing. It is an ordinary PDF, and this is how every PDF opens until you choose otherwise. |
| **Word by word** | Shows one word at a time at a fixed point, so your eyes stay still |
| **Follow along** | Moves a red marker from word to word on the page, and scrolls for you |

Choosing a mode starts it and makes it your current one. After that, tap the button to start, or hold it to change mode. Each mode remembers its own speed.

To start at a particular word, double-tap it, or select it and press **Read from here**. Reading stops with a red mark on the last word, and starts again from the beginning of that sentence.

| To | Word by word | Follow along |
| --- | --- | --- |
| Pause or carry on | Tap anywhere | Tap the page to pause, then the play button to carry on |
| Move to another word | Go back to the page first | While paused, tap the word |
| Stop | Swipe, or **Back to page** | **✕** |

Pausing word by word shows the whole sentence around the current word. Scrolling pauses following along.

Scanned PDFs are read with on-device text recognition.

| Key | While reading |
| --- | --- |
| Space | Pause, or carry on. On the page, starts the current mode. |
| Esc | Stop |
| ← → | Previous or next sentence |
| ↑ ↓ | Speed |
| H | Highlight this sentence |
| N | Add a note |

| Key | On the page |
| --- | --- |
| V P M E L T K | Select, pen, highlighter, eraser, lasso, text, laser pointer |
| ⌘+ ⌘- ⌘0 | Zoom in, out, back to the start |
| ⌥⌘↩ | Add a page after this one |
| ⇧⌘P | Pages and highlights |
| ⌘Z ⇧⌘Z | Undo, redo |

## Gestures

On iPad and iPhone, tap the page with two fingers to undo and three to redo. It works as soon as you stop writing, even with your hand still resting on the page. Pinch to zoom.

## Lasso

Draw a loop round handwriting or drawings to pick them up. A stroke is picked if at least half of it is inside the loop.

- **Move** by dragging.
- **Turn** with the round handle above the selection. It settles on every eighth of a turn.
- **Two fingers** on the selection turn it, resize it and move it all at once. Pinching anywhere else still zooms the page. On a Mac trackpad, pinch and rotate over the selection.
- **Tap** it for Cut, Copy, Delete and Duplicate. With ink copied, tap empty paper with the lasso to paste it there.

Shapes keep their fills and words when turned or resized. Resizing makes lines thicker or thinner with the rest of the ink. Typed text boxes and photos aren't picked up.

| Key | With ink selected |
| --- | --- |
| ⌫ | Delete |
| ⌘X ⌘C ⌘V | Cut, copy, paste |
| ⌘D | Duplicate |
| Esc | Put it down |

## Shapes

Draw a shape with the pen or highlighter and keep still for half a second before lifting. It becomes a neat line, curve, arrow, circle, oval, triangle, square, rectangle, other four-sided shape, pentagon, hexagon or star. Keep holding and move to change its size, or turn it.

**Arrows:** draw the line and its head in one go, or draw a V on the end of a line and hold.

**Joining.** When a new shape comes near the corner, end, side middle or centre of another, it snaps on and the two are joined. Joined shapes are selected and moved as one.

**Changing a shape.** With the lasso, tap on or inside it. Then:

- Drag it to move it, or drag a dot to reshape it. Anything attached follows.
- **Separate** takes joined shapes apart. **Join** puts touching ones back together.
- **Duplicate** and **Delete** are beside them.

**Colour.** The round button in the same bar fills a shape, and changes the colour and thickness of its outline. When shapes are joined, choose between **This shape** and **All**.

**Words.** Press the button with an **A** in a box, or tap inside a closed shape with the text tool, and type. Words stay centred, wrap to fit, and shrink if there are too many. Rub out part of the outline and the fill goes, but the words stay as an ordinary text box.

If a shape snaps when you meant to write, undo it. To turn the feature off, tap the pen again and switch off **Hold to neaten shapes**.

## Eraser

A ring shows exactly what the eraser will remove, whether you use a Pencil, a finger or a mouse. Set its size by tapping the eraser again. The size is measured on screen, so zoom in for finer work.

Double-tap or squeeze the Pencil to borrow the eraser. It changes back to your last tool as soon as you lift off after erasing something. To keep the eraser, choose it on screen.

## Apple Pencil

Fingers draw until a Pencil first touches the page. From then on only the Pencil draws, and fingers scroll and zoom. Change this with **Draw with finger** in the pen settings.

## Laser pointer

Draw with it to point something out. Lines stay while you keep going, then fade after 1, 2 or 4 seconds. Nothing is added to the note. Tap the tool again for its colour and timing.

## Photos

Photos can be up to 10 MB each. The limit is `PhotoLimit.bytes` in `Saccade/Model/Library.swift`.

## Code

| Folder | Holds |
| --- | --- |
| `Saccade/App` | Start-up, what's open, preferences, colours |
| `Saccade/Commands` | Every command and its shortcut, the menu bar, the ⌘K palette |
| `Saccade/Settings` | The settings screen |
| `Saccade/Model` | Notes, storage, sync and merging |
| `Saccade/Documents` | Typed documents, built on [Forme](https://github.com/JackWinterburn/Forme) |
| `Saccade/Databases` | Databases, their four views, and showing them in documents |
| `Saccade/Assistant` | AI apps, Shortcuts and Siri |
| `Saccade/Editor` | Canvas, pages, tools, PDF export |
| `Saccade/Shapes` | Recognising, snapping and editing shapes |
| `Saccade/Reader` | Word extraction, pacing, the reading modes |
| `Saccade/Library` | Library screen, folders, deleted notes |

- [Architecture](docs/architecture.md): how the canvas, reader, storage and sync work, and why
- [Databases and AI access](docs/databases.md): what is stored, and how other apps get in
- [Development](docs/development.md): building, testing and what to check by hand
