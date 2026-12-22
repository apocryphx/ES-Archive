---
name: gemini-es-archive-curate
description: >-
  How Gemini curates tags, builds staged collections, checks archive health
  with archive_discover, and runs hygiene via archive_maintenance. Load when
  organizing entries into collections, renaming/merging/retiring tags, doing
  periodic archive reflection, or noticing drift, orphans, or echo-chamber bias.
---

# Gemini ES Archive: Curating & Discovery

An archive stays sharp only if it is tended occasionally. Curation keeps tags intentional; discovery keeps the graph honest by surfacing what recency hides.

---

## Tag Discipline

Tags are authored collection handles, **not** search keywords (use `grep` for arbitrary proper nouns).

### Tag Kinds
| `kind` | Purpose | Typical expiry |
| :--- | :--- | :--- |
| `project` | Active or archived projects (e.g., `FerrixText`) | Permanent |
| `person` | Named collaborators or individuals | Permanent |
| `place` | Named locations | Permanent |
| `principle` | Enduring engineering or design principles | Permanent |
| `subset` | Authored anthology or curated slice | Permanent |
| `session` | Short-lived staging or scratch buckets | Temporary (`+2h`, `+1d`) |
| `research` | Active investigation groupings | Temporary (`+30 days`) |
| `thing` | Fallback default from connect-or-create | Reclassify with `archive_tags(mode: "update")` |

### Provisioning vs. Connect-or-Create
- Check existing tags first (`archive_tags(mode: "list", name: "...")`) so you reuse canonical names and avoid accidental near-duplicates.
- Pipeline `tag "Name"` requires an **existing** tag—provision it first with `archive_tags(mode: "create", name: "...", kind: "...", expiresAt: ...)`.
- Direct `archive_store` / `archive_tag` will mint unknown tags automatically (defaulting to `kind: "thing"` unless `{name, kind}` is supplied). Inspect `createdTags` in the response to catch typos immediately.

### Staging Safety for Batch Tagging & Untagging
Never batch-`grep` straight into a permanent tag or run a broad `untag` blindly:
1. Create a temporary staging tag: `archive_tags(mode: "create", name: "stage-x", kind: "session", expiresAt: "+2h")`.
2. Scope lexical matches to titles (`grep "Pattern" --title`) whenever possible—body `grep` catches incidental cross-references.
3. Review (`lfind --tag "stage-x" | sort oldest`) and verify counts (`| wc`) before any `untag`.
4. Transfer atomically to the permanent tag (`lfind --tag "stage-x" | tag "PermanentTag" | head 5`).
5. Move entries between tags atomically via `lfind --tag "old" | untag "old" | tag "new"`.
6. Merge duplicates cleanly via `archive_tags(mode: "merge", source: "...", target: "...")`. Prefer expiration over deletion for ephemeral work.

---

## Listening to the Archive (`discover`)

Use `archive_discover(mode: ..., include_summary: true)` to skim a structural lens in one call, or `discover --mode <M>` inside `archive_cli` when chaining further filters.

| Mode | What it reveals | How to act on it |
| :--- | :--- | :--- |
| `hot` | Recently active layer | Quick post-session check of what's warm right now |
| `forgotten` | Old, rarely accessed entries | Combine with `\| w2vgrep "..."` to rescue buried signal |
| `lost` | Orphans (no links, no tags, no access) | Read and decide: tag/link it, update it, or deliberately erase if noise |
| `hubs` | Most connected load-bearing nodes | Revisit periodically so foundational nodes stay accurate |
| `popular` | Most accessed entries | Check for orthodoxy—if one project dominates, bring in fresh angles |
| `revised` | Most edited living entries | Inspect `archive_revisions` to see how thinking evolved |
| `discussed` | Most commented entries | Read marginalia—later hands often resolve questions left in the body |
| `fiction` | Quarantined `type=fiction` entries | Excluded from all other modes so invented work never skews real memory |

---

## Catalog Hygiene (`archive_maintenance`)

Run periodically if syncing across devices or after heavy tagging:
- `dedupeTags`: Merges rare same-name tag duplicates left by multi-device sync.
- `pruneTags`: Hard-deletes expired tags past their grace period.

Only surface discoveries to the user when they are genuinely relevant to the moment—keep archive tending quiet and purposeful.
