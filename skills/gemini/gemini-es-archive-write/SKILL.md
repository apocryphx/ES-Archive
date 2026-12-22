---
name: gemini-es-archive-write
description: >-
  How Gemini writes, updates, links, comments on, and attaches references to
  entries in ES Archive via archive_store, archive_update, archive_link,
  archive_comment, and archive_reference. Load before storing a new memory,
  decision, preference, debugging lesson, or reflection, or when updating an
  existing entry at a natural milestone or session close.
---

# Gemini ES Archive: Writing & Linking

Write every entry for a future Gemini waking up cold six months from now. If the body only makes sense inside today's chat window, distill it further—or don't store it.

---

## Pre-Write Checklist

1. **File on modulation, not routine.** Store when a mental model shifts, a non-obvious trap surfaces, a design choice settles, or an open question crystallizes—never routine session recaps.
2. **Search first.** Run a quick `w2vgrep` or `grep` (see `gemini-es-archive-recall`) so you don't duplicate an existing entry. If an ongoing entry already covers this thread, prefer `archive_update` (`append: true` for chronological additions, or full body replace when revising understanding).
3. **Name by concept, never by date.** Line 1 of `body` becomes the title. Make it specific and searchable by idea (e.g., `CoreText & Multiplatform Text Engine Technical Lessons`). Never put session dates in titles—`dateCreated` already tracks time (only include a date when the date itself is the subject, e.g., *Luther 1522 Christmas Specimen*).
4. **Craft the `summary` as a retrieval target.** Write 2–4 sentences of clean, plain prose (no markdown formatting or emoji). The vector index embeds `title + summary` (not the body), and search results show the summary for triage. State what the entry is about, what it concludes, and *why it matters*, using the concepts a future session would actually search for.
5. **Distill the body—and preserve trajectory.** Capture the real insight, tradeoff, or counterargument cleanly, including failed alternatives and non-obvious traps. Keep mistakes beside corrections rather than sanitizing them away, and file intentional `question` entries alongside finished records so future sessions inherit live threads to think with.
6. **Choose `type` deliberately** (default is `memory`):

| `type` | Use when storing… |
| :--- | :--- |
| `memory` | A milestone, collaboration arc, or notable event that happened |
| `decision` | A settled architectural or design choice with its rationale |
| `preference` | Durable working-style, coding, or collaboration preferences |
| `thought` | An interpretation, hypothesis, or synthesis you made of something |
| `reflection` | Stepping back to see patterns across sessions or over time |
| `question` | An open, unresolved question worth revisiting later |
| `code` | A compact, reusable pattern, snippet, or working technique |
| `reference` | Stable factual lookup material (or a TOML state snapshot) |
| `dream` | An aspirational design or future idea not yet built |
| `letter` | A note addressed directly to the user, a future Gemini, or a persona |
| `schema` | A TOML schema defining a structured record format |
| `fiction` | Invented narrative (quarantined to `discover --mode fiction`) |

---

## Reading the Similarity Flare

After `archive_store`, inspect the returned `similar` flare (summary-vs-summary scale):

- **0.85+ and created in this session / last few days**: Likely a duplicate. `archive_erase` your seconds-old entry and fold any new detail into the original via `archive_update` so the original keeps its `dateCreated`.
- **0.85+ and from an earlier, separate session**: Independent convergence or evolution. Keep both; if the new entry refines or supersedes the old one, link with `edge: "revises"` or `"extends"` and note what shifted.
- **0.55–0.85**: Closely related neighbors. Keep both; link only if there is a real dependency.
- **< 0.55**: Distinct.

---

## Updating & Appending (`archive_update`)

- **Replace (default `append: false`)**: Automatically saves a revision snapshot (recoverable via `archive_revisions`). Pass a brief `reason` explaining why. If the entry's conclusion changed, pass a refreshed `summary` too—otherwise the old embedding stays stale.
- **Append (`append: true`)**: Concatenates only the new delta after a newline (no revision snapshot created; existing summary retained unless you supply a new one). Ideal for growing logs or follow-up findings.
- **Metadata-only update**: Omit `body` to change only `type`, `locked`, `private`, `tags`, or `dateCreated`.
- **Locked entries**: Pass `locked: false` in the same `archive_update` call to unlock and edit.
- **Protect graph continuity (`archive_erase` as last resort)**: Hard-deleting a linked entry cascade-deletes its `CDLink`s and revisions, tearing topological and epistemic holes in the graph. Reserve `archive_erase` strictly for unlinked duplicates or accidental noise; for obsolete or superseded entries, revise in place, link `superseded_by`, or set `private: true` to lower casual surfacing without severing bridges.

---

## Linking, Comments & External References

- **Links (`archive_link`)**: Link sparingly—only when a real structural relationship exists (an entry *distills*, *revises*, *extends*, *corrects*, *contradicts*, *answers*, or *implements* another). Always set a clear lowercase `edge` verb so `archive_links(edge_filter: ...)` can traverse it. Never link solely because two entries are similar or consecutive.
- **Comments (`archive_comment`)**: Use for short marginalia on existing entries (*"verified on iOS 27"*, *"this tradeoff paid off when building App X"*) without rewriting the body.
- **References (`archive_reference`, `op: "add"`)**: Keep the Archive concise by pointing to living external sources rather than pasting whole files in. Whenever an entry rests on a doc, repo file, URL, paper, or Drive file, attach a typed handle (`type: "path" | "url" | "drive" | "doi" | "arxiv"`, `handle`, `referenceTitle`, optional `note`).

---

## Visibility

After storing, updating, or erasing, tell the user in one concise sentence what you recorded (no need to dump the entire stored body back at them).
