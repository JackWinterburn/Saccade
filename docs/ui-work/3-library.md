# 3 Library, sidebar and the app's frame

Pictures: Library_on_iPad (and dark), Library_on_iPhone, Sidebar, Notes_and_folders, Menus, Messages.

Keep `NavigationSplitView` and `NavigationStack`: they carry the show/hide of the sidebar, swipe-back and the note opening over them. Hide their bars with `.kitHidesBar()` and draw `KitHeader` in the content. `BarStyle` keeps its jobs (VoiceOver hiding, Mac title); drop only what the hidden bar makes pointless.

- **Sidebar**: keep `List` (dropping relies on its collection view, see `SidebarDrop.swift`) but none of its look: `.listStyle(.plain)`, no separators, `scrollContentBackground(.hidden)`, paper, zero insets, 10 side padding, ideal width 250. Rows at least 44, radius 10, icon 19 in ink (folders: `folder.fill` in their colour), name `body`, count `description` inkThree. Current row `selected` fill and semibold. A row under a drag: 2 pt ink outline and `selected`. Chevron at the **left**, 20 wide drawing in a 44 target, indent 14 a level; rows without one keep the space so names line up. "Folders", "Databases" headings `label` inkThree. "New folder", "New database" as quiet rows. "Recently deleted" and Settings at the end. Hairline on the right edge everywhere (replaces `SidebarEdge`). A `sidebar.left` icon button shows and hides it, on the header of whichever side is visible.
- **A place** (`PlaceView`): header with title, `KitSearchField` 240 wide (iPad and Mac), a "…" menu (what `more` has now, using `KitMenuChoice` for Show and Sort), and "+ New" main button opening the New menu. ⌘F focuses the field, Esc clears it. This replaces `.searchable` and the Mac `SearchField`. When the window is narrow the field moves to its own line.
- **Folders**: chips at least 56 tall, card, hairline, radius 12: `folder.fill` 22 in its colour, name, count. Grid `adaptive(minimum: 240)`, two columns on iPhone (then the count goes under the name). A quiet "+ New folder" after them. Dragging, dropping, context menus as now, plus a "…" button that shows on hover or focus on iPad and Mac.
- **Notes**: page picture in 152 × 190 proportion, radius 8, paper shadow, title `body` medium (2 lines at most), detail "Notebook, today", "PDF, 42% read" and a red 4 pt line along the picture's foot for how far a PDF has been read. Grid `adaptive(minimum: 152, maximum: 190)`, two columns on iPhone. A "…" button under the picture at the right of the title opens `NoteMenu` in a `KitMenu`; the context menu stays. Chosen while selecting: `selected` pad, 2 pt ink ring, tick in the corner. The zoom into a note and the shrink on delete stay.
- **Grid or list**: `KitMenuChoice` "View: Pictures / List" in "…", kept in `UserDefaults` as `libraryView`. List rows at least 52: icon, title, folder, date, star button.
- **Choosing several**: header says "3 selected" with Done; a floating bar at the bottom with Move and Delete.
- **iPhone**: a tab bar at the bottom (card, hairline on top, 4 tabs at least 50 tall, icon 23 over a `detail` name, current = ink and semibold): **Notes** (`browser.column = .detail`, `.all`), **Browse** (`.sidebar`), **Search** (`.all`, focuses the field), **Settings**. Shown only when compact and no note is open; content gets a bottom inset. The sidebar's own "All notes" and Settings rows stay.
- **Deleted**, **Welcome**, empty places: `KitEmpty`, one main button. "Delete for good" is the red delete dialog.
- `FolderEditor`, `MoveSheet`, `NotePicker`: `KitSheet` with `KitField`, `KitColorDots`, rows at least 52.
- All `.alert`s in `LibraryView`, `PlaceView`, `SaccadeApp`: `.kitDialog`. "Something went wrong" ones keep their words.
- Note context menus get kit icons.

Check by hand: drag a note onto a sidebar folder, onto a closed folder that opens under it, and onto a chip; drag a folder into a folder; swipe back from a folder on iPhone; show and hide the sidebar beside an open note; rename from the menu (the dialog must open after the menu closes).

Tests: `FolderTests`, `StorageTests`, `CommandTests`. Screenshots: All notes, a folder, Browse on iPhone, selecting, empty; light and dark; iPad, iPhone, Mac.
