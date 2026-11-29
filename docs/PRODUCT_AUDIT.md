# Speaking Books (AudiobookAppFlutter): Product & Design Audit

*2026-11-29. Based on reading every screen, widget, provider, and theme file in `lib/`, plus competitor research (sources at the end). I couldn't run the app for screenshots in this pass, so layout notes come from the widget code.*

---

## 1. Executive summary

The engineering is ahead of the product. The playback pipeline is solid: paragraph-level TTS, a dual narrator and dialogue voice, offline-first caching, interruption handling, MediaSession, and Hindi narration. The UI on top of it is mostly Material defaults. A sky-blue seed colour, a text-only library list, a reader that draws every paragraph as its own grey card, and a "Now Playing" sheet that's mostly voice settings all make the app feel like a developer tool for turning EPUBs into audio, not a place to live inside a story.

**The opportunity is to own one idea that no major competitor offers: any book you own becomes an immersive read-along audiobook, with text and voice locked together at the paragraph level and a separate voice for dialogue.**

- Audible and Kindle *Read & Listen / immersion reading* only work for titles where you bought both the ebook and the Audible narration. Even then, not every title supports it.
- Spotify, Storytel, and Pocket FM sell a catalogue. They don't let you bring your own book.

This app already does read-along for any EPUB. The product just doesn't tell the user, or design around it.

Three moves get the most out of what's already built:

1. **Make the reader beautiful and make listening frictionless.** Book typography, exact-paragraph resume, a sleep timer, and a real player.
2. **Make the library feel like a bookshelf, not a database.** Covers, a "continue" hero, and per-book progress.
3. **Lean into what makes the app different.** Dialogue voice, read-along, per-book voice casting, and later spoiler-safe recaps and character notes generated from text the app already has.

---

## 2. Current strengths (preserve these)

| Strength | Where | Why it matters |
|---|---|---|
| Paragraph-synced read-along with tap-to-play on any paragraph | `reader_screen.dart`, `playback_coordinator.dart` | This is the core differentiator. Few apps let you tap a sentence and hear it. |
| Separate narrator and dialogue voices | `audio_cache_manager.dart`, `dual_voice_segmenter.dart` | Makes TTS feel performed, not read out. Nobody else does this for user books. |
| Offline-first: downloads plus an on-device Kokoro engine | `offline_content_service.dart`, `sherpa_onnx_tts_engine.dart` | Works on a plane, on the metro, and with no ongoing cost. |
| Reliable MediaSession, notification and headset controls, interruption resume | `audio_handler.dart` | Getting this right was the reason for the Flutter rewrite. Don't regress it. |
| Session-scoped cache with generation counters | `audio_cache_manager.dart` | Prevents audio leaking across chapters. Any UI work must keep going through the coordinator. |
| Follow-mode auto-scroll that drops out on a manual drag | `reader_screen.dart` | The right interaction pattern. Keep it. |
| Hindi narration | `hindi_voices.dart` | A real wedge market (Pocket FM's home turf) with almost no BYO-book competition. |

---

## 3. Biggest UX problems (ranked)

1. **No sleep timer.** Bedtime is the single most common audiobook context. Audible, Libby, Libro.fm, Pocket Casts, and Spotify all offer timed and end-of-chapter timers. Without one, users fall asleep, lose their place by dozens of chapters, and stop trusting the app.
2. **"Continue reading" doesn't resume where you were.** `lastPositionProvider` records the exact paragraph, but nothing reads it. `ContinueReadingCard` is never given a `position`, so resuming drops you at the top of the chapter. Losing your place is the top complaint in every reading-app review corpus.
3. **The reader doesn't look like a book.** Each paragraph is a `Container` with a card background, 8 px radius, and 12 px padding. Chapter text becomes a stack of grey tickets. The font is sans-serif at 16 and isn't persisted (`_fontSize` resets every time you open a chapter). Long-form reading needs continuous text, a serif option, a comfortable measure, and settings that stick.
4. **The player is a settings page.** `NowPlayingModal` puts speed, presets, engine mode, narrator, dialogue, and Hindi voice pickers on equal footing with play and pause. There's no cover art, no sense of progress through the chapter, and no time remaining. A listener who wants to know how much is left before they sleep can't find out.
5. **The mini player is crowded and easy to stop by accident.** It has six tap targets in one row: book, text, prev, play, next, and close. The ✕ next to ▶︎ ends the whole session, including MediaSession and highlight. There's no cover and no progress indicator.
6. **The library is a database list.** It's a greeting, a full-width search field, and a full-width "Upload Ebook" button that takes prime space on every visit for a once-a-month action. Then come 70×100 thumbnails in cards. There's no "continue" hero, no per-book progress beyond a green "Ch. N" chip, raw exception text on error, and the same "No novels found" message for an empty library and for an empty search.
7. **The visual identity is generic.** The palette is Material sky blue `#0EA5E9`, orange `#F97316`, and green `#22C55E` on a bluish background (`#17171F`), with neutral grey surfaces (`#2A2A2A`). The blue background and grey surfaces clash slightly in hue. Nothing about it says "stories". There's no type scale, no spacing tokens, and `fontSize: 11/12/13/14/16/24` and `withOpacity` are scattered literals across screens.
8. **The Downloads tab is a dead end.** It shows prettified slugs ("Way Of Kings"), not titles or covers. It isn't grouped by book. Tapping an item builds a fake `Novel` with `source: cloudflareD1`. A whole bottom-nav tab is spent on a utility list.
9. **The Profile tab shows raw slugs** under "Reading Progress" and mixes account, engine settings, and destructive actions in one undifferentiated list.
10. **Chapter rows repeat themselves.** "Chapter 12" sits as the title over "Chapter 12: The Storm" as the subtitle. Each row has two icon buttons (download, play) plus a row tap that does the same as play. Read state per chapter (done, in progress, not started) isn't shown.

---

## 4. Screen-by-screen audit

Format: **What's wrong → why it hurts → change → how → impact.**

### 4.1 Library (`novel_list_screen.dart`)
- **Upload button dominates.** It's full-width and permanent for a rare action. → It pushes the books (the content) below the fold. → Move it to an icon button in the header, and give it the full-width spot only in the empty state. → `IconButton.filledTonal` in the header row, plus an empty-state CTA. → More shelf visible on first paint, and less of a "utility" feel.
- **No resume entry point.** → To continue, users take three taps (book → chapter → find the paragraph). → Add a "Continue listening" hero card at the top: cover, title, chapter, the last-heard sentence as a quote, and a big play. → Read the most recent `LastPosition` and push `/reader` with `startParagraph`. → Opening and resuming becomes one tap, which is the strongest daily-habit loop available.
- **Progress is a green chip.** → It doesn't show how far through the book you are. → Use a thin progress bar ("Ch 12 of 80"). → `lastChapter / chapterCount`. → A visible sense of momentum, which helps retention without gamification.
- **Error state prints `$e`.** → A DioException stack is meaningless and alarming. → Use a human message plus Retry. → A friendly copy builder. → Trust.
- **Empty library and empty search share one message.** → A new user gets no guidance. → Separate the states: an empty shelf gets an illustration-free typographic invite plus "Add an EPUB", and an empty search gets "No matches for 'x'". → Better onboarding.
- **Greeting "Hi, username!".** → It's low value and a username isn't a name. → Replace it with a contextual line ("Good evening"), keeping "Library" as the title. → Calmer, more personal.

### 4.2 Chapter list (`chapter_list_screen.dart`, `widgets/chapter_list/*`)
- **Continue card ignores the paragraph** (see problem 2). → Pass the `LastPosition` for this novel and open with `startParagraph`.
- **There's no book header.** Cover, author, description, and overall progress are absent, and the description in the `Novel` model is never shown. → It feels like a file listing. → Add a collapsible header with cover, title, author, description (expandable), and a "Listen" CTA. → `SliverAppBar`. → It becomes the book's home page and gives it emotional weight. *(Phase B)*
- **Pagination bar.** Reasonable for 1,000-chapter web novels, but a "jump to chapter" search would be faster than page numbers. *(Phase B)*
- **Duplicate title and subtitle; two trailing buttons.** → Show the title once ("12 · The Storm"), make the row tap play, and move download to a trailing icon only when it isn't downloaded. Add a ✓ or a partial ring for read state.

### 4.3 Reader (`reader_screen.dart`)
- **Paragraph cards** → Continuous text, with the active paragraph highlighted by a soft tint and an accent bar. → Remove the per-paragraph `BoxDecoration`, keeping the key wrapper for scrolling.
- **Sans-serif at 16 with non-persisted size** → A persisted `readerSettingsProvider` (font size, serif or sans), serif by default, line height 1.65, and max width 680 for tablets. → The platform serif (Noto Serif on Android, Georgia on iOS), so no font assets are needed.
- **The app bar says "Ch 5"** and loses the book's name → Show a two-line title: book and chapter.
- **Settings sheet duplicates speed chips** from the player → Keep reading settings (type) here and listening settings in the player. *(Partly done: type settings persisted.)*
- **No end-of-chapter moment** → When you reach the end, show a "Next chapter →" card at the bottom of the list. *(Phase B)*

### 4.4 Mini player (`global_mini_player.dart`)
- Cut to cover, two-line title (book · chapter), play/pause, and next. Add a hairline chapter progress bar along the top edge. Swipe to dismiss replaces the ✕. "Open text" moves into the full player as "Read along".

### 4.5 Now Playing (`now_playing_modal.dart`)
- **Hierarchy.** Cover → titles → current sentence → progress and time left → transport → speed, sleep timer, and read along. Narration and voice settings move into a collapsed "Voices & narration" section. Existing widgets are reused unchanged.
- **Progress.** Show "Paragraph 12 of 84 · ~9 min left". The estimate is the characters remaining at about 900 chars/min × speed, and it's labelled "~" so it doesn't over-promise.

### 4.6 Downloads (`downloads_screen.dart`)
- Group downloads by book, using the cover and title from the novels list instead of the slug. Show storage used and add "Remove all for this book". *(Phase B)* Longer term, fold Downloads into Library as a filter ("Downloaded") and free the tab.

### 4.7 Profile (`profile_screen.dart`)
- Rename it **"You"**. Order it as: a listening snapshot (see §7), then Settings groups (Playback, Voices, Offline, Account), then destructive actions last and visually quiet. Show book titles instead of slugs. *(Phase B)*

### 4.8 Login / register
- Functional. Later, put a one-line value proposition above the form ("Any EPUB, read aloud. Dialogue in its own voice."). That's the cheapest onboarding there is.

---

## 5. Competitor insights: what works and why

| App | Pattern | Why it works | Take for us |
|---|---|---|---|
| Audible | Sleep timer with end-of-chapter and shake to extend | Bedtime is the main context. Shake works with eyes closed. | Timed and end-of-chapter now; shake to extend later. |
| Audible / Kindle "Read & Listen" + immersion reading | Text highlights as the narrator reads | Comprehension and focus, and accessibility (dyslexia). | **Already ours, for any book.** Market it. |
| Spotify Audiobooks "Recaps" (beta, Nov 2025) | AI summary of everything up to your position, spoiler-safe | Removes the "I forgot who this is" barrier to coming back. | We hold the full text locally, so recaps up to paragraph N are very doable (P2). |
| Apple Books | Reading goals and streaks that are gentle and easy to ignore | Habit without guilt. | Weekly minutes goal, opt-in, no push spam (P2). |
| Kindle | Exact-position sync across devices, and X-Ray (characters, terms) | Trust: "it knows where I was." | Sync the paragraph to the backend (P1), and character notes (P3). |
| Pocket FM | Episodic chapters, Hindi-first, binge mechanics | A huge Indian audience used to serialised listening. | Our Hindi narration plus web-novel-length books suit this. |
| Storytel / Spotify | A "continue" row at the top of home | One-tap resume is the habit loop. | Continue hero (done in this pass). |

**Patterns to avoid:** autoplay previews, aggressive streak shaming, paywall interruptions mid-chapter, and catalogue carousels (we don't have a catalogue, so pretending otherwise would feel hollow).

---

## 6. Proposed design direction: "Lamplight"

The feeling is reading by a lamp at night. It's warm, dark, and quiet, and the text and covers are the brightest things on screen.

| Token | Value | Purpose |
|---|---|---|
| `bg` | `#121013` warm near-black | OLED-friendly, less blue light at night |
| `surface` | `#1B191D` | Sheets, mini player |
| `surfaceHigh` | `#252228` | Cards, inputs |
| `outline` | `#332F36` | Hairlines |
| `primary` | `#E8B66B` lamplight amber | The one accent: play, progress, active paragraph |
| `onPrimary` | `#2B1D08` | Text on amber |
| `text` | `#F2EDE4` warm off-white | Not pure white, so less glare |
| `textMuted` | `#A29C94` | Secondary text |
| `success` | `#86B98B` sage | Downloaded |
| `warning/accent` | `#E09A6E` terracotta | In progress, attention |
| `error` | `#E2736B` | Destructive |

- **Typography.** UI uses the platform sans (Roboto / SF). Reading text uses the platform serif (Noto Serif / Georgia), user-switchable. The scale is display 28/700, title 20/600, body 15/400, label 12/600 with +0.6 tracking for overlines, and reader text 18 at 1.65 line height by default.
- **Spacing.** A 4-pt grid with tokens 4, 8, 12, 16, 24, and 32. Screen gutter is 20.
- **Radii.** Covers 6 (books have nearly square corners, so heavy rounding reads as an "app tile"), cards 14, sheets 24, and chips as full pills. Nothing else is rounded.
- **Elevation.** None in content. Depth comes from the surface steps. Only the mini player floats (shadow 16, 30% black).
- **Iconography.** Material Symbols, outlined when inactive and filled when active, in one weight.
- **Covers.** They're the only imagery. Always 2:3, with a thin inner border so dark covers don't vanish into the background. When missing, use a typographic fallback (title initials on a tinted block), not a generic book icon.
- **Motion.** 200–250 ms with standard easing. Motion only explains a change of state: the paragraph highlight cross-fades, the mini player slides in, and the play icon morphs. No decorative loops.
- **Light theme.** It's deferred, but the tokens are structured so a "paper" variant (`#F6F1E7` background, `#2A2520` text, `#9A6B1F` amber) is a token swap, not a rewrite.

---

## 7. Product differentiators (what to be best at)

1. **Bring your own book, perform it.** Read-along plus a dialogue voice for *any* EPUB. Lead with this in the store listing and on the login screen.
2. **Voice casting per book.** Remember narrator and dialogue voices per novel. A grimdark fantasy and a romance shouldn't share a voice. This is cheap: a map from slug to voices in prefs, applied in `loadChapter`. It's the kind of thing users show friends.
3. **Spoiler-safe "Previously…" recap.** When you return after more than 3 days, show a 3–4 sentence recap of the last session's paragraphs, generated server-side from text we already have. It answers Spotify Recaps for BYO books.
4. **Quote cards.** Long-press a paragraph to save a passage, or share it as a typographic image with the cover. Organic word-of-mouth from readers.
5. **Hindi-first narration** for a market Audible and Spotify serve poorly.

What would make the free tier feel premium: the typography, the player, the resume accuracy, and the sleep timer. All of these are craft, not cost.

---

## 8. Prioritised list

| # | Item | Problem solved | Impact | Complexity | Priority | Depends on |
|---|---|---|---|---|---|---|
| 1 | Sleep timer (15/30/45/60 min, end of chapter) | Losing your place at night | Very high | S | **P0** ✅ | — |
| 2 | Resume at the exact paragraph (continue cards) | Losing your place | Very high | S | **P0** ✅ | — |
| 3 | Reader typography (continuous text, serif, persisted size) | Reading comfort | High | S | **P0** ✅ | Theme |
| 4 | Design tokens and theme overhaul | Generic, inconsistent look | High | M | **P0** ✅ | — |
| 5 | Player hierarchy, progress, time left | The player is a settings page | High | M | **P0** ✅ | Theme |
| 6 | Mini player simplification, progress, swipe to dismiss | Accidental stops, clutter | High | S | **P0** ✅ | — |
| 7 | Library "continue" hero, header upload, real empty and error states | Habit loop, onboarding | High | S | **P0** ✅ | 2 |
| 8 | Book detail header (cover, description, overall progress) | No sense of the book | Med-high | M | P1 | Theme |
| 9 | Downloads grouped by book with real titles and covers | Slugs, clutter | Med | S | P1 | Novels cache |
| 10 | Profile → "You": settings grouping, titles not slugs | Confusing | Med | S | P1 | — |
| 11 | Sync paragraph position to the backend (cross-device) | Device switching | High | M | P1 | Backend field |
| 12 | Per-book voice casting | Differentiation | High | S | P1 | — |
| 13 | End-of-chapter "next chapter" card and chapter read-state ticks | Momentum | Med | S | P1 | — |
| 14 | Bookmarks and saved passages (long-press paragraph) | Readers' memory | Med-high | M | P2 | — |
| 15 | Quote card share image | Word of mouth | Med | M | P2 | 14 |
| 16 | Listening stats (week minutes, books finished) plus an opt-in weekly goal | Gentle retention | Med | M | P2 | Session logging |
| 17 | "Previously…" recap | Return after a break | High | M-L | P2 | Backend LLM endpoint |
| 18 | Shake to extend the sleep timer, with fade-out | Bedtime polish | Med | S | P2 | 1 |
| 19 | Light "paper" theme | Daytime reading | Med | S | P2 | 4 |
| 20 | Character and world notes (X-Ray style, spoiler-bounded) | Big fantasy series | High for niche | L | P3 | 17 infra |
| 21 | Series and sequel tracking | Series readers | Med | M | P3 | Metadata |
| 22 | Home-screen widget redesign | Glanceable resume | Med | M | P3 | — |

**Deliberately not recommended now:** a social feed, public reviews, leaderboards, streak push notifications, and a storefront. Each costs a lot and doesn't fit a BYO-book app.

---

## 9. Roadmap (ordered to minimise rework)

- **Phase A: foundation.** Tokens, theme, component themes (nav bar, sheets, chips, snackbars), and a `BookCover` widget. *Done in this pass; later screens build on it.*
- **Phase B: core UX.** Sleep timer, exact resume, reader typography, player, mini player, and library hero *(done)*. Then the book detail header, downloads grouping, the "You" screen, the next-chapter card, and read-state ticks.
- **Phase C: differentiators.** Per-book voice casting, then backend paragraph sync, then bookmarks and quote cards, then recap.
- **Phase D: polish.** Motion pass, shake to extend and fade-out, a light theme, a semantics/TalkBack audit (labels on every icon button and the reader paragraphs as buttons), and golden tests for key screens.

---

## 10. Recommended starting point (and what this pass shipped)

This pass started with the items that are **high-impact, low-risk, and touch no playback internals**:

1. `lib/theme/app_theme.dart`: the Lamplight tokens (`AppColors` names kept, so every screen reskins at once), `AppSpace`, `AppRadius`, `AppText.reader`, and component themes.
2. `lib/widgets/book_cover.dart`: a shared 2:3 cover with a typographic fallback.
3. `lib/providers/sleep_timer_provider.dart`: timed and end-of-chapter. The end-of-chapter hook sits in `PlaybackCoordinator._onAutoAdvance`, and the timer is cleared on `stop()`.
4. `lib/providers/reader_settings_provider.dart`: persisted font size and serif/sans setting.
5. The reader, mini player, Now Playing, library, and chapter list continue-card changes described above.

Next session, start with: the **book detail header (8)**, then **per-book voice casting (12)**, then **backend paragraph sync (11)**.

---

### Sources
- Audible, *Read & Listen (formerly Whispersync for Voice)*: https://www.audible.com/ep/read-listen
- Audible Help, *What is immersion reading*: https://help.audible.co.uk/s/article/what-is-immersion-reading
- Audible Help, *Use timer* (sleep timer, shake to extend): https://help.audible.co.uk/s/article/use-timer
- Android Authority, *Audible listening settings* (May 2026): https://www.androidauthority.com/audible-listening-settings-3667303/
- Libby Help, *Setting a sleep timer*: https://help.libbyapp.com/en-us/6049.htm
- Pocket Casts, *Sleep Timer*: https://support.pocketcasts.com/article/sleep-timer/
- Spotify Newsroom, *Audiobook Recaps beta* (Nov 2025): https://newsroom.spotify.com/2025-11-13/audiobook-recaps-beta-test/
- Engadget, *Spotify is adding recaps for audiobooks*: https://www.engadget.com/entertainment/spotify-is-adding-recaps-for-audiobooks-133000324.html
