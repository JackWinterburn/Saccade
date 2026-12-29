# 10 Compile and correct

Packages 2 to 8 were written without a compiler. This makes them build, pass and look right. Baseline: 216 of 218 passed on main; `escClosesAPhotoSeenFullScreen` fails there too, and `playsAtRoughlyTheRightSpeed` depends on how busy the Mac is.

**First** one agent gets everything compiling (iPad, then Mac Catalyst, then Forme's own tests), without changing what the code does. Then the tests. Then one agent per row, one at a time (disk), each with its package file, its pictures and this list.

Decided, so build these:

- `KitSlider` gets `inline: Bool = false`: title, track and value on one line. The tool settings bar uses it, 140 wide track, so the bar is one line of 44.
- `KitDialog`: a second roleless button is `plain`, not `main` (first roleless = main). A `TextField` with its own prompt is named after it.
- `KitHeader` title may shrink to 0.8 before it wraps.
- `CanvasController.baseInsets`: room at the bottom for the tool bar, and for the settings bar when it shows.
- The fade while drawing works for drawings in documents as well.
- Palette field: add `KitText.field` (20/28, regular).
- `SentenceLayout` stays, since tests cover it; correct the architecture doc.
- Not doing: kind icons on links inside a document's text.

| Look at | Check on screen, in light and dark, iPad and iPhone |
| --- | --- |
| Library | drag to folders and chips, folder opening under a drag, swipe back, tab bar with keyboard and large text, search from Browse, "…" button beside a title, empty and welcome screens, sidebar beside an open note, zoom into and out of a note |
| Editor | settings bar one line on iPad and at most two on iPhone, fade comes back, popover from "…", photo and text box in hand, lasso, pages sheet, title renaming |
| Reader | letter stays put, underline in both typefaces and with a shrunk long word, "Aa" popover stays open while playing, iPhone on its side, largest text |
| Documents | typing, slash menu near the bottom, link dialog and the caret after, tables, tabs, callouts, code, format bar, find, contents, synced block, PDF export pages |
| Databases | the four layouts, heights inside a document, card "…", filter popover on iPhone SE, calendar with a busy week |
| Settings | every pane, back button and swipe on iPhone, palette with and without results, shortcuts at the end of menu rows |
