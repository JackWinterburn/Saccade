# Replacing the interface: how the work is split

Temporary. Removed before the pull request. The spec is `docs/design-kit.md`; pictures are in `design/kit` (light, and `-dark`). Where a picture and the text differ, the text wins. The graph, the panel of links beside a note, "Show in graph" and pinning the tool bar to a side are on the pictures but **out of scope: do not build them, or buttons for them.**

| Package | Owns (nobody else edits these) | Needs |
| --- | --- | --- |
| 1 Foundation | `Saccade/Kit/**` (new), `App/Theme.swift`, `SaccadeTests/KitTests.swift` | – |
| 2 Forme | the whole Forme repository, `Documents/TextNote.swift` theme lines | 1 |
| 3 Library | `Library/**`, `App/SaccadeApp.swift` | 1 |
| 4 Editor | `Editor/**`, `Shapes/**` | 1 |
| 5 Reader | `Reader/**` | 1 |
| 6 Documents | `Documents/**` except the theme lines above | 1, 2 |
| 7 Databases | `Databases/**` | 1 |
| 8 Settings and commands | `Settings/**`, `Commands/**`, `App/Preferences.swift` | 1 |
| 9 Sweep | everything | all |

Needing a change in a file you don't own, or something missing from the Kit: say so in your report. Don't edit it and don't make a private copy.

## Rules for every package

1. **Looks change, behaviour doesn't.** Every action, shortcut, drag, drop, context menu, undo step, sync path and accessibility identifier that exists today still works. Keep existing comments that explain a workaround, and the workaround.
2. Read `docs/design-kit.md`, the pictures named in your package, and `Saccade/Kit/*` before editing.
3. Match the code around you: terse Swift, British spelling, `///` comments in plain English that say why. No em dashes, no TODOs, no commented-out code, no new dependency.
4. In your files, when you finish, there must be no `Image(systemName:`, `systemImage:`, `.font(.system`, `.font(.headline…)` and its siblings, `Theme.accent`, `Theme.desk`, `Theme.surface`, `Theme.quiet`, `Color.blue/.red/.gray`, `.borderedProminent/.bordered`, `.alert(`, `.pickerStyle`, `Form {`, `Toggle` without the kit style, `Slider(`, `Stepper(`, `ContentUnavailableView`, `ProgressView`, `.regularMaterial`, `glassEffect`, `.searchable`, `.toolbar {`. Exceptions: inside a `.contextMenu`, `Picker` and `Button` are the system's; and whatever your package lists. Report each one left, and why.
5. Icons in a context menu use the kit too: `Button("Rename", kit: "pencil")`.
6. Works at every Dynamic Type size (let text wrap, let rows grow; `minHeight`, never a fixed `height` around words), in light and dark, on iPhone, iPad and Mac, with VoiceOver, with a keyboard, and with Reduce Motion.
7. Never skip, disable or loosen a test. Change an expectation only where the package tells you the behaviour changes.
8. Build after each file. Finish with a build and only the test files your package names. Then take the screenshots it asks for, look at them beside `design/kit`, and fix what differs.
9. Commit on your own local branch in small commits. Don't push. Never commit `DEVELOPMENT_TEAM`.

Report: what you did, build and test output (real numbers), what's left and why, anything you needed from the Kit, paths of screenshots.

## The Kit as it was built

Read `Saccade/Kit/*` for the real signatures; they win over package 1. Worth knowing:

- `KitMenu` content is plain SwiftUI. There's no `primaryAction`. A shortcut at the end of a row comes from `.kitShortcut("⌘N")`.
- A `Divider()` in a menu must be a direct child of the menu's content (or of a `Group`/`if` in it), not inside a stack. `Section` works.
- `KitChoice`, `KitSegments` and `KitSlider` inside a `KitForm` are rows of a `KitSection`. `KitSegments` shows no title of its own: put one above it.
- A dialog with one `TextField` names it after the dialog. With several, use `KitField` for each.
- `KitSearchField` takes a `String` prompt and a `FocusState<Bool>.Binding`.
- White on the old accent is invisible in dark mode now. Anything on solid ink is `Theme.onInk`: check `ItemCalendar.swift:84`, `ItemEditor.swift:154`, `PlaceView.swift:194`, `RSVPStage.swift:272`.
- `KitDialog` replaces `.alert` with the same shapes: title, `isPresented`, `presenting`, actions, message.
