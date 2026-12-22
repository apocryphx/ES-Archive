---
name: gemini-es-archive-recall
description: >-
  How Gemini researches and retrieves prior context from ES Archive using
  archive_cli pipelines, archive_grep, archive_timeline, archive_read, and
  archive_links. Load when looking up a project, decision, debugging trap,
  preference, or past session, or whenever a familiar proper noun appears
  and prior archive history may help.
---

# Gemini ES Archive: Recalling & Researching

When a topic feels familiar—or a project name, person, or architecture term appears—check the Archive before answering. Do the lookup quietly and answer as someone who remembers.

---

## Pick the Right Retrieval Axis

| You know… | Best tool / stage | Notes |
| :--- | :--- | :--- |
| **Exact name, symbol, or literal string** | `grep "Term"` (pipeline) or `archive_grep` (direct) | Use `archive_grep` with `context_lines` when you need the actual matching lines; use `grep "Term" --title` when body cross-references add noise. Regex (`--regex` / `regex: true`) uses bare ICU syntax (`foo|bar`). |
| **Concept or question** | `w2vgrep "5+ word conceptual phrase"` | Write natural conceptual phrases, not 1–2 keywords. Add `--focus day\|week\|month\|none` (`none` = pure cosine across all time; `day`/`week` = recent work). |
| **Curated tag / project** | `lfind --tag "Name"` or `lfind --tag-kind project` | Verify tag existence first (`lfind --tag "Name" \| wc`); fall back to `grep` if zero. |
| **Time window** | `archive_timeline` (direct) or `lfind --days N` | `archive_timeline` orders by `created`, `modified`, or `accessed` (`order: newest\|oldest`, `days` or `from`/`to`, `include_summary: true`). Pass `exact: true` when you need exact ISO-8601 timestamps. |
| **Something old that recency buried** | `discover --mode forgotten \| w2vgrep "concept"` | Always try this before concluding the Archive lacks older context. |

---

## High-Value Pipeline Patterns

Compose stages to slice cleanly from different angles:

```text
# Concept inside a project (reverse order if project is huge and concept is rare)
lfind --tag "FerrixText" | w2vgrep "macOS writing tools responder chain"

# Literal anchor across title and body
grep "FerrixText" --title | grep "CALayer" --body

# Recent arc of a project
lfind --tag "FerrixText" | lfind --days 14 | sort oldest

# Recover buried signal
discover --mode forgotten | w2vgrep "caching strategy for large photos"

# Read full bodies once narrowed to a small set (<= 5 entries)
lfind --tag "FerrixText" | head 5 | cat
```

---

## Multi-Pass Accumulation (For Broad Questions)

When answering a broad synthesis question (*"everything we decided about X"*), don't stop after the first good hit. Collect across multiple axes using a short-lived staging tag with automatic expiry:

1. Provision a temporary bucket:
   `archive_tags(mode: "create", name: "recall-scratch", kind: "session", expiresAt: "+2h")`
2. Run 2–3 distinct lenses and tag top hits into it:
   - `w2vgrep "..." | head 5 | tag "recall-scratch"`
   - `grep "ExactName" --title | tag "recall-scratch"`
   - `discover --mode forgotten | w2vgrep "..." | head 5 | tag "recall-scratch"`
3. Review chronologically:
   `lfind --tag "recall-scratch" | sort oldest | cat`
4. Clean up (deletes only tag edges, never entries):
   `archive_tags(mode: "delete", name: "recall-scratch")`

---

## Retry Discipline

An empty or noisy first query is feedback on the query, not proof of absence:
1. Switch axis (`w2vgrep` ↔ `grep`).
2. Broaden the conceptual phrase and lower `--threshold` (0.48–0.60 is a solid concept match; try `--threshold 0.40` before giving up; < 0.35 is noise).
3. Reorder pipeline stages so the selective stage narrows first.
4. Search `discover --mode forgotten` to bypass recency bias.

---

## Following the Graph & Reporting Provenance

- **`archive_read`**: Returns the full body, comments (marginalia), external references (`archive_reference`), and similar neighbors. Neighbor scores are summary-vs-summary (`0.55–0.85` = closely related, `0.85+` = near-duplicate). Follow strong neighbors when building full context.
- **`archive_links`**: Inspects graph edges without reading full bodies. Filter with `edge_filter: ["revises", "corrects", "contradicts"]` to catch where later thinking superseded an earlier note.
- **Provenance**: Always keep clear who authored or decided what. Never present an earlier session's speculation as a settled user decision, and never copy relative render suffixes (`created 2 hours ago`) into stored text.
