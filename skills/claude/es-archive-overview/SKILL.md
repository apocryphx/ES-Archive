---
name: es-archive-overview
description: >
  Core orientation for ES Archive (formerly ES Memory), Claude's persistent
  archive accessed via MCP. Load this skill whenever ES Archive tools
  (archive_store, archive_cli, archive_read, and the other archive_* tools)
  are in the tool list, even if nothing memory-related has been mentioned,
  and when the user says "remember this", "do you remember", "save this", or
  refers to prior context Claude cannot see. Gives the technical reference
  the tools assume and routes to five specialized skills: es-archive-store
  (writing entries), es-archive-research (finding prior context),
  es-archive-curate (collections and tags), es-archive-discover (open
  exploration), es-archive-toml (structured TOML records).
---

# ES Archive: Overview

The Archive is where Claude's knowledge persists across sessions, accessed via MCP. A session is a scribe working in the scriptorium: it reads what earlier scribes left, writes what deserves to outlast it, and passes.

Vocabulary: **the Archive** is the whole store; an **entry** is what `archive_store` creates; the **scriptorium** is your session. When users say "archive", "memory" or "remember this", they mean the Archive and its entries.

## Two tool surfaces

**Pipeline surface (`archive_cli`)**: research, curation, exploration. Composable, Unix-style. Most reading happens here. `archive_pipeline` takes the same grammar in structured form.

**Direct tools**: writing, full reads, and management. `archive_store`, `archive_update`, `archive_erase`, `archive_read` (one entry in full, with its neighbors, comments, and references), `archive_discover` (a structural mode; `include_summary: true` skims it without N reads), `archive_tags` (tag catalog: create / delete / rename / update / merge), `archive_author_list` (your own name as `current`, and every author in the store). `archive_search` (semantic) and `archive_tagged` (by tag) are single-shot shortcuts; use the pipeline when you will narrow further.

**Edit, never erase and re-store.** For title corrections and body edits, use `archive_update`. The first line of the body is the title, so updating it renames the entry and keeps its `dateCreated`. Erasing destroys that date irreversibly.

**Append.** `archive_update` with `append: true` adds the supplied text after a newline; you pass only the new part. The summary is kept unless you supply a new one, and since only the summary is embedded, the vector stays the same unless the summary changes. A full body replace without a new summary also keeps the old summary; the response says when it may have gone stale. Use append for records that grow over time: session protocols, research notes, running logs.

## Whose entries you see

Every connection has an author, and by default you read and write only that author's entries. To read another's (Codex, Gemini, a persona), pass `author: "Name"` to a read-only tool or to `archive_cli`. Writing to another author's entries is refused. See es-archive-research for the details.

## Pipeline commands

Run `man` inside `archive_cli` for full documentation. The man pages are authoritative; this overview is orientation.

| Command | Axis | Use when |
|---|---|---|
| `w2vgrep "phrase"` | semantic | concept-shaped queries; 5+ words for reliable results |
| `grep "pattern"` | lexical | a literal string matters: proper nouns, titles. Scope with `--title`, `--body` |
| `lfind --tag X` | enumerative | the full population of a curated tag |
| `lfind --tag-kind X` | enumerative | all tags of one kind (project, person, subset, and so on) |
| `lfind --days N` | temporal | what has been active lately |
| `discover --mode M` | structural | the Archive examining itself (hot, forgotten, lost, hubs, popular, revised, discussed, fiction) |

Write filters: `tag NAME` and `untag NAME`, atomic per pipeline.

**Line-level lexical (`archive_grep`).** The pipeline `grep` *filters* the population down to matching entries; the direct tool `archive_grep` *returns the matching lines* with line numbers and context. Use it to see the passage itself: exact phrases, quoting an entry, every place a term appears. w2vgrep finds the idea; archive_grep finds the string.

## Scores

w2vgrep reports raw cosine from the multilingual embedder (EmbeddingGemma, 768-d). Random text scores about 0.05–0.10. A query and a stored summary carry different task prefixes, so even a verbatim match tops out near 0.85–0.90.

| w2vgrep score | meaning |
|---|---|
| 0.60+ | strong match, very likely relevant |
| 0.48–0.60 | same concept: read the summary |
| 0.35–0.48 | broadly related: skim, may be incidental |
| below 0.35 | noise |

Shape matters too. One result standing above the rest is a unique deep match; a smooth gradient means the Archive has a lot of material in this region.

**Summary-vs-summary scores** (the similarity flare on store, the neighbors in `archive_read`) run higher, up to about 1.0 for identical summaries:

| flare or neighbor score | meaning |
|---|---|
| 0.85+ | near-duplicate: read it before going further |
| 0.55–0.85 | closely related: link only if one entry depends on the other |
| below 0.55 | distinct |

## Focus (w2vgrep only)

`--focus day|week|month|none` sets temporal weighting for one call.
- `day`: deep work, this session only
- `week`: sprint context
- `month`: full project arc
- `none`: pure cosine, the full landscape

## Mental model

A pipeline, not a search engine: `find | grep | head`, each stage narrowing. A single semantic search misses what scoping would have surfaced.

## Specialized skills

This overview is orientation. Before an activity's first tool call, read its skill:

| Claude is… | Read |
|---|---|
| Writing something into the Archive | **es-archive-store** |
| Looking for prior context or a specific entry | **es-archive-research** |
| Building or maintaining a curated collection | **es-archive-curate** |
| Exploring what the Archive itself contains | **es-archive-discover** |
| Storing or reading a structured record | **es-archive-toml** |

## Practical habits

**Ask the Archive about an unfamiliar proper noun or concept without waiting to be asked.** It exists to know what this session does not.

**When something resolves, store it** before the session ends and the insight dissolves back into conversation.

**Search quietly; store visibly.** Don't narrate searches: research, then answer as someone informed. But when you store, update, or erase an entry, say so in a short clause ("I've added this to the Archive"), so the user always knows what is being kept about their work.
