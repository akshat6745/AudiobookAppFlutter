# AI features: pricing, costs and market (December 2026)

Decision record for charging for the AI features ("Previously…" recaps, Ask
the book, character voices, ambience) on books users upload themselves.

## Recommendation

- **Price: $2.99–4.99/month (or ~$29/year)**, not $1. Keep a small free taste
  (e.g. recaps on one book) so people see the value before paying.
- **Launch on Cloudflare Workers AI, pay per use**, with the open-source model
  Qwen3-30B-A3B. No servers to run.
- **Later, at volume: self-host the same open-source model on a rented GPU**
  running batches (vLLM), Workers AI as the fallback for urgent chapters.
- **Kaggle is for evaluation only**: its free GPUs are for research and learning, not a
  commercial service; 30 h/week cap and multi-hour queues; customers' private
  books shouldn't go there.
- **Keep the speaker pass always on.** It carries story information (Ask the
  book, character tracking, better recaps), not only voices. Make it cheap with
  a compact output format (`14|Dockson` instead of indented JSON, ~3× fewer
  output tokens). To do and verify with an eval run.
- Before fixing a price, **cost TTS per book**: it is likely a bigger cost than
  the analysis. Get a short legal review (copyright, terms) before charging.

## Costs (estimates from measured Kaggle runs)

Workload: 1,000 users × 1 book per 2–3 days ≈ 330–500 books/day. Average novel
≈ 120k words ≈ 34 chapters of 3.5k words. Measured per chapter: ~10k input
tokens, ~1.9k output → **one book ≈ 350k in, 65k out**.

| Option | Per book | 1,000 users / month | Notes |
|---|---|---|---|
| Workers AI, Qwen3-30B-A3B fp8 (4,625 / 30,475 neurons per M in/out, $0.011 per 1k neurons) | ~3,600 neurons ≈ **$0.04** | $400–600 if every book fully analysed | zero ops |
| Own rented GPU (RTX 4090 / L4 / L40S, ~$0.40–1.00/h) | ~1 GPU-minute (estimate, not measured) | $100–250 | open-source end to end, books stay on your infrastructure |

Cutting the work before paying for it:
1. **Lazy analysis**: only chapters people actually reach (the look-ahead queue
   already does N..N+3); most uploaded books are never finished.
2. **Dedupe**: same EPUB file uploaded by many users → analyse once (content hash).
3. Compact speaker output (above). Possibly a pruned model later (REAP, see
   below) if it keeps quality on fiction.

With lazy analysis and dedupe: roughly **$0.10–0.60 per active user per
month** on Workers AI, less self-hosted. App stores take 15–30%, so $1/month
leaves ~$0.70–0.85: too thin once TTS and heavy readers ("any number of
novels") are counted.

## Market (researched 2026-12-02)

| Product | What it does | Price |
|---|---|---|
| Amazon Kindle "Ask this Book" + "Recaps / Story So Far" (Dec 2025) | spoiler-free Q&A and recaps to your reading position | free, but only Kindle-store bestsellers, US, iOS first; no uploaded books; authors can't opt out (publisher criticism) |
| ElevenReader | reads uploaded EPUB/PDF/DOCX aloud | free 10 h/month; $11/month or $99/year |
| Speechify | read-aloud | ~$11.58/month yearly, $29 monthly |
| NaturalReader | read-aloud | ~$9.99–19.99/month (unverified) |
| Voice Dream Reader | read-aloud | ~$4.99/month (unverified) |
| Audibloom, VoxForge, Narration Box, Lyra | character voices | tools for authors producing audiobooks, not readers |

Value: Amazon building spoiler-safe recaps and Q&A validates demand. No product
found that combines read-aloud of the user's own EPUB + spoiler-safe recaps +
Ask the book + automatic character voices. Market price for read-aloud alone is
$5–12/month, so $2.99–4.99 undercuts it 2–4× and still covers costs.

Sources: elevenreader.io/pricing; dev.to (Speechify pricing 2026);
pricingsaas.com/companies/speechify; 9to5mac.com (Kindle Ask this Book, 2025-12-15);
aboutamazon.com (Kindle Recaps); tomsguide.com (Kindle AI chatbot);
activepieces.com (NaturalReader pricing); audeus.com (Voice Dream vs NaturalReader);
audibloom.io; voxforge.app; narrationbox.com.

## Model notes

- **Model: Qwen3-30B-A3B** (Alibaba Qwen, Apache 2.0). Mixture of experts: 30B
  parameters, ~3B active per word. 4-bit copy is 17 GB: too big for a 16 GB Mac;
  fine on a 32 GB+ Mac (MLX) or Kaggle 2×T4.
- Eval results (backend repo, `scripts/ai_eval/results/`): run 8 over six books,
  60 chapters, 97% speaker precision on tagged lines, 99% of character names in
  the chapter text, front matter flagged. Open issue: same person under several
  names (Villefort / M. de Villefort): proposed merge only when the shorter name
  matches exactly one person in the chapter.
- **REAP pruning** (Cerebras, ICLR 2026) removes rarely used experts: 50% →
  ~8–9 GB in 4-bit, same ~3B active. Held up on maths but dropped on general
  chat and knowledge tasks with generic calibration. Worth testing only with
  calibration on novels; test an existing 25% checkpoint first.
