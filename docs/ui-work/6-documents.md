# 6 Documents

Pictures: Document_on_iPad, Documents, Menus. Forme's own look is package 2; this is what's around it.

- `TextNoteView` header: quiet back button with the folder's name, then right-aligned: saving or syncing (`KitBusy` with words for VoiceOver), Contents, Photo, More. Undo and redo stay where they are reachable today. Hide the navigation bar with `.kitHidesBar()`; find-in-document and the keyboard's own toolbar must keep working.
- More: `KitMenu` with `PageStyleMenu` as a `KitSubmenu` (`KitMenuChoice` for the font, toggles for small text and width), notes that link here, export submenu.
- `DocumentOutline`: card, rows at least 44, current heading `selected` and semibold, indent 14 a level; the floating one gets the floating shadow.
- Drawings in a document: the tool bar from package 4 comes along by itself; check its place above the keyboard, and `DrawingPaper` in a popover.
- `PhotoMenu`, `LinkFetcher` prompts, delete and error alerts: kit. Implement Forme's `BlockPrompts` with `.kitDialog`, once, for the open editor.
- Links to notes: the kind's icon and the title underlined in ink.
- `DrawingView` outline while active: `uiMark`.

Tests: `DocumentTests`, `SyncedTests`, `MediaTests`. Check by hand on iPhone and iPad: typing with the keyboard up, the slash menu near the bottom of the screen, adding a link through the dialog and the caret coming back to where it was. Screenshots as in package 2, with the header, More and the outline open.
