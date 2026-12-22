# Speaking Books — "Lumen" design plan (the 2100 look)

> Superseded on 2026-12-22 by `design/CALM_DIRECTION.md`. The aura, orb, glass, tilt and
> other effects below were removed from the app; kept for history.

Goal: an app that feels like it was made decades from now, without becoming
hard to read or listen with. Today's app uses "Lamplight" (warm, editorial,
see `PRODUCT_AUDIT.md`). Lumen keeps its calm reading surface and changes
everything around it.

**The idea in one line:** *the story becomes light.* The book you're on
tints the whole app, the narrator's voice is a living orb, and the paragraph
being read glows into focus while everything else fades back.

What makes something look like it's from the future is not more chrome.
It is surfaces that behave like physical materials (glass that bends light,
light that pools and breathes), interfaces that respond to *you* (your voice,
your tilt, your touch) and almost no visible UI until you need it. Everything
below is built on that.

---

## 1. Design principles

1. **Reading is sacred.** Effects live around the text, never on it. Body
   text is always sharp, high contrast and stays still.
2. **One light source.** Every screen is lit by the current book: its cover
   colours drive the ambient light, glass tints and accents. Change the book
   and the whole app changes mood.
3. **Material, not decoration.** No gradients pasted on cards. Surfaces are
   liquid glass that refracts what's behind it. Light is emitted, not painted.
4. **Alive, but quiet.** Things move only when they mean something: the voice
   is speaking, you touched something, or the state changed. An idle app is
   perfectly still (and uses no battery).
5. **Physical motion.** Everything moves on springs with mass. Nothing snaps,
   fades linearly or slides on a timer.
6. **Invisible until needed.** Controls appear when your hand does. While you
   listen, the screen is mostly the story.

---

## 2. Visual language

### Colour: "book light"
- Base: true black `#000000` (OLED saves battery; light seems to come out of the screen).
- Ink: `#F4F1EA` for text, at 92% / 64% / 38% opacity for the hierarchy.
- **Aura:** 3 colours pulled from the current cover (dominant, vibrant, muted),
  shifted to be luminous on black. They feed the ambient field, glass tint,
  progress light and the orb. Fallback aura (no cover): Lamplight amber
  `#E8B66B`, ember `#E09A6E`, deep violet `#3B2A5C`.
- Semantic colours stay fixed (error, success) so meaning never depends on the book.
- Contrast: text over any aura is checked at runtime (≥ 4.5:1). If a cover is
  too bright, the aura is dimmed, not the text.

### Materials
| Material | What it is | Where |
|---|---|---|
| **Liquid glass** | Real refraction of what's behind it (shader), a thin bright rim, a faint colour split at the edges, tinted by the aura | Dock, sheets, player, cards' hover state |
| **Aura field** | Slow, volumetric light (noise-driven), like light through water | Behind every screen |
| **Emissive light** | Text or lines that give off light (bloom) | Active paragraph, progress, orb |
| **Matte black** | Plain black, no effects | The reading column |

### Typography
- **Reading:** a variable serif with optical sizes (Literata or Newsreader,
  bundled). Defaults 18/1.7, user-adjustable as today.
- **Interface:** a variable grotesk with a wide axis (e.g. "Mona Sans" /
  "Inter Display"). Headings use tight tracking and large optical size;
  labels use small caps with wide tracking.
- **Kinetic type:** the variable weight axis animates. The book title
  "inhales" (weight 400→600) when narration starts; numbers count with
  rolling digits.

### Iconography and shape
- Thin 1.5 px line icons that become filled light when active.
- Continuous-curvature corners (squircles). Radius scale 12 / 20 / 32 / pill.
- No dividers: separation comes from light and depth.

### Motion tokens
| Token | Spring | Use |
|---|---|---|
| `snap` | stiffness 700, damping 38 | presses, toggles |
| `glide` | 300 / 30 | panels, page transitions |
| `float` | 120 / 18 | ambient, orb, parallax |
| `morph` | 400 / 34 | shared-element morphs (mini → full player) |

All motion goes through these four. Under "reduce motion" every spring
becomes a 150 ms fade, and ambient motion stops.

---

## 3. Signature components

### 3.1 The Voice Orb (the player)
The heart of the app. It replaces the play button and the progress bar.
- A sphere of light rendered by a shader (noise + fresnel rim), tinted by the aura.
- **It breathes with the narrator's voice:** surface turbulence and glow
  follow the audio loudness in real time (see §6 for how).
- **Gestures:** tap = play/pause. Drag around its rim = scrub through the
  chapter (a light trail shows position, with haptic ticks at paragraphs).
  Pinch = speed (0.75×–3×, with a haptic detent at 1×). Long-press = sleep
  timer ring. Swipe left or right = previous or next paragraph.
- Paused: the orb cools, dims and holds still. Loading: it slowly gathers
  light from the edges.

### 3.2 The Dock
One floating liquid-glass capsule at the bottom replaces the tab bar and the
mini player.
- Idle: three glyphs (Library, Downloads, You) and a tiny orb if something is playing.
- Something playing: the capsule widens. It shows the cover sliver, title and
  live orb, and the tabs collapse to a single "⋯".
- **Morph:** dragging the dock up morphs it, as one continuous shape, into the
  full player. No page transition and no modal.

### 3.3 Aura field
- A full-screen fragment shader: two layers of slow domain-warped noise at
  about 1/4 resolution, upscaled and blurred, coloured by the aura.
- Reacts gently: brighter while narrating, slight drift with device tilt, and
  a ripple from where you touch.
- Budget: ≤ 2 ms per frame on a mid-range phone. It renders at 30 fps
  (reading never needs more) and stops entirely when the app is idle,
  backgrounded or in battery saver.

---

## 4. Screens

### 4.1 Library: "orbit"
- **Hero:** the book you're listening to floats as a large 3D cover (tilt
  parallax from the gyroscope, glass reflection sweeping across with the tilt)
  above its orb. One line beneath it: "Chapter 12 · 18 min left". Tap the orb
  to resume.
- **Continue listening:** the other in-progress books on a curved orbit
  behind the hero. Swipe to rotate them in 3D; the aura re-tints as each one
  comes to the front.
- **All books:** a calm 3-column grid on glass tiles. A long-press lifts a
  cover into a 3D flip showing the description and progress.
- **Search:** pull down anywhere and a glass search field condenses out of the
  aura. It searches titles, authors *and* your saved passages.

### 4.2 Book page
- The cover fills the top half, dissolving into the aura at its bottom edge.
- The title sets in large display type with a variable-weight reveal.
- The primary action is the orb ("Resume · Chapter 12").
- **Chapters as a timeline of light:** a vertical line glows up to where you
  are. Finished chapters are bright dots, the current one pulses, and
  downloaded ones have a small solid ring.

### 4.3 Reader: "focus field"
- The reading column is matte black and fully readable, as now.
- **The active paragraph is in focus:** full brightness and a soft emissive
  glow, and words light up as they're spoken (the same "ink" as the website,
  timed to the audio).
- **Everything else recedes:** paragraphs above and below fade to 45% and pick
  up a 0.5 px depth blur that grows with distance. Scrolling away from the
  narration shows a small orb chip, "Back to voice ↓".
- Long-press a paragraph: it lifts on glass with Save, Share as an image and
  Listen from here (as today).
- Tilt, touch ripples and the aura are **off** inside the reader body. Only
  the margins carry light.

### 4.4 Full player (morphed from the dock)
- Huge orb centre stage, with the cover reflected in it.
- The paragraph currently spoken sits above in large serif type, words
  lighting as they're read.
- Below: chapter "light trail" (scrub), speed, voices, sleep timer as glass
  chips. Voices: a carousel of voice orbs, each a different colour and
  texture; press and hold one to preview that voice.

### 4.5 Downloads and Profile
- Downloads: books as glass tiles whose fill level is the downloaded share
  (liquid fill animation as chapters land).
- Profile: your avatar ringed with a "listening constellation", one star per
  book finished. Settings are plain, readable lists on glass. No effects in
  forms.

### 4.6 Login
- First impression: the aura forms the app's logo out of drifting light, then
  condenses into the sign-in card. "Continue with Google" is the primary
  action.

---

## 5. Sensory layer
- **Haptics vocabulary** (short, distinct): `tick` (paragraph boundary while
  scrubbing), `detent` (1× speed, timer presets), `land` (orb press),
  `bloom` (chapter finished: a soft rising pattern). Android
  `HapticFeedback` plus the vibration API for patterns. Off with system
  haptics off.
- **Sound:** optional, off by default: a soft glass "tink" when saving a
  passage and an airy swell at a chapter end. Never over narration.
- **Tilt:** gyroscope parallax on covers and the aura (max 6°), disabled in
  the reader body and under reduce motion.

---

## 6. How it's built (Flutter)

| Need | Approach |
|---|---|
| Shaders (aura, orb, glass refraction, bloom) | Flutter `FragmentProgram` with GLSL `.frag` files in `shaders/` (Impeller on Android). Glass = `BackdropFilter` blur + a refraction shader sampling the snapshot. |
| Aura colours from covers | `palette_generator` (or a small k-means in an isolate) on the 160 px WebP thumbnail (`/cover?w=160`), cached per book. |
| Orb reacting to the voice | Precompute a loudness envelope per paragraph from the MP3 when it's cached: decode → RMS every 50 ms → about 200 bytes per paragraph. During playback, read the envelope at `position`. No live FFT needed, so it's cheap and works offline. |
| Word-by-word light | Proportional timing inside the paragraph (character share × audio duration), as on the website. Upgrade later to real word boundaries if the TTS backend returns them (edge-tts can). |
| Springs | `SpringSimulation` plus a small `LumenMotion` helper exposing the four tokens. |
| Dock → player morph | One `CustomMultiChildLayout` whose geometry is driven by a drag controller (not `Hero`), so it can stop mid-way. |
| Tilt | `sensors_plus` gyroscope, low-pass filtered, paused when off screen. |
| Fonts | Bundled variable fonts (no runtime download) with `FontVariation` animation. |

### Performance and battery budget (must pass on a mid-range phone)

> Planned (do with the next visual change): draw the playback animation (orb, voice light) at 20 fps instead of 30 while the screen isn't being touched, back to 30 during gestures — via `PlaybackPulse.fps` / the `FramePacer` divisor, woken by `lumenPointer`. Expected ~¼ less CPU while playing on screen; no effect screen-off.
- 60 fps scrolling with all effects on. ≤ 4 ms per frame across all shaders.
- Ambient effects run ≤ 30 fps and stop after 4 s without interaction or
  narration change. 0% GPU when idle.
- Memory: ≤ +40 MB over today. Shader textures at ≤ 1/4 resolution.
- **Three quality tiers**, picked automatically from frame timings and battery
  saver: *Full*, *Lite* (static aura, no refraction, orb without noise) and
  *Still* (reduce motion: no ambient motion at all).
- Verified with `flutter run --profile` + DevTools frame chart on the device,
  the same way the website was measured.

### Accessibility guardrails
- Text never animates position, and never sits on top of moving light without a matte backing.
- Every gesture on the orb has a button equivalent (TalkBack actions too).
- Contrast is checked per aura. Respects system font size up to 200%.

---

## 7. AI-native features (what makes it feel 2100, not just look it)

### The core trick: analyse each chapter once, share it with everyone
Almost all the AI work is about the *book*, not the *listener*. So one
background pass per chapter produces a small JSON record, stored in D1 and
reused by every user:

```
chapter_insights(novel_id, chapter_number, summary, characters[],
                 speakers[] /* who says each dialogue line */, mood_tags[],
                 model, prompt_version, created_at)
```

- **Lazy, just ahead of readers:** a chapter is analysed only when someone
  reaches the chapter before it. Most chapters of most books are never
  analysed, which matters for 2,000-chapter web novels.
- **Free retrieval:** paragraphs go into a SQLite full-text index (FTS5) in
  D1. Not a vector database: Cloudflare Vectorize's free tier holds only
  about one book.
- **Spoiler-safe by construction:** every per-user query is filtered to
  `chapter_number <= the user's lastChapterRead`.

### How each feature uses it
| Feature | Per-user AI calls | How |
|---|---|---|
| **"Previously…" recap** | **None** | Stitch the stored summaries of the last 1–2 chapters heard; narrate with the existing TTS and cache the audio. |
| **Character voices** | **None** | `speakers[]` maps each dialogue line to a character, and each character gets a stable voice (hash of name → voice pool). Needs the TTS endpoint to take per-line voices. |
| **Ambient soundscape** | **None** | `mood_tags` → a small library of CC0 loops (Freesound CC0) in R2, mixed quietly under narration. |
| **Ask the book** | 1 small call per question | 1) The character glossary answers "who is X?" with no AI call at all. 2) Otherwise FTS5 top passages (≤ heard chapter) + summaries → one short LLM answer. Answers are cached by (book, chapter bucket, normalised question), with a per-user daily quota. |

### Providers and when we start paying
Code talks to one `InsightsProvider` interface, so switching provider is a
config change. Each output row stores `model` + `prompt_version` for
re-generation.

| Stage | Provider | Cost | Limits |
|---|---|---|---|
| **Now (free)** | Cloudflare Workers AI (same account as D1/R2) | $0: 10,000 Neurons/day free | About 1–2 books analysed per day with a small model; quality is good for summaries, weaker for speaker attribution. The queue drains nightly and waits for the next day's quota. |
| **When it can't keep up** | Claude Haiku 5.5 via the **Batch API** (50% off) | ≈ $0.0006 per chapter (≈7k tokens in, 800 out at $0.05/$0.25 per M) → **≈ $0.03 per 60-chapter book, once** | Switch when the analysis backlog is over 1 day, or speaker attribution quality matters (character voices). |
| **Ask the book at scale** | Claude Haiku 5.5 (real-time) | ≈ $0.0004 per question (3k in, 200 out) → 10,000 questions ≈ $4 | Glossary and cache absorb repeat questions; the quota caps abuse. |

**When to spend:** set a monthly budget in config (start at $0). Turn on paid
analysis when the free queue falls behind. Paid Ask is the only cost that
grows with users, so it can sit behind a quota or a premium tier. Cost grows
with **books read**, not users, so 10× more listeners on the same books costs
almost nothing extra.

Free-tier caveats: Gemini's free API tier is a quality alternative, but
free-tier prompts may be used to train Google's models. That's fine for
public-domain books and not acceptable for users' private EPUB uploads, so it
stays out of the default path.

## 8. Roadmap

| Phase | Ships | Done when |
|---|---|---|
| **0 · Foundation** (≈1 week) | Lumen tokens (colour, type, motion), shader pipeline, aura colours from covers, quality tiers, a dev-only **Lumen Lab** screen with toggles (like the website's Effects panel) | Lab runs every effect on your phone at 60 fps; toggling tiers works |
| **1 · Signature** (≈2 weeks) | Aura field, liquid-glass dock, Voice Orb with gestures and loudness envelope, dock → player morph | You can play, pause, scrub, change speed and open the player only through the orb and dock |
| **2 · Screens** (≈2 weeks) | Library orbit + 3D hero, book page light timeline, reader focus field with word light, haptics | All current features still work; frame budget met on every screen |
| **3 · Polish** (≈1 week) | Tilt, login sequence, downloads liquid fill, profile constellation, sound (off by default) | Accessibility pass: TalkBack, 200% text, reduce motion |
| **4 · AI** | Insights pass + recap (free tier) → Ask the book (glossary + FTS) → character voices → soundscape. Build plan: `AI_FEATURES_PLAN.md` | Runs at $0 on the free tier; paid switch only after the backlog/budget trigger in §7 |

**Status (2026-11-30):** phases 0–3 are built behind the flag (`lib/lumen/`;
Profile → Appearance → "Lumen look (beta)"; Lab in debug builds). Not yet
measured on a phone. Deviations from this plan: glass is blur + rim (no
refraction shader yet); fonts are the platform serif/sans (no bundled
variable fonts); battery saver isn't read (the auto tier uses frame timings);
the library's long-press stays "select to delete", so no 3D flip.

Phases 1 and 2 swap in behind a feature flag, so Lamplight stays the default
until Lumen meets the budget. Then Lumen becomes the default and Lamplight
remains the *Lite* tier.

---

## 9. Risks
- **Gimmick fatigue.** Mitigation: principle 4 (still when idle) and the
  reading surface stays plain. Check after a week of real listening, not
  after one demo.
- **Older or low-end phones.** Mitigation: automatic tiers; *Lite* must look
  intentional, not broken.
- **Shader bugs on some GPUs (Impeller).** Mitigation: each shader has a
  non-shader fallback, used automatically if compilation fails.
- **Battery.** Mitigation: idle = 0% GPU, 30 fps ambient cap, OLED black.
