# 4 Editor, tool bar and shapes

Pictures: Tool_bar (and dark), Menus, Messages.

- **Tool bar** (`ToolPalette`): one floating card, radius 17, padding 5, 44 pt buttons with 2 between. The tool in hand is solid ink and, on regular width, shows its name beside its icon. Order: Select (or Move around), Pen, Highlighter, Eraser, Lasso, Text, Laser. On compact width: Select, Pen, Highlighter, Eraser, Lasso and a More menu holding Text and Laser (More is shown solid, with the tool's own icon, while one of those is in hand); no names. The small line of colour under the pen and highlighter goes.
- **Settings of the tool**: not a popover any more. A second floating bar sits 8 above the tool bar whenever Pen, Highlighter, Eraser or Laser is in hand: colour dots (24 dot in a 44 target, chosen = 2 pt ink ring and a tick), a hairline divider, "Width" `KitSlider` 140 wide with "5 pt", then a "…" button opening a popover with the rest (pen style, whole strokes or part, laser time, Hold to neaten shapes, Draw with finger, with today's explanations). On iPhone it is the full width and wraps to two lines at most. Tapping the tool in hand hides or shows this bar, and that choice is kept (`toolSettingsHidden`). `onSettings` must still be called around the popover: a Mac loses the drawing's focus otherwise.
- **Names on tools**: `toolNames` in `UserDefaults` (package 8 adds the switch, "Names on tools"). On: each tool is 76 × 60, icon over its name in `detail`, wrapping onto a second row if it must.
- **While drawing** both bars fade to 25% within 150 ms and come back 400 ms after the stroke ends. Drive it from `canvasViewDidBeginUsingTool`/`DidEndUsingTool` in `CanvasController`, through `EditorModel`. They never stop taking taps. With Reduce Motion or VoiceOver on they don't fade.
- **Pen colours**: keep `InkColor.black` and `white` as they are (ink colours convert between them); change red to C92A1D and orange to B25E00. Colours already chosen or drawn don't change.
- **Top bar**: no capsule groups. Left: quiet back button (`chevron.left`), then the title as a button to rename. Right: Undo, Redo, Photo, Pages, More as `KitIconButton`s, on one floating card, because they lie over the page.
- `SelectionBar`, `MarkBar`, `ItemBar`, `ShapeBar`: floating card, 44 pt buttons, `Swatch` with the ring and tick, words for "Add note" and "Done" (Done = main button).
- `PhotoMenu`, More: `KitMenu`. `PaperSettings`: `KitForm` parts in a popover. `PagesSheet`, `MarkNoteEditor`: `KitSheet`; page pictures radius 8 with paper shadow, current page 2 pt ink ring.
- `model.notice`: `KitNotice`. Alerts: `.kitDialog`. Rename: the title's field gets the field look.
- `ShapeBar`'s custom colour stays Apple's `ColorPicker`, with a kit button face. Handles, lasso, selection and halo colours use `Theme.uiMark`.
- Surround of the canvas: paper. Pages themselves don't change.

Tests: `PaperTests`, `EditingTests`, `LassoTests`, `ShapeTests`. Accessibility identifiers `canvas`, `shapeStyle`, `paperSpacing`, `drawing` stay. Screenshots: notebook with the pen, highlighter and eraser in hand; a lasso selection; pages sheet; iPhone; dark.
