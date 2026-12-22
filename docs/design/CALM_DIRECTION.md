# Calm direction (built 2026-12-22 as the Lumen look)

Mockup: `calm_mockup.html` (Library, Book, Reading, Player, Ask).

**What research says**
- Simple, familiar layouts are judged most attractive, within a fraction of a second (Tuch et al., Google Research).
- Bigger, clearer main actions are found faster; breaking familiar patterns or removing labels hurts, and a sizeable minority prefers calmer designs (Google, Material 3 Expressive).
- See-through controls over busy content are harder to read (Nielsen Norman Group on Liquid Glass).
- Calm technology: ask for the least attention possible.
- Small light text on black is hard to read at night (Dobres et al., via NN/g).

**What changes from Lumen**
| Now | Calm |
|---|---|
| Outlined gradient "Library" lettering | Plain, confident type |
| Slanted, perspective chapter rows | Straight rows, the book's own numbers, time left |
| Two play buttons on Library, two on the player | One per screen |
| Particle orb | A voice line that is also the seek bar |
| See-through dock over content | Solid mini player with progress |
| Glow and tint in many places | One accent from the cover, only for what is playing |

**Keep:** black base, cover-derived accent, word highlight, focus mode, springs, haptics.

**As built, where it differs from the mockup**
- Chapter rows have a small menu (Listen, Read, Download); a tap opens the text, as before.
- "Download next 5" stays instead of "Download all".
- Library shows "8% of the book" until a chapter is loaded, then the time left. Times are estimates (160 words a minute, by speed).
- The voice line's bars follow sentence length, not real audio (that is made paragraph by paragraph).
- The reader follows the voice by default; its controls fade after 5 s of listening, never with a screen reader on.
- The voice itself still says the app's number ("Chapter 3: CHAPTER II"); only the screens use the book's own.

**Second pass, same day: the user found it too plain and asked for "a bit more modern"**
- Each page is lit from the top by the book's colour (`LumenBackdrop`, a still gradient), and the main buttons, tab pill, mini player and current chapter use it too.
- Library: the current book is a card; "Continue" is a sideways row; progress is a bar.
- Tabs have icons again, with a pill that slides between them.
- Player: the spoken paragraph with its words lighting up (`SpokenText`), option tiles with icons, a play button that is squarer while playing.
- Ask: a real on/off switch for spoilers (the user prefers it to a text link), and questions as bubbles.
- Reader: when the bar fades, the text fills the whole screen.
