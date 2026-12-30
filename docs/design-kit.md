# Design kit

Saccade draws its own interface instead of using Apple's controls. This page is the reference: use these parts, and add to `Saccade/Kit` rather than styling something in place. Pictures of the approved design are in `design/kit`.

Four rules settle most questions:

1. **Simple and accessible beats interesting.** Plain words, few elements, nothing decorative.
2. **Chosen means solid ink.** The current tool, a switch that's on, the main button. Never colour alone.
3. **Red is only for three things:** the letter your eye rests on, reading progress, and deleting for good.
4. **Contrast and size.** Text at least 4.5:1, control outlines 3:1, targets at least 44 × 44 pt, no text under 13 pt. Everything grows with Dynamic Type, has a name for VoiceOver, and shows a focus ring.

## Colour

| Name in `Theme` | Light | Dark | For |
| --- | --- | --- | --- |
| `paper` | FBFBF9 | 141413 | behind every screen, the sidebar, documents |
| `card` | FFFFFF | 1E1E1C | panels, menus, dialogs, fields, plain buttons |
| `well` | F1F1ED | 2A2A27 | tags, segmented track, disabled buttons, code |
| `selected` | ECECE7 | 33332F | the current, hovered or pressed row |
| `hairline` | E3E3DD | 34342F | dividers, card edges |
| `line` | C6C6BF | 4A4A44 | links in the graph that aren't the chosen note's |
| `edge` | 85857E | 8A8A82 | outlines of controls |
| `ink` | 1C1C1A | F2F2EC | words, icons, solid buttons |
| `inkTwo` | 53534D | C4C4BD | descriptions |
| `inkThree` | 65655E | A6A69E | details, counts, placeholders |
| `onInk` | FFFFFF | 141413 | words and icons on solid ink |
| `red` | BF2F17 | FF7A62 | the letter; the words of a delete action |
| `redFill` | BF2F17 | FF8D78 | delete button (its words are `onInk`) |
| `progress` | D93A20 | FF6A4F | reading progress |
| `mark` | 2F6BFF | 6E9BFF | on the page only: carets, selected words, lasso, handles |
| `highlight` | FFE99A | 6B5A1E | found words, the sentence being read |

Kinds: document 2F6BFF/6E9BFF, notebook 1B8A4C/4FD98A, whiteboard 8A4FE0/B892FF, PDF C96E00/FFB14A, database D2347F/FF7DB8. Status: done 1B8A4C/4FD98A, syncing 2F6BFF/6E9BFF, waiting C96E00/FFB14A.

Folders and choices: blue 2F6BFF/6E9BFF, indigo 5A54C8/9A95FF, purple 8A4FE0/B892FF, pink D2347F/FF7DB8, red CF3F2B/FF8470, orange C96E00/FFA04D, yellow 997800/EBC23F, green 1B8A4C/4FD98A, teal 0F8585/45CFCF, gray 75756E/A6A69E.

PDFs stay white in dark mode. Notebook paper follows its own setting. The frog logo doesn't change.

## Type

Inter for the app, Source Serif 4 for documents, JetBrains Mono for code only. Use `.font(.kit(.body))`, never `.font(.system…)` or `.headline`.

| Style | Size/line | Weight | Grows with |
| --- | --- | --- | --- |
| `screen` | 26/34, tracking −0.39 | 600 | title1 |
| `panel` | 18/26 | 600 | title3 |
| `section` | 16/23 | 600 | headline |
| `body` | 15/21 | 400 | body |
| `button` | 15/21 | 500 | body |
| `description` | 14/20 | 400 | subheadline |
| `detail` | 13/18 | 400 | footnote |
| `label` | 13/18 | 500 | footnote |

Numbers that change in place are `.monospacedDigit()`. Documents: title 34 semibold, body 18 with 30 lines, code 14.

## Shape, shadow and movement

- Corners: page picture 8, tag and menu row 10, button and field 12, card, menu and dialog 16, tool bar 17, palette 18.
- **Flat**: 1 pt hairline and no shadow. Used for cards.
- **Paper**: a faint ring and a 1 pt shadow. Used for pictures of pages only.
- **Floating**: ring, 0/2/4 at 5%, 0/16/36 at 16% (dark: white ring at 14%, black at 70%). Used for menus, the tool bar and notices.
- No glass, blur or gradients, apart from the lights in the graph.
- Pressing scales to 0.97 in 150 ms. Opening and closing take 200 ms on `cubic-bezier(0.23, 1, 0.32, 1)`. With Reduce Motion, things only fade.

## Parts

All in `Saccade/Kit`. See each file for how to call it.

| Part | Notes |
| --- | --- |
| `KitIcon("trash")` | Our drawings, under the names of the SF Symbols they stand for. 19 pt beside words, 22 alone. |
| `.buttonStyle(.kit(.main))` | `.main` solid ink, one to a screen; `.plain` outlined; `.quiet` no outline; `.delete` red, only for what can't be undone |
| `KitIconButton` | 44 × 44, with a name for VoiceOver and a tooltip |
| `KitMenu` | A button that opens a list. Holding or right-clicking still opens the system's menu, because that has to live with dragging. |
| `.toggleStyle(.kit)`, `KitSlider`, `KitStepper`, `KitSegments`, `KitChoice`, `KitCheck` | Controls. A slider always shows its value in words. |
| `KitField`, `KitSearchField` | Label above, a problem below in words |
| `KitForm`, `KitSection`, `KitRow` | Settings and editors |
| `KitHeader`, `KitSheet` | The top of a screen; a sheet with a title and its buttons |
| `.kitDialog(…)` | Instead of an alert. Its full-width buttons are stacked. |
| `KitNotice`, `KitProgress`, `KitEmpty`, `KitTag` | Messages. A tag with a colour is in that colour all over: 28% of it behind the words, and the words 35% of the way from it to ink. |

## What stays Apple's

The Mac menu bar, menus that open by holding or right-clicking, photo picker, file picker, share sheet, colour picker for a custom colour, the keyboard and text-editing menu, PencilKit's ink, and the way sheets and popovers open. These belong to the system, and people rely on them behaving as they do elsewhere.
