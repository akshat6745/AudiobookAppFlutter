# Change Log (AI-maintained)

Append dated entries when making significant changes. Keep entries terse.

---

## 2026-12-24 — Unattended fixes (audit and full-pass lists)
- Library: a failed pull-to-refresh keeps the books and says why; a failing server is no longer called a bad connection.
- Download records keep the book title, so Downloads shows it offline too (it was made from the slug: "Book 3fa9c1" for a Hindi book).
- Home-screen widget keeps the chosen speed after a stop, as the app does (`test/home_widget_test.dart` covers the Dart side).
- Recap: a chapter still loading no longer replaces it; the "a day since you listened" memory is per account.
- Initials (cover without a picture, profile) use whole letters: a title or user name starting with an emoji broke the page (`test/initials_test.dart`).
- Long-press menu and quote picture fit a sideways phone and large text; a long quote ends with "…" instead of a half line (`test/passages_ui_test.dart`).
- Saved passages: a list that failed or is still loading is fetched again after a save; a failed delete puts back only that passage; closing the sheet no longer cancels a delete.
- Offline voice unpacks through files, a piece at a time (was: the whole voice about twice over in memory); only `.tar.bz2` is supported now.
- Recorded audio: a paragraph without a recording (404, not Opus) is read by the generated voice instead of stopping the book (`test/recorded_audio_missing_test.dart`).
- Progress: a retried write first asks the server whether another device wrote later (`_newerElsewhere`); a slow phone clock no longer makes the app drop its own place.
- Play/pause while the next chapter is fetched pauses, and a second press takes it back (`test/pause_while_fetching_test.dart`, `AudiobookCallbacks.isFetchingChapter`).
- Library: sort (`librarySortProvider`), filter and clear-search in both looks (`widgets/library_order.dart`).
- Lamplight book page: the last chapter of a one-page book was stuck behind the mini player (`test/dock_clearance_test.dart` covers all pages, both looks).
- Lumen player: the four options go two by two at large text sizes; long voice names shrink (`test/large_text_test.dart`, real Roboto).
- Playback speed survives stop and restart (`StorageKeys.playbackSpeed`, restored by `PlaybackCoordinator`).
- Online voice: a request may stay silent for 2 min (was 30 s, dio's default); pressing play still restarts it after 20 s.
- Ask: only the question field stays while typing in little height (`_onlyFieldFits`); wrong-typed reply fields are ignored.
- Uploads and bulk deletes refresh the shelf and report even after leaving the tab (`test/library_leave_test.dart`).
- Offline voice unpacks into `unpacking/` and is moved into place whole; `download.tmp` beside it means incomplete.
- `/reader` and `/chapters` without their data redirect to the library. Download records are edited one at a time (`_editRecords`).
- A pause while the next chapter is fetched (sleep timer, headphones) stays a pause (`test/chapter_change_test.dart`).
- A replaced chapter load that fails late no longer pauses the chapter chosen meanwhile.
- Recap: if the chapter after it cannot be fetched, say so and let play retry it (play used to jump to chapter 1 and save that place).
- Returning to the app after listening offline keeps the paused player (`test/session_after_return_test.dart`).
- Android: after another app took the sound for good, tapping a paragraph plays at once (`test/focus_loss_test.dart`, real handler on a fake player).

## 2026-12-22 — 1.2.1: break-test fixes
- Sign-out: `AuthNotifier.onSignOut` (set in `main.dart`) saves the position, then stops playback, before the token goes. `ProgressNotifier` sends nothing once disposed. Ask and its spoiler switch are per account.
- Back stopped the audio: `audio_service` stops its service when told `idle`, which the player is between paragraphs. `_mapProcessingState` says `idle` only after `stop()`.
- Online voice: waits out a 429 (`Retry-After`), at most 20 paragraphs ahead (`maxParagraphsAhead`).
- Known: after a stop the plugin keeps its notification and wake lock until the app is closed.

## 2026-12-22 — 1.2.0: caught up with the deployed server
- `aiStatusProvider` (`/ai/status`: features, free questions left); `aiFeaturesProvider` derives from it. Refetched on app resume, pull-to-refresh and after each question.
- Ask: free questions left, Pro card at 0 left, "Try again" after a failure, AI notice; a 500's text is never shown.
- Recap: "So far in this chapter" (`soFar`), the book's own chapter numbers in the tooltip.
- Book page: "Recaps and characters ready" (`/ai/analysis`, `bookAnalysisLabel`).
- You > Help: `feedback_sheet.dart` (`/user/feedback`), `about_screen.dart` (AI notices, privacy, voice credits the licence requires). New dep: `url_launcher`.
- Sign-up and upload show the server's reason (`serverReason`); 60 MB EPUB limit checked first.
- Lumen is the default look; a saved choice of Lamplight is kept.
- Sheets opened from a tab need `useRootNavigator: true`, or the Lumen tabs cover them.

## 2026-12-22 — Lumen, more modern; reader finds the spoken paragraph
- `lumen_backdrop.dart` (page tint, `LumenCover`, `LumenBar`), `lumenTint`, `spoken_text.dart` in the player, icon tabs, spoiler switch. `currentAccentProvider` falls back to the book read last.
- `widgets/scroll_to_list_item.dart`: follow used to overshoot the end of a chapter and never reach the last paragraphs (`test/reader_follow_test.dart`).
- Reader: `extendBodyBehindAppBar` in Lumen, so the text fills the screen when the bar fades.

## 2026-12-22 — Calm redesign of Lumen
- Lumen is now flat and near-black with one accent (`currentAccentProvider`, `accentForSlugProvider`). Lamplight unchanged. Design: `docs/design/CALM_DIRECTION.md`.
- New in `lib/lumen/`: `chapter_names` (the book's own numbers), `listening_time`, `voice_line` (seek bar), `lumen_player`, `lumen_book_header`, `removal_fade`. `widgets/back_guard.dart` keeps Back in the app while search or selection is open.
- Removed: aura field, orb, glass, tilt, hyperspace, liquid effects, constellation, Lab, both shaders, `sensors_plus`, and the quality/tilt/orb settings.
- `LumenNav.path` is the page on top (pushed pages included); `lumenReaderQuiet` hides the controls while listening.

## 2026-12-22 — Offline voice in parts, reader title bar
- Offline paragraphs play piece by piece (`speech_pieces.dart`, `AudioPart`, `_queueParts`); first sound in about 6 s.
- Reader: book and chapter in their own bar; follow icon back in Lumen.
- Chat test results (not fixed): `docs/CHAT_TEST_2026-12-22.md`. Design proposal (not built): `docs/design/`.

## 2026-12-22 — Phone audit: battery, downloads, playback start (paused, continue)

- Full findings, measurements, open items and next steps: `docs/APP_AUDIT_2026-12-22.md`.
- On-device voice: one preload at a time (2500 chars), `TtsEngine.cancelPending()` on chapter switch, stop and 5 s after pause; failure backoff 2-60 s in `AudioCacheManager`.
- Downloads: queue owned by `downloadsProvider` (`downloadAll`), interrupted ones resume on start.
- `ChapterTile`/`LumenChapterTile`: row = `onOpen` (text), play button = `onPlay` (starts the voice).
- `widgets/app_messenger.dart` replaces the default ScaffoldMessenger (snackbars above the player); `services/load_error.dart` for user-facing load errors.
- Profile builds use the `.dev` app id. New dep: `ffi`.

## 2026-12-13 — "Ask & characters" sheet

- `widgets/story_sheet.dart`: one bottom sheet with tabs **Ask** (conversation, suggestions, source note) and **Characters** (who you've met before this chapter, tap for aliases/facts/first chapter, search from 10 names). Opened by `StoryButton`: icon in the reader app bar, chip in Now Playing quick actions. Hidden unless the server offers `ask` or has a cast.
- `services/ai_api.dart`: `getFeatures` (`/ai/status`), `getCast` (`/ai/cast`), `ask` (`/ai/ask`, server `detail` shown on errors). `providers/ai_providers.dart`: `aiFeaturesProvider`, `castProvider` (refetches when the saved chapter changes), `askProvider` (per-book conversation kept for the app session).
- Tests: `test/ai_story_test.dart`.

## 2026-11-30 — Book page, per-book voices, grouped downloads, read ticks/up next, saved passages

- `widgets/chapter_list/book_header.dart`: cover, author, description (expandable, HTML stripped), progress, Resume/Start listening (opens reader + starts audio at the server position), Download next 5, Saved passages. Rendered as the first item of `ChapterListBody` (scrolls with the list). `continue_reading_card.dart` removed.
- `providers/book_voices_provider.dart` (`StorageKeys.bookVoices`): narrator/dialogue remembered per novel; saved from the voice listeners in `main.dart` while a book is loaded; applied in `PlaybackCoordinator._applyBookVoices` during `loadChapter` (after the audio state names the novel, only if compatible with the resolved engine, via `updateVoices`).
- `providers/library_provider.dart`: public `libraryNovelsProvider` (was private in the library screen); Downloads uses it for titles/covers.
- Downloads grouped by book (most recent first), "Remove all for this book".
- Chapter tiles: ✓ for chapters before the current one. Reader ends with an "Up next" card (or end-of-book note).
- Saved passages: `models/saved_passage.dart`, `services/passages_api.dart`, `providers/passages_provider.dart` (server only), `widgets/passages.dart` (long-press actions: listen / save / share as image / copy; quote card via RepaintBoundary + share_plus; saved list sheet). Saved paragraphs get a faint accent bar in the reader. Backend: `/user/passages` on branch `progress-paragraph` + `sql/add_saved_passages.sql`.
- New dep: `share_plus` (native — needs a full rebuild, not hot reload).
- Tests: `test/book_voices_and_passages_test.dart` (5).


## 2026-11-29 — Reading position lives only on the server (paragraph level)

- Removed `last_position_provider.dart` (device-local positions); `main.dart` deletes the old `last_positions` key on start.
- `progress_providers.dart`: state is `Map<slug, ReadingPosition>` (chapter + app paragraph index + server timestamp). Writes throttled to 1/10 s per novel (chapter change sent at once), serialized per novel, flushed on pause/stop/app background. Refreshes never overwrite a novel touched after the refresh started or with a pending write. `lastAckedFromThisDevice` lets the coordinator spot moves made elsewhere.
- Index convention on the wire: `paragraphIndex` is 0-based into backend `content` (title not counted) = app index − 1. Helpers `ReadingPosition.toBackend/fromBackend`.
- `playback_coordinator.dart`: `playParagraph` → `recordPosition`; `dropSessionIfMovedElsewhere()` runs after the forced refresh on app resume. Real chapter titles now come from the content response (fixes "Chapter 5: Chapter 5" on auto-advance / resume).
- Reader resolves the real chapter title the same way.
- Backend (branch `progress-paragraph` in `../AudioBookPython-progress`, based on prod `r2-player-api`): `paragraph_index` column + `sql/add_progress_paragraph.sql`. Deploy order: migration → API → app.
- Tests: `test/server_progress_test.dart` (11).
- `tool/sim_screenshots.sh`: iOS Simulator run + screenshot helper.


## 2026-11-29 — Product audit + "Lamplight" design foundation and P0 UX

- `docs/PRODUCT_AUDIT.md`: full product/design audit, prioritised list, roadmap.
- `theme/app_theme.dart`: Lamplight palette (same `AppColors` names, new values), `AppSpace`, `AppRadius`, `AppText` (platform serif), component themes (nav bar, sheets w/ drag handle, chips, snackbars, dialogs, slider). Sheets that draw their own handle pass `showDragHandle: false`.
- `widgets/book_cover.dart`: shared 2:3 cover with typographic fallback.
- `providers/sleep_timer_provider.dart`: 15/30/45/60 min + end of chapter. End-of-chapter is enforced in `PlaybackCoordinator._onAutoAdvance` (natural advance only; manual next still crosses). `coordinator.pause()` added; `stop()` cancels the timer.
- `providers/reader_settings_provider.dart`: persisted font size + serif/sans (`StorageKeys.readerSettings`).
- `last_position_provider.dart`: `LastPosition.chapterTitle` (back-compatible).
- Reader: continuous text (no per-paragraph cards), serif default 18/1.65, max width 680, two-line app bar, settings sheet = type only + speed.
- Mini player: cover, book · chapter, play/pause, next, hairline progress; ✕ replaced by swipe-to-dismiss; "open chapter" moved to player's "Read along" (opens at current paragraph).
- Now Playing: cover header, quoted current paragraph, paragraph x of y + ~min left, transport w/ sleep timer, voice settings collapsed in "Voices & narration".
- Library: header "+" upload, "Continue listening" hero (resume exact paragraph, one tap), progress bar per book, distinct empty-shelf / no-match / offline states. Tab renamed "Library".
- Chapter list: Continue card now passes `LastPosition` and opens at the exact paragraph.
- Tests: `test/sleep_timer_and_reader_settings_test.dart` (9).


## 2026-11-13 — Fix last-second pause, notification auto-resume, and earphone replay

- `audio_handler.dart`:
  - Added `pauseForTransition()` and moved internal transition pause inside `playParagraph()` so auto-advance and chapter switches do not clear `_wantsPlayback = false`.
  - Tracked `_loadedIndex` alongside `_currentIndex` so `play()` reloads `_currentIndex` if a paragraph load failed or was interrupted before `setAudioSource`.
  - Added `isNearParagraphEnd()` (`<= 1s` remaining after passing the clip midpoint) and updated `decideInterruptionResume()` + `play()` to advance directly to the next paragraph when resuming from `ProcessingState.completed` or the final `<= 1s` tail.
  - Guarded `_onPlayerStateChanged` auto-advance on `_wantsPlayback && !_transientInterruption` so draining into `completed` during a manual pause or notification chime does not burn `_lastCompletedIndex`.
  - Computed `_isEffectivelyPlaying` (`_player.playing && _player.processingState != ProcessingState.completed`) for `_emitPlaybackState()` and `_shouldPauseOnToggle` for `toggle()` / `click()` so hardware earphone buttons never get stuck calling `pause()` at `ProcessingState.completed`.
- `playback_coordinator.dart`:
  - Switched `loadChapter` to `_handler.pauseForTransition()`, removed redundant `_handler.pause()` from `playParagraph`, and synced `audioStateProvider.isPlaying` from `_onHandlerPlayback`.
- `test/audio_interruption_test.dart`: added unit tests for `isNearParagraphEnd` and `decideInterruptionResume` near paragraph end.

---

## 2026-08-07 — Playback overhaul: session-scoped cache, voice UX, perf, error handling

**Bug fix — chapter-switch audio leak (root cause: unscoped cache + no session identity):**
- `audio_cache_manager.dart`: cache keys changed from bare `int` paragraph index to
  `(novelSlug, chapterNumber, paragraphIndex)` — same index across two chapters can no
  longer collide. Added a `_generation` counter bumped synchronously by `setContext`
  (chapter switch), `updateVoices`, `updateEngine`; every async internal
  (`_loadAudioForParagraph`, `_loadInternal`, `_pumpPreload`) captures `gen` on entry and
  discards its result if the generation has since moved on. In-flight `_activeRequests`
  completers are failed with `_StaleSessionException` on session change so awaiters bail
  instead of hanging. Preload timer is now stored/cancelled on every session change
  (previously never cancelled).
- `audio_handler.dart`: added its own `_generation`, bumped by `setParagraphs` (new
  chapter) and `stop()`. `playParagraph` re-checks `gen == _generation && paragraphIndex
  == _currentIndex` after every `await` before touching `_player` — a stale auto-advance
  or superseded tap can no longer call `setAudioSource`/`play`.
- `playback_coordinator.dart`: `loadChapter` now calls `_handler.pause()` and resets
  handler index state before any async content resolution, making the reset atomic.
- Regression tests added: `test/audio_cache_preload_test.dart` → `chapter switch —
  session safety` group (5 cases covering leak, stale preload, text-mismatch cache hit,
  in-flight cancellation, cross-chapter same-index independence).

**Voice selection UX:**
- `kokoro_voices.dart` trimmed from 53 to the 28 English voices that actually exist in
  the installed `kokoro-en-v0_19` model (sids 28–52 belonged to a different, uninstalled
  multi-language model and would have misbehaved).
- Added `voice_preferences_provider.dart`: `favoriteVoiceIdsProvider` (seeded
  am_eric/am_michael/af_heart, toggle + reorder) and `recentVoiceIdsProvider` (capped at
  6, `markUsed` dedupes+pushes-to-front). Both SharedPrefs-backed with a `ready` Future
  for tests.
- `voice_picker.dart` rewritten as `ConsumerStatefulWidget`: search, gender/accent filter
  chips, favorites section (reorderable), recents section, per-voice sample playback
  (dedicated preview `AudioPlayer`, samples cached to temp dir).
- `now_playing_modal.dart`: added a "Quick presets" row wiring `KokoroVoices.presets`.
- `main.dart`: narrator/dialogue voice selections now persist to `SharedPreferences` and
  restore on app start (previously in-memory only, reset every launch).

**Performance:**
- `.select()` narrowing added for `audioStateProvider`/`progressProvider`/
  `downloadsProvider` watches in `reader_screen.dart` / `chapter_list_screen.dart` that
  were still watching whole objects.
- `global_mini_player.dart`: short-circuits to `SizedBox.shrink()` via
  `ModalRoute.isCurrent` when its route isn't the visible one — it's intentionally
  mounted in 3 places (shell + reader + chapter list) but only the visible one now
  subscribes/rebuilds.
- `reader_screen.dart`: `_itemKeys` (`GlobalKey` per paragraph) is now pruned to ~80
  entries around the active viewport instead of growing unbounded per chapter.
- `novel_list_screen.dart`: `CachedNetworkImage` covers now set `memCacheWidth`/
  `memCacheHeight` to the displayed size × device pixel ratio.

**Error handling:**
- `tts/remote_tts_engine.dart`: added a `connectivity_plus` gate — `isAvailable()`
  reflects real reachability, and `synthParagraph()` throws `TtsOfflineException`
  immediately when offline instead of waiting out a dio connect timeout.
- `audio_handler.dart`: wired `audio_session`'s `interruptionEventStream` (duck → lower
  volume and restore; pause/unknown → pause and resume only if *we* paused for it) and
  `becomingNoisyEventStream` (headphones unplugged → pause immediately).
- `audio_cache_manager.dart`: freshly-synthesized TTS output is now size-checked
  (>1024 bytes) before being marked `audioReceived = true`, mirroring the existing
  offline-file validation — a truncated/corrupt synth result fails instead of getting
  cached and played.

**Code quality / cleanup:**
- Removed dead no-ops `AudioCacheManager.setCurrentlyPlaying` / `setPlaybackSpeed` and
  their call sites in `audio_handler.dart` (preload buffer is character-based and was
  already independent of both).
- Removed unused `AudioCacheConfig.cacheExpiry` (never read; generation-based
  invalidation already covers correctness, window-based eviction already covers memory).
- `tts_model_manager.dart`: `_isComplete()` now also checks `voices.bin` (previously a
  model missing the speaker-embedding file could be adopted as "complete" and fail at
  synthesis time instead of at install time).
- `lib/services/tts/README.md` rewritten — no longer describes the engine as an
  unimplemented "Scaffold"; documents the actual wiring and provisioning flow.
- Added `TTS_ENGINE_RECOMMENDATION.md` — formal write-up confirming Kokoro/`sherpa_onnx`
  as the on-device engine (already implemented; this is documentation only).

---

## 2026-05-17 — Performance & loading state pass

**Performance (rebuild narrowing):**
- `reader_screen.dart`: `ref.watch(audioStateProvider)` → `.select((s) => (activeIndex, isThisChapter))` — excludes `isPlaying`/`isLoading`/`content`/`playbackSpeed` from triggering rebuilds. `downloadsProvider` → `.select(...)` deriving only `downloaded`/`downloading` booleans for this chapter.
- `chapter_list_screen.dart`: `progressProvider` and `lastPositionProvider` → `.select((m) => m[novel.slug])` — no longer rebuilds on other novels' changes.
- `global_mini_player.dart`: `audioHandlerProvider` → `ref.read` (singleton, never changes). `audioStateProvider` → `.select((s) => (currentIndex, content, chapter, novel))` — excludes `isPlaying`/`isLoading`.
- `novel_list_screen.dart`: Deduplicated `ref.watch(authProvider)` — single `user` local variable.

**Loading states:**
- `novel_list_screen.dart` (`_NovelCard`): `CachedNetworkImage` now shows a `CircularProgressIndicator` placeholder while the cover loads (was pop-in with no placeholder).
- `login_screen.dart`: `_submit()` wrapped in try/finally — `_submitting` always resets if an unexpected exception escapes (previously stayed `true` on unexpected throw).

**Bug fixes:**
- `audio_cache_manager.dart`: `_triggerPreload` now cancels the previous `_preloadTimer` before scheduling a new one — prevents overlapping preload work on rapid paragraph changes.
- `audio_cache_manager.dart`: `clearCache()` now cancels and nulls `_preloadTimer` before clearing the cache — previously a pending timer could fire after `clearCache` (e.g., on voice change) and re-populate the cache with stale paragraphs at incorrect indices using the new voices.

**Removed:**
- `reader_screen.dart`: Removed now-unused `_findDownload` method (download lookup moved into `downloadsProvider.select` closure).

## 2026-11-18 → 2026-11-21 — Build setup, library delete, double-skip fix, Hindi narration

- Build: local builds via `tool/install_personal.sh` (personal profile only, `adb install --user 0`); Homebrew `openjdk@17`; Flutter pinned to 3.41.9; Google Web client ID passed as `--dart-define`; Android OAuth client re-pointed to `com.speakingbooks.app` + local debug-keystore SHA-1. CI workflow `.github/workflows/build-apk.yml` added (throwaway signing key).
- `chapter_list_screen.dart`: novel delete moved from the library card to the ⋮ menu (owner only).
- `novel_list_screen.dart`: long-press multi-select + bulk delete; stops playback if the playing novel is deleted.
- `audio_handler.dart`: `shouldAutoAdvance()` + `_loadedIndex = null` at `playParagraph` entry — fixes skipping two paragraphs (10 → 12) after a stale `completed` event.
- Hindi narration: new `services/tts/hindi_voices.dart`; `AudioCacheManager` routes Devanagari paragraphs to the online engine with `hindiVoiceProvider`; `chapterTitleLine()` drops "Chapter N:" for Hindi titles; "Hindi voice" chips in the now-playing sheet; Hindi chapter downloads use the Hindi voice. Tests: `test/hindi_narration_test.dart`.
- Content: Hindi Valmiki Ramayana uploaded (653 chapters). Its EPUB was produced from a broken-encoding PDF by `../AudioBookPython/tools/pdf_text_repair/`.

## 2026-11-30 — Lumen phases 0–3 (branch design/lumen)
- New `lib/lumen/`: tokens/springs, settings + tiers (auto Full/Lite/Still from frame timings and reduce motion), aura colours from `/cover?w=160`, aura + orb shaders (`shaders/`, each with a painted fallback), loudness envelope (MP3 frame global_gain / WAV RMS, no decoding), PlaybackPulse (30 fps only while playing and watched), Voice Orb gestures, dock → full-player morph (root OverlayPortal), library orbit/hero, chapter light timeline, reader focus field + word light, login intro, liquid fill, constellation, synthesized sounds, Lumen Lab (`/lumen-lab`, debug only).
- Off by default: Profile → Appearance → "Lumen look (beta)". With it off, nothing in lib/lumen runs.
- Handler gained read-only getters (`position`, `duration`, `currentAudioUri`); playback logic untouched.
- New dep: sensors_plus (tilt). Tests: `test/lumen_test.dart`, `test/lumen_widgets_test.dart` (173 total).
