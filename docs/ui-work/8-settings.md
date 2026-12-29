# 8 Settings, palette and commands

Pictures: Controls, Search, Messages.

- `SettingsView`: `KitSheet` "Settings". Wide: the list of tabs at the left 230 wide, rows at least 44, current one `selected` and semibold, hairline, pane at the right. Narrow: rows with chevrons leading to panes with a back button (keep the `NavigationStack` and its path; hide its bar).
- Panes: `KitForm`/`KitSection`. A `Picker` with three short options becomes `KitSegments`, more becomes `KitChoice`. Every slider shows its value. Footers keep their words.
- New switches: Appearance "Names on tools" (`toolNames`, default off: "Shows each tool's name under its icon"). Reading: "Show the letter with", "Show the sentence" (`letterMark`, `showsSentence`), matching the reader's "Aa".
- Shortcuts: rows with `KeyCaps` (card, 1 pt edge, radius 8, at least 28 tall, `label`). Recording a shortcut and clashes work as now, problems in words in `red` with an icon.
- `AssistantSettings`: same parts; the key in `kitMono`; alerts to `.kitDialog`.
- **Palette**: card 620 wide, radius 18, floating; field 68 tall at 20 pt with a search icon; rows at least 52 radius 12 with icon, title, detail, shortcut; section headings `label`; the chosen row `selected`; matched letters semibold. With nothing found: "Make a document called …" as the first row. Identifier `paletteField` stays; arrows, Return, Esc as now.
- `ActionButton`: `Label(kit:)`, and give `KitMenu` its shortcut. Menu bar titles and shortcuts don't change.

Tests: `CommandTests`, `AssistantTests`. Screenshots: each pane wide and one narrow, palette empty, with results and with none; light and dark; Mac too.
