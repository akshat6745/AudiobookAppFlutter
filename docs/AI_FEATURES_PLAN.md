# AI features: implementation plan (Lumen phase 4)

The product decisions and the cost reasoning are in `DESIGN_2100.md` §7. This doc covers how to build it: tables, endpoints, the job loop, app changes, and the order to ship in. Every step ships on its own and runs at $0 until the budget switch in step 6.

**Rule that keeps it cheap:** AI runs once per *chapter*, never per listener. Every feature reads the stored result. Only "Ask the book" makes a call per user, and it has a cache and a daily quota.

---

## What already exists (and is reused)

| Need | Already there |
|---|---|
| Chapter text | R2, key in D1 `chapters.r2_content_path` (`app/services/cloudflare_service.py`: `get_chapter_paragraphs`) |
| D1 access from the API | `D1Client.query/execute` (`cloudflare_service.py`), with `CF_ACCOUNT_ID` / `CF_API_TOKEN` already in the server `.env` |
| Where each user is | Server-authoritative progress (`lastChapterRead` + paragraph). This is what makes spoiler safety free: the server already knows how far you are. |
| Background work | FastAPI `lifespan` in `app/main.py` |
| Narration of new text | `POST /tts-dual-voice` (the recap is just more paragraphs) |

Workers AI is called over the same Cloudflare REST API as D1 (`/accounts/{id}/ai/run/{model}`), so there is no new account, SDK or secret. The token needs the *Workers AI* permission added.

---

## 1 · Foundation: schema, provider, budget, jobs (≈2 days)

**D1 migration `0005_ai.sql`:**

```sql
CREATE TABLE chapter_insights (
  novel_id TEXT NOT NULL, chapter_number INTEGER NOT NULL,
  summary TEXT NOT NULL,              -- ≤ 80 words, no spoilers past this chapter
  characters TEXT NOT NULL,           -- JSON [{name, aliases[], role, voice_hint}]
  speakers TEXT NOT NULL,             -- JSON {paragraph_index: name} (quoted lines only)
  mood_tags TEXT NOT NULL,            -- JSON, from a fixed list of 12 (step 5)
  model TEXT NOT NULL, prompt_version INTEGER NOT NULL,
  created_at TEXT DEFAULT (datetime('now')),
  PRIMARY KEY (novel_id, chapter_number)
);
CREATE TABLE ai_jobs (
  novel_id TEXT, chapter_number INTEGER, priority INTEGER DEFAULT 0,
  status TEXT DEFAULT 'queued',       -- queued | leased | done | failed
  attempts INTEGER DEFAULT 0, leased_until TEXT, error TEXT,
  PRIMARY KEY (novel_id, chapter_number)
);
CREATE TABLE ai_usage (day TEXT, provider TEXT, units REAL, usd REAL,
  PRIMARY KEY (day, provider));       -- units = neurons (Workers AI) or tokens
CREATE TABLE ai_answers (key TEXT PRIMARY KEY, answer TEXT, created_at TEXT);
CREATE TABLE ai_quota (user_id TEXT, day TEXT, asks INTEGER,
  PRIMARY KEY (user_id, day));
```

**Backend files:**

- `app/services/ai/provider.py` defines one interface: `complete(system, user, schema, max_tokens) -> (json, usage)`.
  - `WorkersAIProvider` uses `@cf/meta/llama-3.1-8b-instruct` with JSON mode.
  - `AnthropicProvider` uses Claude Haiku 5.5 through the official `anthropic` SDK, with the Batch API for backfill. It is only enabled in step 6.
  - Everything else calls the interface, so switching providers is a config change.
- `app/services/ai/budget.py` checks before each call:
  - Workers AI: under the daily neuron cap. The default is `AI_DAILY_NEURON_CAP=9000`, which leaves margin under the free 10,000.
  - Paid providers: under `AI_MONTHLY_BUDGET_USD`, which defaults to `0` (paid disabled).
  - After each call it records real usage from the response into `ai_usage`.
- `app/services/ai/jobs.py` is one loop started from `lifespan`.
  - It runs only one job at a time. gunicorn runs several workers, so a job is leased first with `UPDATE ai_jobs SET status='leased', leased_until=… WHERE … AND (status='queued' OR leased_until < now) RETURNING …`, and two workers never process the same chapter.
  - It sleeps when the budget says no and resumes the next UTC day.
  - It fits the e2-micro VM: about one HTTP call at a time and no local model.

**Lazy enqueue (look-ahead):**

- In `POST /user/progress`, when a user reaches chapter N, `INSERT OR IGNORE` jobs for N … N+3 (priority = now).
- Upload doesn't enqueue anything, so a 2,000-chapter book nobody reads costs nothing.

**Done when:** a progress write on a test account creates 4 jobs. The loop processes them and fills `ai_usage`, and it stops at the cap. Tests use a fake provider.

## 2 · Insights pass + "Previously…" recap (≈3 days)

**Prompt** (stored in code, `prompt_version` bumped on every change):

- The input is the chapter's paragraphs with their index, plus the known cast so far (names and aliases from earlier chapters' insights), so names stay consistent.
- Speaker attribution only sends paragraphs that contain quotes, plus one line of context. This roughly halves the tokens.
- If a chapter is longer than about 6k tokens, it is split into parts. The parts' speakers and characters are merged, and the summary is written from the part summaries.
- The output is checked against a JSON schema. Invalid output is retried once, then marked `failed` (never shown to users).

**Endpoint:** `GET /ai/recap?novel=…` returns the summaries of up to 3 chapters before the user's *server* position, never later.

- If they aren't ready yet, it returns `204` and the app simply shows nothing.

**App:**

- When the gap since the last listen is more than 24 h, a "Previously…" chip appears on the library hero and in the full player.
- Tapping it plays the summaries through the existing narrator, as a synthetic paragraph list, before resuming.
- Nothing is cached locally beyond the session (progress stays server-only).

**Done when:** a book read across 3 days shows the recap. It never mentions anything past the user's chapter, which is checked by a test with a planted spoiler in chapter N+1. The run costs 0 on the free tier.

## 3 · Ask the book (≈3 days)

**Search index:** a D1 FTS5 table, filled by the same job right after a chapter's insights:

```sql
CREATE VIRTUAL TABLE chapter_fts USING fts5(
  novel_id UNINDEXED, chapter_number UNINDEXED, paragraph_index UNINDEXED,
  text, tokenize='porter');
```

**`POST /ai/ask {novel, question}`** works through these steps in order and stops at the first one that answers:

1. **Quota.** Up to 10 asks per user per day, from `ai_quota`. Only questions that reach the model (step 5) count against it. Over the limit returns `429` with a friendly message.
2. **Glossary.** "Who is X?" or "what is X?" matched against `characters` from chapters ≤ the user's `lastChapterRead` is answered from stored data with no model call.
3. **Cache.** The key is a hash of (novel, normalised question, last chapter read). A hit is returned directly.
4. **Retrieve.** Run FTS5 `MATCH` with `chapter_number <= lastChapterRead`, take the top 6 paragraphs, and add the summaries of the last 3 chapters read.
5. **Model call.** One small call, with the instruction: "answer only from these excerpts; if they don't say, answer that the book hasn't said yet". The response cites the chapters it used.

**App:**

- A glass "Ask" sheet opens from the full player and the book page. A long-press on the orb is already used for the sleep timer, so it isn't used here.
- Answers can be read aloud with the current narrator.

**Done when:**
- A question about a character introduced after the user's chapter gets "not yet".
- Glossary questions make zero model calls (visible in `ai_usage`).
- The quota is enforced.

## 4 · Character voices (≈2 days)

The `speakers` and `voice_hint` data from step 2 give each character a stable voice. A character is hashed to a voice from a curated edge-tts set that matches its hint.

**Before writing any code, read the app invariant on voices.** `AudioCacheManager` caches per paragraph and per voice, and voice changes go through `updateVoices`. A per-paragraph character voice therefore must:

- be part of the cache key for that paragraph;
- reach `/tts-dual-voice` as that request's dialogue voice;
- never mutate the shared voice fields.

**App:**

- One toggle, "Character voices", in the Voices sheet, off by default.
- A per-book override is kept with the existing book voices (`book_voices_provider.dart`).

**Done when:**
- Two characters in one scene get two distinct voices, and the same character keeps the same voice across chapters.
- Offline downloads keep working: they store whatever voice was synthesised.

## 5 · Ambient soundscape (≈2 days)

- **Moods.** `mood_tags` come from a fixed list of 12: rain, storm, city, tavern, forest, sea, fire, night, battle, cave, quiet-room, wind.
- **Audio.** Each mood maps to a CC0 loop in R2 at `ambience/{mood}.ogg`, a one-off upload of about 12 × 300 KB.
- **Playback.** The app plays it on a second `just_audio` player:
  - It never takes audio focus, the same approach as the Lumen sounds.
  - It plays at −24 dB under narration, fades between scenes, and stops with narration.
- **Off by default.**

**Done when:** it is on for one book, and battery and frame budgets are unchanged (the player is idle when narration pauses).

## 6 · Paid switch, only when needed

| Trigger (any one) | Action |
|---|---|
| Job backlog older than 1 day for 3 days running | Set `AI_MONTHLY_BUDGET_USD` to a small number (e.g. 10). The loop then uses the Haiku 5.5 Batch API for backfill (≈ $0.03 per 60-chapter book, once). |
| Speaker accuracy < 85 % on the eval set (below) | Same switch, for insights only. |
| Ask volume beyond the free tier | Keep Workers AI and raise the daily cap, or move Ask to Haiku 5.5 (≈ $0.0004 per question). This is the only cost that grows with users, so it is the natural premium feature. |

The budget check is the safety net: spending can never pass the monthly number, because the loop pauses instead.

## Quality check (before step 4)

- Hand-label 20 chapters from 3 different books with:
  - who says each quoted line;
  - the list of characters.
- Store them under `tests/ai_eval/` and run the eval with `pytest -m ai_eval`.
  - The eval makes real model calls, so it runs only when asked, never in CI.
- The script compares:
  - speaker accuracy;
  - character recall;
  - summary spoiler leaks (any name that first appears in a later chapter).
- Run it once on Workers AI and once on Haiku 5.5. The numbers decide the provider. Haiku costs about $0.01 for the 20 chapters.

## Privacy

- **Uploaded books.** Insights for a private EPUB are readable only by users who can open that book, through the same access check as chapters. They are shared only where the book itself is.
- **No model training.**
  - Workers AI and the Anthropic API don't train on API data.
  - The Gemini free tier is excluded for that reason (§7).
- **What leaves the server.** Only chapter text goes to a model. Usernames, emails and progress never do: the prompts don't need them.

## Order and effort

1 → 2 → 3 → 4 → 5, about 2.5 weeks of focused work. Steps 1–3 are backend first, with the app UI last. Each step is behind a server flag (`AI_FEATURES=recap,ask,voices,ambience`), so it can be turned off without an app release.
