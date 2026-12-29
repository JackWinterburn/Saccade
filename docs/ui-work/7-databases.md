# 7 Databases

Pictures: Databases, Menus, Controls.

- `DatabaseScreen`: `KitHeader` (title renames on tap), then "View: Table" plain button with a chevron opening a menu of layouts, Filter and Sort buttons that say when they're on ("Filter: 2"), "+ Add" main button, "…" menu.
- Table: header row at least 44 in `description` medium inkThree, rows at least 54, hairlines between, no vertical lines, no zebra. The name column stays put while the rest scrolls, as today. Choices are `KitTag` with a dot of their colour: the dot carries the colour, the words are ink.
- List rows at least 52. Board: column name, count, "+"; cards radius 12 with a hairline; "Move to" as a `KitSubmenu` in a card's "…" and in its context menu, so dragging is never the only way. Calendar: today solid ink; items as tags; "3 more" opens a `KitMenu`.
- `FilterForm`, `FieldForm`, `ItemSheet`, `DatabasePicker`, `QuickAdd`, `ChoicePicker`, `DayPicker`: `KitSheet`/`KitForm`/`KitSection`/`KitField`/`KitColorDots`. The month grid stays Apple's `DatePicker(.graphical)`, tinted ink.
- Reordering and swipe-to-delete that come from `List` today must still be possible: if you replace the `List`, add Move up, Move down and Delete to the row's menu and keep dragging. Keeping a restyled `List` (plain, no separators, clear background) is fine.
- `DatabaseEmbed` (inside documents) sizes itself from its rows: check that heights still add up after rows grow.
- Alerts: `.kitDialog`.

Tests: `DatabaseTests` (includes the screens and printing), `AssistantTests`. Identifiers stay. Screenshots: the four layouts, an item, filter, a field's settings; iPad and iPhone; light and dark.
