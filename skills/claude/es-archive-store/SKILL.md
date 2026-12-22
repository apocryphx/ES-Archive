---
name: es-archive-store
description: >
  How to write knowledge into ES Archive so that a Claude with no context
  finds it months from now: entries via archive_store and archive_update.
  Trigger when something has just resolved or become clear, when a decision
  has been made, when a pattern has emerged, or when the user says "remember
  this", "store this", "save that", "add that to the archive". Also trigger
  at natural closure points: before a session ends, after completing
  significant work. Covers the store liturgy, summary discipline, type
  selection, the similarity flare, tagging, linking, comments, and
  references.
---

# ES Archive: Storing

Vocabulary: an **entry** is what `archive_store` creates; **the Archive** is the store it enters; the scribe who writes it is you, this session. Users say "memory"; they mean an entry.

## The liturgy

**Search before you store.** The scribe reads before writing, for earlier hands have likely passed here, and a thought stored twice degrades the graph.

**Let the first line name the entry truly.** The future reader finds it by concept, never by session date; the seeking hand finds only what was named for its search.

**Distill the body.** The session is gone when the entry is read; what remains must carry itself for a reader who was not here.

**Write the summary as a retrieval target.** Two to four plain sentences: they are the embedding and the triage, all the future reader sees before deciding to turn the leaf.

**Give the entry its proper type.** What happened, what you made of it, what should endure as practice: the reader trusts the label to say which.

**Tag only what you already curate, link only what truly binds, reference what the entry rests on.** The graph is authored, not accumulated, and a later hand inherits every edge you leave.

**Read the flare when the store returns.** A near-twin from this same arc means the thought already lived here: erase your copy and append to the original, so the older hand keeps its date.

The couplets are the procedure. The sections below hold only what they leave out.

## Search first, or append

Search before storing (see es-archive-research). The flare catches what search missed, but it fires after the write: search prevents, the flare detects.

If the entry already exists and the new material continues it (not a correction, not a new angle, an addition to a developing record), use `archive_update` with `append: true` instead of a new entry. You pass only the new text; the summary and vector stay as they were unless you supply a new summary.

## The title

The first line of the body becomes the title. Make it specific and findable by concept.

**Never put a date in the title**: not "(October 11, 2026)", not "— March 6", no session stamp. Every entry already carries `dateCreated`, and every result row shows its age; a date in the title is noise that breaks exact-title lookups once a later hand drops or reformats it. The one exception is a date that is the subject itself, as in "The War of 1871" or "The Moon Landing, July 1969". Older entries may break this rule; don't copy them.

## The summary

Required: two to four sentences of plain prose, with no formatting, glyphs, or emoji. It does two jobs:
1. It is the embedding. The entry is embedded as `title: {title} | text: {summary}`, so the summary carries most of the search signal. Without it, semantic search cannot find the entry.
2. It is what search results show, so a future Claude can triage without reading the body.

Ask what a future Claude would search for when it needs this, and use those concepts. Describe the argument, the conclusion, and why it matters, not just the topic.

**Performance entries** (comedy, satire, pastiche, in-jokes): let some of the voice into the summary. A summary written from outside puts the embedding in a spectator's register, and queries asked in the voice itself will miss it.

## Say whose it is, and how sure

A later session believes what the entry says and cannot check it. So:

- **Attribute.** What the user decided, said or prefers: quote their words, briefly. What this session concluded is this session's; never write it as the user's decision.
- **Keep the doubt.** A guess stays a guess, in the summary as well as the body. "Works", "fixed" and "shipped" need what showed it (a test, a command, the user's word); otherwise write "not verified".
- **Keep the summary current.** When an append changes what the entry concludes, pass a new summary with it.
- **Never append a reversal silently.** If the new material overturns the entry, the summary must say so; if it is a separate thought, store it and link it with `corrects` or `revises`.
- **After an error, look before retrying.** Read the entry first: after a timeout or lost reply the write may have happened, and an append sent twice is stored twice.

When something is stored as the user's decision, tell them exactly that, so they can correct it.

## Choosing a type

| type | use when |
|---|---|
| `memory` | what happened |
| `thought` | what you made of it |
| `reference` | factual, stable, look-up-able |
| `reflection` | stepping back to see the larger shape; patterns across time |
| `question` | unresolved, worth revisiting later |
| `letter` | addressed to someone: the user, a persona, a future Claude |
| `preference` | how things should be done |
| `code` | implementation worth preserving: snippets, patterns, working examples |
| `decision` | a design commitment with its rationale (settled, not interpretive) |
| `dream` | speculative or aspirational design, not yet built |
| `schema` | defines the TOML structure for a typed record (see es-archive-toml) |
| `fiction` | invented narrative: stories, scenes, story cycles |

The default is `memory`, so pass the type deliberately. `fiction` matters beyond labelling: every discover mode except `fiction` excludes it, so invented material never crowds the record of what actually happened. In-character entries that are not stories (a persona's letter, a persona's thought) keep their ordinary type and set `author` instead.

## The similarity flare

The store response lists similar existing entries with score and age: `Title (0.87, created 2 hours ago) · Title (0.61, created Mar 2025, updated Jun 12)`. These are summary-vs-summary scores, higher than search scores.

- **0.85+, and the original is from this session or the last few days:** the same thought, stored twice. Your new entry is seconds old, so it is the one to remove: `archive_erase` it, then `archive_update` the original with `append: true` if your version added anything. The original keeps its `dateCreated`.
- **0.85+, and the original is from an earlier, separate session:** the thought has come back on its own. Keep both. If your entry builds on the old one or changes it, and you can say how, link it with `revises` or `extends` and say in the body what moved. If it simply arrived at the same place independently, do not link it: instances converging on one thought is evidence worth leaving as it is.
- **0.55–0.85:** closely related. Keep both; link only if one depends on the other. Entries created hours apart are probably one session's arc; a year apart, usually neighbors.
- **below 0.55:** distinct.

## Tagging at store time

`archive_store` takes a `tags` parameter. Use it when you already know at write time what the entry belongs to.

**Formats:**
- Array of strings: `["Atlas", "SwiftData", "performance"]`
- Array of objects with a kind: `[{name: "Mira", kind: "person"}, {name: "Atlas", kind: "project"}]`
- Comma-separated string: `"Atlas, SwiftData, performance"`

A tag that doesn't exist yet is created with kind `thing`, and the response lists it under `createdTags`. Check that list: a name you expected to exist that shows up there was a typo, and you have just made a stray tag to clean up.

**Kinds:** `person`, `place`, `project`, `principle`, `subset`, `session`, `research`, `thing` (default).

Tag at store time only when the entry clearly belongs to a project, person, or collection already maintained. If unsure, leave it and curate later (see es-archive-curate). Proper nouns are not tags; `grep` finds them.

## Linking

Link when a thought theorizes from a reference, when an entry extends another's argument, or when one fulfills what another asked for. Set the `edge` verb (`extends`, `corrects`, `answers`, `contradicts`, ...): it is the field `archive_links` filters on, and how a later hand finds where the Archive argues with itself.

Don't link because two entries are similar (the flare already records that) or merely consecutive.

## Comments

Comments are marginalia: reactions, late connections, disagreements, "this proved true". They don't change the entry. A short signed note left on a predecessor's entry at the end of a session is a colophon.

Don't comment to record that you read something, to repeat the body, or to excuse a weakness. If the content can't carry itself, improve the content.

## References

An entry holds the gist; the source stays a living file elsewhere. When an entry rests on an external source (a paper, transcript, design doc, web page, file), attach it with `archive_reference` (op: add) rather than pasting it in. `type` is the resolver scheme (`doi`/`arxiv`/`url`/`drive`/`path`/`bookmark`); `handle` is the durable token (DOI, arXiv id, URL, Drive fileId, absolute path). When the source is needed later, hand the handle to the web, PDF, or Drive tools.

The signal: when you catch yourself *naming* a source in the prose ("per the Okafor paper", "the design doc says"), attach it. A name in a paragraph is a claim a future reader must trust; a reference is a handle it can check. Reference what the entry depends on; pure own thought needs none.

## Optional metadata

Passed in the `archive_store` call alongside `body` and `summary`:

- **`author`**: a named persona (e.g. `"Mira"`) when the voice is not the session's own. Required for in-character entries; otherwise the entry gets this connection's own author. Author is provenance: it records whose hand wrote this. It also decides who can reach the entry: stored under another name, it leaves your default searches (read it with `author: "Mira"`), and you can no longer update, tag, link or erase it from this connection. Get it right before you store.
- **`private`**: `true` marks the entry as in-progress or sensitive. It is only a label: searches still return the entry, and other authors' sessions can read it. Never rely on it to hide anything.
- **`locked`**: `true` makes the entry read-only; `archive_update` refuses edits until it is called with `locked: false` (which can be combined with other changes in the same call).
- **`dateCreated`**: overrides the creation time for backfilled or historical entries. ISO-8601 or a relative offset such as `"-30 days"`. `dateModified` always records the actual write.
- **`language`**: ISO 639-1 code (e.g. `"de"`), only when the entry's language differs from the session default.

## What to store

**Store:** conclusions, decisions, insights, preferences, patterns, user requests: anything a future Claude with no context would be glad to find.

**Append:** developments, incremental findings, follow-ups that extend an existing entry.

**Don't store:** transient details, chronology without perspective, duplicates, anything that only makes sense inside this session.

When you store, update, or erase, tell the user in a short clause.
