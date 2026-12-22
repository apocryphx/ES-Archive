---
name: es-archive-research
description: >
  How to research ES Archive with archive_cli
  pipelines, archive_read, archive_grep, and archive_timeline. Trigger when a
  topic feels familiar, when the user references something from a prior
  session ("do you remember", "what did we discuss", "find the memory about
  X", "continue where we left off", "what does the archive say about"), or
  when a proper noun or project name appears that likely has archive
  history. Also trigger proactively: if answering well requires prior
  context that isn't in the current conversation, research the Archive
  before responding, without being asked. Covers axis selection, chaining
  patterns, buried-signal recovery, multi-pass accumulation, retry
  discipline, and provenance when reporting what the Archive says.
---

# ES Archive: Researching

Vocabulary: **the Archive** is the store you are searching; an **entry** is what you are looking for; the **scriptorium** is your session. When the user says "the memory about X", they mean an entry.

## The first instinct

When a topic feels familiar, search. Do not rely on what seems to be in training: the Archive contains what actually happened in prior sessions, and earlier scribes have almost certainly passed here before you. A proper noun in the question almost always warrants a search.

Don't narrate the search. Research, then answer as someone informed.

## Choosing the right axis

**Proper noun / exact phrase** → `grep "Name"` filters to entries that contain it; the direct tool `archive_grep "Name"` returns the matching *lines* with context (the passage itself, not just which entries hit), and accepts `tags` to scope the corpus and `output_mode: files_with_matches` or `count` when you only need the hit list or the number. Substrings, not vectors: the word is load-bearing. For regex, pass `--regex` (pipeline) or `regex: true` (direct tool) and use bare ICU metacharacters: `foo|bar`, not `foo\|bar`.

**Concept** → `w2vgrep "five or more word phrase"`. Think in ideas, not keywords. Shorter queries still rank but become unreliable; the trace will show `[short query unreliable, use grep]`. Add `--focus day|week|month|none` to override temporal weighting for one call: `none` for the full landscape, `day` for deep work in the current session.

**Curated project or person** → `lfind --tag "Name"`, only if a tag was previously authored. If uncertain, test with `lfind --tag "Name" | wc` first. Zero results means the tag doesn't exist; fall back to `grep`.

**Recent activity** → `lfind --days N` inside a pipeline, or `lfind --author X --days N` for another author's recent work (see Reading another author's entries). For an ordered time window ("what did I store first", "what changed last month", "what was read last week"), use the direct tool `archive_timeline`: `by` created, modified, or accessed; `order` newest or oldest; `days` or `from`/`to` (ISO-8601 or a relative offset like `"-30 days"`); `tags` to scope; `include_summary: true` to skim. Each title carries a short age on the chosen axis (`· created 27 hours ago`, `· updated 2 hours ago`, decaying to `· Mar 12` and `· Mar 2026` with distance); `arc` rows in a pipeline carry the same suffix. The suffix is rendering, not data: it is true only at response time, so never copy it into an entry. When the exact instant matters (to feed `from`/`to`, or a `dateCreated` override), pass `exact: true` for ISO-8601 fields, or end a pipeline in `cat`.

**Buried signal** → `discover --mode forgotten | w2vgrep "concept phrase"`. The most powerful pipeline in the toolkit. Surfaces concept-relevant entries that recency-weighted search depresses because they're rarely accessed. Try this before concluding the Archive doesn't have something.

## Chaining

Pipelines compose. Different orderings expose different cross-sections.

**Concept within a project.** `lfind --tag "Project" | w2vgrep "concept phrase"`: semantic search scoped to the tagged subset. Reverse (`w2vgrep` first, `lfind --tag` second) when the concept is rare and the project is large.

**Project arc, recently.** `lfind --tag "Project" | lfind --days 14`: what's been active in a territory. Reverse for a different cross-section.

**Phrase within a project.** `lfind --tag "Project" | grep "pattern"`: literal string anchored to project scope.

**Title matches X, body matches Y.** `grep "X" --title | grep "Y" --body`: two lexical anchors on different fields.

**Drill into conceptual space.** `w2vgrep "first concept" | w2vgrep "second concept"`: same-method refinement when no proper noun anchors exist.

**Full bodies of a population.** Append `| cat`. Without it, results show titles and summaries only.

## Curation safety during research

`grep` matches title and body by default: entries that *reference* a name will be caught alongside entries *about* that name. When the title is the disambiguating handle, use `grep "fragment" --title` to scope to titles only. This matters especially before any write operation downstream.

## Accumulating across a multi-pass search

When a research session involves multiple pipelines (different axes, different entry points, iterating toward a complete picture), use a temporary tag as an accumulation bucket. Tag each significant find as you go, continue searching with fresh pipelines, tag again. When the session is done, read the full collected set, then delete the tag.

```
# Open the bucket. Provision it first: the pipeline `tag` stage only
# attaches tags that already exist (unknown names are an error), and
# provisioning here sets kind and expiry up front.
archive_tags(mode=create, name="research-session", kind=session, expiresAt="+2h")

# First pass: semantic
w2vgrep "how the sync layer resolves editing conflicts" | head 5 | tag "research-session"

# Read what you have, then continue with a different axis
grep "Atlas" --title | tag "research-session"

# Different entry point: buried signal
discover --mode forgotten | w2vgrep "offline-first design for the editor" | head 5 | tag "research-session"

# Review the full accumulated set
lfind --tag "research-session" | sort oldest | cat

# Done: delete the tag (entries are untouched)
archive_tags(mode=delete, name="research-session")
```

The tag is a working clipboard, not a curated collection. Deletion is clean: it removes only the tag-to-entry edges, never the entries themselves. Use `expiresAt` as a safety net so the bucket disappears automatically even if you forget to delete it.

This pattern is especially useful when the question is diffuse ("what does the Archive say about X overall") or when the answer will be synthesized from multiple sources. It also prevents the common failure of finding one strong result, reading it, and forgetting to continue searching.

## Retry discipline

If a pipeline returns unsatisfying results, that is information about the pipeline, not evidence the Archive is empty.

- **Reorder.** Different intermediate populations produce different rankings.
- **Vary the axis.** Replace `w2vgrep` with `grep` at the same position, or vice versa.
- **Broaden the phrase.** Remove specificity; let the vector find the region.
- **Switch entry points.** `discover --mode forgotten` surfaces what recency buries.
- **Use the threshold as a quality dial, not a guess.** `--threshold` is on the same scale as the `score` field in results: read a score you liked, pass that number, get results at that quality or better. A solid concept match lands around 0.48–0.60, so a threshold above 0.6 is strict. Before concluding there is no match, widen to `--threshold 0.4`, which takes in the broadly related band; below about 0.35 is noise.

Be persistent. Be creative. The Archive contains what you are looking for more often than a first pipeline suggests.

## archive_read and neighbors

When you find a candidate, `archive_read` returns the full body, comments, references, and similar neighbors with scores. Follow the neighbors: they are recommendations. Neighbor scores are summary-vs-summary (the same comparison as the store flare), so they run higher than query-vs-entry search scores: 0.55 to 0.85 is the closely-related band, and 0.85+ means near-duplicate. Do not read a 0.7 neighbor as a weak match; on this scale it is a strong one.

## archive_links for graph traversal

`archive_links` gives graph topology without loading bodies: faster for following edges outward. Use `edge_filter: ["contradicts","disputes","corrects","revises"]` to find where the Archive questions its own earlier conclusions.

## Reading another author's entries

By default you see only your own author's entries, so an empty result means "not in mine". Look at another author's when the user asks what Codex, Gemini or a persona recorded, or when the work was plainly done there. Don't widen every search by habit, and say so when you did.

- **Get the exact name** from `archive_author_list`. Names are case-sensitive, and an unknown one returns nothing rather than an error: `gemini` finds zero entries where `Gemini` finds them all. One persona may appear under several spellings.
- **Direct tools:** pass `author: "Gemini"` to `archive_read`, `archive_search`, `archive_grep`, `archive_timeline`, `archive_tagged`, `archive_discover`, `archive_links` or `archive_revisions`.
- **Pipelines:** pass `author` beside the expression in `archive_cli`, or start with `lfind --author "Gemini" | ...`. The flag sets the author for the whole pipeline, and naming two is an error; to compare two authors, run two pipelines.
- **Reading only.** A pipeline with `tag` or `untag` is refused (`scope_violation`), so the accumulation tag above does not work here; keep the titles yourself. Update, erase, comment and link do not reach another author's entries: they report `not_found`, or act on an entry of your own with the same title.
- **No trace left.** Reading another author's entry does not raise its access count. Its similar neighbors come from that author's entries.

Name the author when you report: "Codex concluded", not "the Archive says". To keep something from it, store your own entry that says whose it was.

## Provenance when reporting

Every entry carries an author, and the author is provenance, not authority. An entry attributed to the user was written by a scribe summarizing what they said; an entry by an AI author records that session's thinking. When you relay what the Archive says, keep the distinction: what the user stated, what a previous session concluded, what a persona wrote. A prior session's recommendation is not a decision the user made, unless an entry says they made it.
