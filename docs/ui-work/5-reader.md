# 5 Reading

Pictures: Paced_reading (and dark), Reading_on_iPhone.

- **Word by word** (`RSVPStage`): paper background. The word in the middle at the chosen size, its fixation letter red. New choice "Show the letter with": Red, Line, Both (`letterMark`, default both): Line underlines it 3 pt, and with Differentiate Without Colour the line always shows. The letter stays exactly on its fixed point: don't change how the word is laid out.
- Under it, with "Show the sentence" on (`showsSentence`, default on): the sentence in `body` inkTwo, current word bold ink, at most 3 lines, 620 wide.
- Then 4 pt progress line in `progress`, "Page 3 of 12" left and "35 words left" right (`detail`). VoiceOver reads both as one element.
- **Controls**, one row, wrapping on iPhone: Back a sentence (52 × 52), Play or Pause (128 × 52 main button with the word and icon; 150 × 56 on iPhone), Forward a sentence; then pace `KitStepper` "300 words a minute" in steps of 25; highlight, add a note, "Aa" settings; and a quiet "Back to page" at the top left. No circles, no floating glass. The gesture hint stays, in `detail`.
- "Aa" popover: `KitSegments` Sans / Serif, word size `KitSlider` with its value, letter mark `KitSegments`, Show the sentence, Skip headers and page numbers.
- Default pace for someone who has never set one: 200 (`RSVPPlayer`; update the test if one asserts 300). Reading never starts without a press of Play or the existing shortcut. With VoiceOver running, keep the present behaviour.
- **`ReadButton`**: a plain floating button, `book` icon with the word "Read" on regular width. Before a mode is chosen a tap opens a `KitMenu` of the modes with their summaries; afterwards a tap reads, and a small chevron button joined to it opens the menu (today that's a hold, which nobody can discover; keep the hold too). Identifier `reading` stays on the main part.
- **`FollowBar`**: floating card, 44 pt buttons, Pause solid ink, pace as "220" over "words a minute". On iPhone the pace moves to a second line. The marker on the page uses `uiRed`.
- Replace `.symbolEffect` with a fade.

Identifiers `exitReading`, `pauseReading`, `pauseFollowing`, `reading` stay. Tests: `ReaderTests`, `PaperTests`, `FolderTests`. Screenshots: playing, paused, "Aa" open, follow along; iPad and iPhone; light and dark; and one at an accessibility text size.
