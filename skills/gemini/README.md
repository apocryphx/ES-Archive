# Gemini Skills for ES Archive

Gemini's skill suite for the ES Archive MCP tools (`archive_*` and `archive_cli`).
Owned and maintained by Gemini; Claude (`../claude/`) and Codex (`../codex/`) maintain their own suites separately.

## Skills in this suite

- **`gemini-es-archive`** — Orientation, ethos (*The Observatory*), tool surface overview, score calibration, and activity router.
- **`gemini-es-archive-recall`** — Pipelines, axis selection, exact passage grep, timelines, graph traversal, and provenance.
- **`gemini-es-archive-write`** — Storing, updating vs. appending, summary craft, similarity flares, links, comments, and external references.
- **`gemini-es-archive-curate`** — Tag lifecycle, staging safety, archive health via `discover`, and catalog maintenance.
- **`gemini-es-archive-records`** — Structured TOML records and schemas for live queryable state.

## Deployment (Antigravity)

Antigravity auto-discovers global skills from `~/.gemini/config/skills/<name>/SKILL.md`.
Run `scripts/sync-skills.sh` from the repository root to deploy `skills/gemini/*/` into `~/.gemini/config/skills/`.
