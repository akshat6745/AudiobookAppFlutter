# Code Index — audiobook-app-flutter

One line per file, so you can open the right file first. Line counts are as of
2026-11-21. For architecture and invariants read `CONTEXT.md` first.

## Where to look for…

| Task | Start here |
|---|---|
| Playback bugs (pause/resume, auto-advance, interruptions, headset buttons) | `lib/services/audio_handler.dart` (+ `test/audio_interruption_test.dart`) |
| Chapter loading, next chapter, title line, remote next/prev | `lib/providers/playback_coordinator.dart` |
| Audio fetching, caching, preload, which TTS engine/voice a paragraph uses | `lib/services/audio_cache_manager.dart` |
| Hindi (Devanagari) narration | `lib/services/tts/hindi_voices.dart`, `audio_cache_manager.dart` (`_loadInternal` step 2) |
| Voice settings UI (narrator / dialogue / Hindi) | `lib/widgets/now_playing_modal.dart`, `voice_picker.dart` (Kokoro), `online_voice_picker.dart` (edge-tts) |
| Online vs on-device engine choice | `lib/providers/tts_engine_provider.dart`, `lib/widgets/tts_mode_selector.dart` |
| Library list, upload EPUB, multi-select bulk delete | `lib/screens/novel_list_screen.dart` |
| Single-novel delete (⋮ menu), chapter list, downloads trigger | `lib/screens/chapter_list_screen.dart` |
| Reader view, paragraph tap-to-play, follow-playing | `lib/screens/reader_screen.dart` |
| Login, Google sign-in, session restore, 401 handling | `lib/providers/auth_providers.dart`, `lib/services/google_auth_service.dart`, `auth_interceptor.dart`, `session_store.dart` |
| Backend URL / HTTP client | `lib/services/api_client.dart` |
| Offline downloads | `lib/services/download_service.dart`, `offline_content_service.dart`, `lib/providers/download_providers.dart` |
| Persisted preferences (keys) | `lib/services/storage.dart` (`StorageKeys`) |
| Build + install to the personal Android profile | `tool/install_personal.sh` |

## lib/

| File | Lines | Contents |
|---|---|---|
| `main.dart` | 251 | App entry: builds the single `AudioCacheManager` + `AudiobookHandler`, provider overrides, restores voice prefs (incl. Hindi), reconciles voices with the active engine |
| `router.dart` | 88 | go_router routes; `ReaderArgs` passed via `state.extra` |
| **models/** | | |
| `models/chapter.dart` | 61 | `Chapter`, `ChapterListResponse`, `ChapterContent` |
| `models/downloaded_chapter.dart` | 184 | Download records + status + file layout |
| `models/novel.dart` | 76 | `Novel` (incl. `isOwner`), `NovelUploadResponse` |
| `models/online_voice.dart` | 52 | edge-tts voice from backend `/tts-voices` |
| `models/paragraph_audio.dart` | 46 | `ParagraphAudioData`, `AudioCacheConfig` (preload thresholds) |
| `models/user_progress.dart` | 19 | Reading progress DTO |
| **providers/** | | |
| `providers/audio_providers.dart` | 113 | Voice providers (`narratorVoiceProvider`, `dialogueVoiceProvider`, `hindiVoiceProvider`), `audioStateProvider`, injected cache/handler providers |
| `providers/playback_coordinator.dart` | 318 | Glue between UI, handler and cache: `loadChapter`, `playParagraph`, auto-advance across chapters, title line (`chapterTitleLine`) |
| `providers/auth_providers.dart` | 199 | `AuthNotifier` (password + Google sign-in, session restore) |
| `providers/download_providers.dart` | 77 | Downloads list state |
| `providers/last_position_provider.dart` | 80 | Last paragraph per novel/chapter |
| `providers/progress_providers.dart` | 127 | novelSlug → last chapter, throttled server refresh |
| `providers/online_voices_provider.dart` | 12 | Fetches the edge-tts catalog |
| `providers/tts_engine_provider.dart` | 131 | Kokoro model manager/paths, remote engine, `activeTtsEngineProvider` |
| `providers/tts_model_download_provider.dart` | 93 | Kokoro model download progress |
| `providers/voice_preferences_provider.dart` | 90 | Favorite/recent voice ids |
| **screens/** | | |
| `screens/novel_list_screen.dart` | 555 | Library: search, upload EPUB, long-press multi-select + bulk delete (`_SelectionBar`) |
| `screens/chapter_list_screen.dart` | 394 | Paginated chapters, continue-reading card, ⋮ → delete novel (owner only), start download |
| `screens/reader_screen.dart` | 619 | Paragraph reader, tap to play, follow playing paragraph, download button |
| `screens/downloads_screen.dart` | 207 | Downloaded chapters |
| `screens/login_screen.dart` / `register_screen.dart` | 196 / 112 | Auth screens |
| `screens/profile_screen.dart` | 191 | Account, link Google, delete account, TTS settings tiles |
| `screens/main_shell.dart` | 65 | Bottom-tab shell |
| **services/** | | |
| `services/audio_handler.dart` | 679 | `AudiobookHandler`: just_audio + audio_service, interruptions, `isNearParagraphEnd`, `shouldAutoAdvance`, `decideInterruptionResume` |
| `services/audio_cache_manager.dart` | 615 | Per-paragraph audio: saved R2 audio → offline files → TTS engine; preload pump; generation counter; Hindi routing |
| `services/api_client.dart` | 55 | dio client, `apiBaseUrl` (GCE backend) |
| `services/auth_interceptor.dart` | 72 | Adds token; signs out only on session-rejecting 401s |
| `services/google_auth_service.dart` | 142 | Google sign-in; `GOOGLE_SERVER_CLIENT_ID` comes from `--dart-define` |
| `services/session_store.dart` | 74 | Secure-storage session |
| `services/novel_api.dart` | 66 | Novels list, upload EPUB (multipart), delete novel |
| `services/chapter_api.dart` / `download_api.dart` / `user_api.dart` / `tts_api.dart` | 31 / 19 / 126 / 39 | Thin endpoint wrappers |
| `services/download_service.dart` | 189 | Offline chapter downloads (text; audio synthesized locally) |
| `services/offline_content_service.dart` | 118 | Reads downloaded content/audio from disk |
| `services/saved_chapter_audio.dart` | 250 | Pre-rendered StyleTTS audio in R2 |
| `services/storage.dart` | 38 | SharedPreferences wrapper + `StorageKeys` |
| `services/tts/tts_engine.dart` | 50 | `TtsEngine` interface, `TtsAudio`, `TtsOfflineException` |
| `services/tts/remote_tts_engine.dart` | 46 | Online engine → backend `POST /tts-dual-voice` (MP3) |
| `services/tts/sherpa_onnx_tts_engine.dart` | 310 | On-device Kokoro (WAV) in a worker isolate |
| `services/tts/tts_model_manager.dart` | 222 | Download/extract/locate the Kokoro model |
| `services/tts/kokoro_voices.dart` | 184 | Kokoro catalog — English-only `kokoro-en-v0_19` (28 voices) |
| `services/tts/hindi_voices.dart` | 45 | Hindi voices (Swara/Madhur), `isMostlyDevanagari`, `chapterTitleLine` |
| `services/tts/dual_voice_segmenter.dart` | 57 | Narration vs quoted-dialogue split (on-device engine) |
| `services/tts/wav_encoder.dart` | 59 | PCM → WAV, fades |
| **widgets/** | | |
| `widgets/now_playing_modal.dart` | 531 | Playback sheet: speed, presets, engine mode, narrator/dialogue/Hindi voice chips |
| `widgets/voice_picker.dart` | 481 | Kokoro voice picker (favorites/recents) |
| `widgets/online_voice_picker.dart` | 483 | edge-tts voice picker (backend list is English-only) |
| `widgets/global_mini_player.dart` | 170 | Mini player (mounted per route on purpose — see CONTEXT.md) |
| `widgets/library_order.dart` | 160 | Library sort (kept on the phone) and filter: `arrangeLibrary`, `LibraryOrderButton` |
| `widgets/tts_mode_selector.dart`, `tts_model_download_tile.dart` | 87 / 63 | Online/offline engine controls |
| `widgets/chapter_list/*` | ~450 | Chapter tile, list body, pagination, jump-to-page, continue-reading card |
| `widget/audiobook_home_widget.dart` | 49 | Android home-screen widget bridge |
| `theme/app_theme.dart` | 47 | Colors/theme |

## test/ (125 tests, `flutter test`)

`audio_interruption_test` (handler decisions incl. `shouldAutoAdvance`), `audio_cache_preload_test`,
`hindi_narration_test`, `auth_google_test`, `google_auth_service_test`, `auth_interceptor_test`,
`novel_upload_test`, `saved_chapter_audio_test`, `dual_voice_segmenter_test`, `kokoro_voices_test`,
`tts_model_paths_test`, `voice_preferences_provider_test`, `wav_encoder_test`.

## Other folders

- `tool/install_personal.sh` — build release APK (Google client ID read from `../AudioBookPython/.env`) and install to Android user 0 only.
- `.github/workflows/build-apk.yml` — CI APK build on pushes to `play-launch-icon-appid` (Flutter 3.41.x). CI builds are signed with a throwaway key, so Google sign-in won't work in them.
- `android/` — `applicationId com.speakingbooks.app`; release falls back to debug signing when `android/key.properties` is absent.
