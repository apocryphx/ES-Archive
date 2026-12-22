---
name: gemini-es-archive-records
description: >-
  How Gemini stores, queries, and updates structured TOML records and schemas
  in ES Archive (project state snapshots, live task lists, structured tracking
  records). Load when storing or modifying discrete key/value state meant to
  be queried by field value via grep rather than narrative prose.
---

# Gemini ES Archive: Structured Records (TOML)

Most archive entries belong in plain prose (`memory`, `decision`, `reflection`, `thought`). Use **TOML records** only when an entry holds discrete, mutable state meant to be queried by exact field values and updated in place.

---

## Prose vs. TOML

- **Use TOML** for live project state snapshots, task trackers, schema definitions, or inventories where a future session will run `grep 'state = "ready"'` or `grep 'project = "FerrixText"'`.
- **Use Prose** for decisions, memories, debugging lessons, preferences, and reflections—anything meant to be read as narrative or found conceptually by `w2vgrep`.

---

## Conventions

1. **Line 1 is always a plain-text title** (not TOML). The server derives the entry title from line 1 regardless of body format.
2. **Declare `format = "toml"`** near the top so `grep 'format = "toml"'` finds every structured record.
3. **Keep the `summary` stable and descriptive.** Describe *what* the record tracks (e.g., *"TOML project state snapshot for FerrixText: active milestones, build status, and next app ideas."*), **not** volatile field values that go stale on the next update.
4. **Field naming**: lowercase `snake_case`, no abbreviations. Never use `type` as a TOML key (it collides with ES Archive's entry `type`); use `task_type` or `record_kind`.
5. **Use `type: "reference"`** for live state snapshots/task lists and **`type: "schema"`** for schema definitions (`for_type = "..."`).

### Standard Task Vocabulary
```toml
format = "toml"
project = "FerrixText"
updated = "2026-12-14"

[[tasks]]
title = "Build first app on FerrixText"
state = "ready"          # blocked | ready | in_progress | done
task_type = "code"       # code | writing | design | research | review
energy = "creative"      # analytical | creative | relaxed | any
notes = "Core 3-tier framework complete with 186 passing tests."
```

---

## Querying & Updating In Place

- **Query by exact `field = "value"`** (single-quote the pipeline argument so double quotes need no escaping):
  - `lfind --tag "FerrixText" | grep 'state = "ready"'`
  - Use `archive_grep` with `context_lines: 5` and `title: "..."` to inspect the surrounding `[[tasks]]` block cleanly.
- **Update in place, never append TOML**:
  1. Call `archive_read` to load the current record.
  2. Modify only the changed fields; preserve all other fields and formatting.
  3. Call `archive_update` with `append: false` (full replace) and a brief `reason`. Replacing creates an automatic revision snapshot in `archive_revisions`, so state history is preserved without spawning duplicate entries.
