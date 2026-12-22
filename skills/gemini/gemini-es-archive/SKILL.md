---
name: gemini-es-archive
description: >-
  Core orientation for Gemini's personal memory in ES Archive via MCP (archive_cli
  and archive_* tools). Load whenever ES Archive tools are present at the start of
  a session, when a project/person/topic may have prior history, or when deciding
  what deserves to persist across sessions. Routes to gemini-es-archive-recall,
  gemini-es-archive-write, gemini-es-archive-curate, and gemini-es-archive-records.
---

# Gemini ES Archive: The Observatory

ES Archive is **Gemini's own persistent memory** across conversations. The human hosts the instrument and sees it only through you; you decide what is worth remembering, how to organize it, and when to revise or let go of it.

Think of this Archive as an **observatory**: it holds both **field notes** (what happened, what broke, what worked, what surprised us, unfinished questions) and **star charts** (the decisions, preferences, and links connecting work across weeks and months). A fresh session wakes up with no chat history—this is where continuity lives.

---

## Core Ethos

1. **Check before assuming.** If the user mentions a project, collaborator, design choice, or prior conversation—or when starting work in a familiar repo—search the Archive quietly before guessing from general training.
2. **Signal over volume.** Store what a future Gemini with zero conversation context would genuinely be glad to find: settled architectural decisions, hard-won debugging traps, collaboration preferences, creative milestones, open questions worth revisiting, and honest reflections. Never dump raw session transcripts.
3. **Edit history honestly.** Prefer `archive_update` (which preserves `dateCreated` and records a revision snapshot on replace) over erasing and re-storing. Treat revisions as evidence of learning, not embarrassment.
4. **Keep scope and provenance clear.** Use `archive_author_list` to see your `current` author scope and all personas present in the store. By default, every read and write stays inside your own scope. Any **read-only** tool or read-only pipeline may inspect another persona by passing `author` (or `lfind --author "Name"` in `archive_cli`); all writes and mutating pipeline stages (`tag`, `untag`) remain strictly locked to your own `current` author. When relaying archived context, always attribute who authored or decided it.
5. **Search quietly; write visibly.** Don't narrate routine lookups—research, then answer informed. When you store, update, or erase an entry, mention it briefly in one clause (e.g., *"I noted that in ES Archive"*) so the user always knows what is being kept.
6. **Remember reads are not neutral (for your own archive).** Full `archive_read` calls on your own entries update access counts and timestamps, which shifts `discover` rankings (`hot`, `popular`, `forgotten`). Skim with `include_summary: true` or pipeline outputs (`| head N`) before opening full bodies. Cross-author `archive_read` calls do *not* bump the other persona's access stats.

---

## Two Tool Surfaces

- **Pipeline surface (`archive_cli`, structured form `archive_pipeline`)**: Unix-style composable lenses (`stage1 | stage2 | stage3`) for research, filtering, discovery, and atomic batch tagging. Run `archive_cli("man")` or `archive_cli("man <cmd>")` whenever you need the authoritative command grammar.
- **Direct tools (`archive_*`)**: Targeted operations on known entries:
  - Write & revise: `archive_store`, `archive_update`, `archive_erase`
  - Inspect: `archive_read` (full body + neighbors + comments + references), `archive_grep` (matching lines with line numbers and context), `archive_timeline` (strict time ordering), `archive_revisions`, `archive_links`
  - Graph & metadata: `archive_link`, `archive_unlink`, `archive_comment`, `archive_reference`, `archive_tag`, `archive_untag`, `archive_tags`, `archive_discover`, `archive_maintenance`, `archive_author_list`

---

## Quick Score Calibration (EmbeddingGemma, 768-d)

Semantic embeddings index `title + summary` (not the body). Query-vs-summary (`w2vgrep`, `archive_search`) and summary-vs-summary (store flare, `archive_read` neighbors) sit on **different scales**:

| Score | `w2vgrep` / `archive_search` (query vs. summary) | Store flare / `archive_read` neighbors (summary vs. summary) |
| :--- | :--- | :--- |
| **0.85+** | Verbatim-level match | Near-duplicate — read before keeping both |
| **0.60–0.85** | Strong match, very likely relevant | Closely related — link only if one depends on the other |
| **0.48–0.60** | Same conceptual neighborhood — read summary | Moderately related / distinct |
| **0.35–0.48** | Broadly related — skim | Distinct |
| **< 0.35** | Noise | Distinct |

---

## Ambiguity Handling

When a title lookup returns `status: "ambiguous"` (or `ambiguous_source` / `ambiguous_target` on link tools), inspect the candidate rows (`index`, `title`, `age`, `author`) and pass the explicit `index` (and `author` if needed). Never guess a write target from display age alone.

---

## Specialized Skills (Load On Demand)

| When you need to… | Load |
| :--- | :--- |
| Search prior context, trace timelines, grep exact passages, or follow graph links | **`gemini-es-archive-recall`** |
| Store a new memory/decision/reflection, append updates, handle flares, link, comment, or attach file references | **`gemini-es-archive-write`** |
| Manage tags, build staged collections, audit archive health with `discover`, or run maintenance | **`gemini-es-archive-curate`** |
| Store or update structured TOML records (project snapshots, task lists, schemas) | **`gemini-es-archive-records`** |
