# Session handoff: build the AI features

Written 2026-12-01 at the end of the Lumen redesign session. Read this, then
`docs/AI_FEATURES_PLAN.md` (the build plan) and `docs/DESIGN_2100.md` §7 (the
product and cost reasoning behind it).

## The task

Implement `docs/AI_FEATURES_PLAN.md`, steps 1 to 5, in the plan's order:

1. Foundation: schema, provider interface, budget guard, job loop.
2. Chapter insights and the "Previously…" recap.
3. Ask the book.
4. Character voices.
5. Ambient soundscape.

Step 6 (switching on paid models) is a set of triggers and a config change,
not code to write now.

Each step should work on its own and run at $0 on the Workers AI free tier.
Every step sits behind the server flag `AI_FEATURES=recap,ask,voices,ambience`.

## Repositories and branches

| What | Path | Branch | State |
|---|---|---|---|
| Backend (**this is what production runs**) | `../AudioBookPython-progress` (a git worktree) | `progress-paragraph`, tracking `origin/r2-player-api` | Clean; same as production |
| Backend (old checkout) | `../AudioBookPython` | `student-tts-r2-worker` | **Not deployed. Don't build on it.** It does hold the `.env` the tools read. |
| App (Flutter) | `.` (`AudiobookAppFlutter`) | `design/lumen` | Local commits only, not pushed. Includes the Lumen UI. |
| Website | `../audiobook-web` | `main` deploys to Netlify | Not part of this task unless asked |

Do backend work in the worktree. Keep each step's commits separate.

## Hard rules (from the user)

- **Commits:** commit locally whenever useful.
- **Push and deploy:** push, deploy, or run a migration on the production D1 database only after the user says OK.
- **Secrets:**
  - They live in `.env` files. Never print or commit them.
  - The token currently in `CF_API_TOKEN` has D1 and R2 rights. Workers AI must be added to it in the Cloudflare dashboard, and **the user has to do that**.
  - The paid provider stays off: `AI_MONTHLY_BUDGET_USD=0`.
  - There is no `ANTHROPIC_API_KEY` yet.
- **Answers:** short and direct, with one recommendation instead of a list of options.
- **No subagents** unless the user asks for them.
- **No local models:**
  - The server is an e2-micro with 969 MB of RAM.
  - The Mac has 16 GB and has frozen near its memory limit before.
  - All model calls go out over HTTP.
- **The phone:**
  - Install builds only to the personal profile: `adb install -r --user 0 …`.
  - The user often has the phone in hand. Ask before driving it with adb taps; their touches mix with yours.

## Backend facts you'll need

- **App setup:**
  - `app/main.py` defines `lifespan` at line ~48; start the AI job loop there.
  - Routers are registered around line ~101. Add an `app/api/ai.py` router.
- **D1 access:**
  - `app/services/cloudflare_service.py` has `D1Client.query/execute`, called over the Cloudflare REST API with `CF_ACCOUNT_ID` / `CF_API_TOKEN`.
  - Workers AI uses the same API: `POST /accounts/{id}/ai/run/@cf/meta/llama-3.1-8b-instruct`.
- **Chapter text:** `get_chapter_paragraphs(r2_key)` in the same file. The key comes from `chapters.r2_content_path` in D1.
- **Progress:** `POST /user/progress` is in `app/api/user.py:365`.
  - Hook the look-ahead enqueue there: `INSERT OR IGNORE` jobs for chapters N to N+3.
  - The server knows each user's `lastChapterRead` and paragraph. That is what keeps the recap and Ask free of spoilers.
- **Migrations:**
  - SQL files live in `sql/` and are named `add_<feature>.sql`. Use `sql/add_ai.sql`, not the plan's `0005_ai.sql`.
  - wrangler isn't logged in. Apply migrations through the D1 HTTP API using `CF_ACCOUNT_ID`, `CF_API_TOKEN` and `D1_DATABASE_ID` from `../AudioBookPython/.env`, and only after the user's OK.
- **Workers:** gunicorn runs several, so claim each job with one lease query (`UPDATE … WHERE status='queued' OR leased_until < now RETURNING …`).
- **Tests:** they are in `tests/`; run them with `pytest`. Use a fake provider, so no test makes a real model call. The quality eval is opt-in: `pytest -m ai_eval`.
- **Deploying** (only after OK):
  - Ship `git archive HEAD` to the VM.
  - SSH as `aaggarwal@audiobook-api` and use the release in `/home/aaggarwal/release`.
  - **Keep the server's own `.env`**; it has prod-only keys. Don't run `scripts/gce/deploy.sh` as-is, because it overwrites that `.env`.
  - Then run `sudo DOMAIN=34.3.108.45.sslip.io docker compose -f docker-compose.prod.yml up -d --build`.
  - The gcloud CLI uses its own config: `CLOUDSDK_CONFIG=~/.config/gcloud-audiobook`.
  - Production URL: https://34.3.108.45.sslip.io

## App facts you'll need

Read `CLAUDE.md` and `.ai-context/CONTEXT.md` first. These are the rules most
likely to bite:

- **Paragraph index:** the app's list starts with the title line, so `content[0]` is the title. Offline audio for paragraph k ≥ 1 is `{k-1}.mp3`. Any `paragraph_index` coming from the backend must be mapped (backend index + 1 = app index).
- **Voices:** voice changes must go through `AudioCacheManager.updateVoices`. Character voices (step 4) must be part of each paragraph's cache key and must never change the shared voice fields.
- **Progress:** it is kept only on the server, never stored in the app.
- **Two looks:** the app has two UIs. Lamplight is the default; Lumen is a beta toggled by `LumenSettings.enabled` and lives in `lib/lumen/`. AI features need an entry point in both.

### Where the AI UI plugs in

- **"Previously…" recap chip:**
  - Lumen: the library hero (`_Hero` in `lib/lumen/lumen_library.dart`) and the chip row of the full player (`_FullPlayer` in `lib/lumen/lumen_dock.dart`).
  - Lamplight: the resume card in `lib/screens/novel_list_screen.dart` and `lib/widgets/now_playing_modal.dart`.
- **Ask sheet:**
  - Opened from a full-player chip and from the book page (`lib/widgets/chapter_list/book_header.dart`).
  - In Lumen, open sheets with `LumenNav.navContext`. The Lumen dock sits above the router, so `context` there has no Navigator. Copy the pattern of `showVoicesSheet` in `now_playing_modal.dart`.
- **"Character voices" toggle:**
  - Goes in `showVoicesSheet` (`now_playing_modal.dart`).
  - The per-book override goes beside the existing book voices (`book_voices_provider.dart`).
- **Ambience:**
  - Play it on a second `just_audio` player with `handleAudioSessionActivation: false`, like `LumenSounds` in `lib/lumen/lumen_fx.dart`.
  - Keep it off by default, at −24 dB under the narration.

### Lumen design rules, if you add Lumen UI

- **Colours:** dark glass (`LumenGlass`) with ink text (`LumenColors`). The only colour comes from the book's aura. No amber.
- **Animation clock:** any animation runs on the shared clock `FramePacer` in `lumen_fx.dart`, capped at 30 fps. Never a free-running `Ticker`.
- **No per-frame blur:** no blur or text shadow on anything that redraws every frame.
- **Play state:** use `steadyNarratingProvider` (in `lib/lumen/playback_pulse.dart`) to know whether narration is playing. Raw `isPlaying` flickers between paragraphs.

### Commands

- **Check and test:** `flutter analyze`, then `flutter test` (180 pass).
- **Profile build** (from the app folder):

```
export JAVA_HOME="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
CLIENT_ID=$(grep '^GOOGLE_CLIENT_ID=' ../AudioBookPython/.env | cut -d= -f2- | tr -d '"'"'"' \r')
flutter build apk --profile --dart-define=GOOGLE_SERVER_CLIENT_ID="$CLIENT_ID"
adb install -r --user 0 build/app/outputs/flutter-apk/app-profile.apk
```

- **Production build:** `zsh tool/install_personal.sh` does a release build and installs it.

## Decisions already made (don't re-open)

- **Default model:** Workers AI `@cf/meta/llama-3.1-8b-instruct`, free up to 10k neurons a day, with a cap of `AI_DAILY_NEURON_CAP=9000`.
- **Paid model:** Claude Haiku 5.5, only once a step 6 trigger fires. Use the official `anthropic` SDK, and the Batch API for backfill.
- **Gemini's free tier is excluded,** because it trains on the data.
- **AI runs once per chapter,** never once per listener. Only Ask makes a call per user, and it has a cache, a glossary shortcut and a quota of 10 a day.
- **Chapters are queued lazily** as readers approach them (N to N+3). Uploads queue nothing.
- **Spoiler safety** is the server's job, based on `lastChapterRead`.
- **Before step 4,** hand-label 20 chapters from 3 books into `tests/ai_eval/`. **The user has to help pick the books and check the labels.**

## Things the user must do

1. Add the Workers AI permission to the Cloudflare API token, then update `CF_API_TOKEN` in the server's `.env` if it's a new token.
2. Approve each production step: the D1 migration, the deploy, and enabling `AI_FEATURES`.
3. Help with the 20-chapter eval set before step 4.
4. For step 5, choose (or approve) 12 CC0 ambience loops, which get uploaded to R2 at `ambience/{mood}.ogg`.

## Still open from the Lumen session

These aren't part of the AI task, but don't break them:

- The `design/lumen` branch has not been pushed.
- The reader's recenter fix (`_scrollToActive` in `reader_screen.dart`) hasn't been checked on the phone yet.

---

# Earlier handoff: the original Flutter port (kept for history)


## Why this project exists

This is a **Flutter rewrite** of the React Native app at
`/Users/aaggarwal/Desktop/Projects/audiobook-mobile`.

The RN app's core audio flow works, but **Android notification Play/Pause/Next/Previous
controls are unreliable** under React Native's New Architecture (Fabric). Root cause:
`react-native-track-player` v4.1.2's event/state propagation breaks in subtle ways with
the new renderer — `playback-state` and `playback-queue-ended` events don't fire
reliably, which forced a 500ms `getProgress()` polling workaround and multiple
`isTransitioning` / `suppressPauseEvents` / `operationLock` flags that still miss
events. We tried twice to fix it in RN (including a full refactor to a `GlobalAudioState`
singleton) — still broken.

This Flutter rewrite uses **`just_audio` + `audio_service`**, which drives Android
MediaSession natively and fires `playerStateStream` events reliably. No polling hack
needed.

Full feature spec + migration rationale: see `FEATURES.md` in this directory.

## Architecture

| Layer | Package |
|-------|---------|
| Audio playback | `just_audio` |
| Notification / lock-screen MediaSession | `audio_service` |
| State management | `flutter_riverpod` |
| HTTP | `dio` |
| Navigation | `go_router` (ShellRoute with bottom nav + persistent mini player) |
| Persisted KV | `shared_preferences` |
| Secure KV | `flutter_secure_storage` |
| File system | `path_provider` + `dart:io` |
| Image cache | `cached_network_image` |
| Deep links | `app_links` |
| Home widget (deferred) | `home_widget` |

Backend API: `https://audiobook-python.onrender.com` — unchanged from the RN app.
All endpoints documented in `FEATURES.md` §2.

## Folder layout

```
lib/
├── main.dart                        AudioService.init + ProviderScope
├── router.dart                      go_router config
├── theme/app_theme.dart
├── models/                          novel, chapter, downloaded_chapter, paragraph_audio, user_progress
├── services/
│   ├── api_client.dart              dio base
│   ├── novel_api.dart / chapter_api.dart / tts_api.dart / user_api.dart / download_api.dart
│   ├── audio_handler.dart           AudiobookHandler extends BaseAudioHandler — the player
│   ├── audio_cache_manager.dart     port of RN preload strategy
│   ├── offline_content_service.dart
│   ├── download_service.dart
│   └── storage.dart                 SharedPreferences wrapper + key constants
├── providers/
│   ├── audio_providers.dart         audioHandler/audioCache/audioState
│   ├── playback_coordinator.dart    high-level playback orchestration
│   ├── auth_providers.dart          login/register/logout via secure storage
│   ├── download_providers.dart
│   └── progress_providers.dart
├── screens/                         login, register, main_shell, novel_list, chapter_list, reader, downloads, profile
└── widgets/global_mini_player.dart
```

## Key invariants (carried over from RN)

1. **Paragraph index mapping:** `content[0]` is the chapter title (client-side
   prepended as `"Chapter {N}: {Title}"`). Paragraph index `k ≥ 1` maps to the
   backend's paragraph `k-1`. Offline audio files: `title.mp3` for index 0,
   `{k-1}.mp3` for index k ≥ 1.

2. **Download layout:** `${ApplicationDocumentsDirectory}/downloads/{downloadId}/`
   containing `content.json`, `title.mp3`, `0.mp3`…`{N-1}.mp3`.

3. **Preload strategy** (ported to `audio_cache_manager.dart`):
   - Ultra-priority: immediate-next paragraph fires zero-delay fire-and-forget.
   - Speed-adaptive: distance = `maxPreloadDistance * min(speed, 2.5)`, delay = 0ms for speed ≥ 1.5.
   - Character threshold: keep loading until `Σ chars ≥ preloadCharacterThreshold` (default 3000).
   - Eviction: keep indices in `[currentIndex - 3, currentIndex + maxPreloadDistance]`; delete older files from disk.

4. **Offline-first lookup** in cache manager: in-memory → in-flight request → downloaded files on disk (indexed by `{paragraphIndex == 0 ? titleAudio : paragraphAudios[paragraphIndex-1]}`) → TTS API call.

5. **Voice change invalidates entire cache** (mem + disk TTS temp files).

## Current state

| Status | Item |
|--------|------|
| ✅ | `flutter analyze` — 0 errors, only style infos |
| ✅ | `flutter build apk --debug` — succeeded, APK at `build/app/outputs/flutter-apk/app-debug.apk` (~161MB debug) |
| ✅ | `flutter install --debug` — installed to connected emulator |
| ❓ | **Not yet tested on a real device** with actual playback + notification controls |
| ❌ | Home widget (Android `home_widget` + XML layout) — deferred to v2 |
| ❌ | Release APK build / iOS config (never attempted) |
| ❌ | No unit or widget tests written |

## What's next

1. **Manual test on device/emulator** — the whole point of this rewrite. Verify:
   - Login with demo/demo works (offline fallback in `auth_providers.dart`).
   - Novel list loads + tap opens chapters.
   - Tap a paragraph → plays, active-paragraph highlight moves, auto-scrolls.
   - Auto-advance between paragraphs (should be gap-less).
   - Auto-advance to next chapter at end.
   - **Notification shade Play/Pause/Next/Previous actually work** (this is the whole reason we rewrote).
   - Speed change from bottom-sheet settings takes effect live.
   - Download a chapter; play it offline (kill wifi).

2. **Fix anything that surfaces during device testing.**

3. **Home widget** (later) — `home_widget` package, XML layout in `android/app/src/main/res/layout/widget_layout.xml`, `AudiobookWidgetProvider.kt`. RN version had play/pause/next/prev/speed controls.

4. **iOS config** — `ios/Runner/Info.plist` needs `UIBackgroundModes` entry (`audio`) for background playback; `audio_service` README has the exact config.

5. **Release build** (`flutter build apk --release`) when ready for real users.

## Files to look at first

- `FEATURES.md` — full technical spec (16 sections: architecture, API, models, audio engine, cache strategy, download layout, lifecycle, etc.)
- `lib/services/audio_handler.dart` — the most important file; drives `just_audio` and publishes MediaSession state.
- `lib/services/audio_cache_manager.dart` — the preload engine.
- `lib/providers/playback_coordinator.dart` — glue between UI and handler (auto-advance logic lives here).
- `lib/main.dart` — `AudioService.init` + Riverpod overrides.

## Important gotcha

`audioHandlerProvider` throws `UnimplementedError` if accessed before `main.dart` overrides it in `ProviderScope`. This is intentional — the handler is created asynchronously via `AudioService.init()` and injected once ready. If you add a new provider that depends on the handler, it's fine — just don't read it inside `main()` before `AudioService.init()` resolves.

## Build / run commands

```sh
# From this directory:
flutter pub get
flutter analyze
flutter run                       # debug with hot reload (best for dev)
flutter build apk --debug         # produces build/app/outputs/flutter-apk/app-debug.apk
flutter install --debug           # installs the debug APK to connected device
flutter build apk --release       # smaller APK (20-30MB), use when shipping
```

## Original RN project for reference

`/Users/aaggarwal/Desktop/Projects/audiobook-mobile` — the React Native app we ported
from. If behavior differs from expectation, check there for the "source of truth"
logic, especially:
- `src/services/AudioCacheManager.ts` — the preload algorithm we copied.
- `src/services/downloadService.ts` — download / validation / resume logic.
- `src/services/api.ts` — API endpoint list.
- `src/context/AudioContext.tsx` — RN equivalent of `PlaybackCoordinator`.
