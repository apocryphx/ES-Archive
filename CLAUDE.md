# ES Archive — notes for Claude

- **Skills:** edit only `skills/claude/`. `skills/codex/` belongs to Codex; never
  modify it. Deploy with `scripts/sync-skills.sh`. See `skills/README.md`.
- ObjCTokenizer lives in a sibling folder (`../ObjCTokenizer`) so other projects
  can share it, not a submodule. It is a subproject of `ES Archive.xcodeproj`,
  which builds on its own.
- There is one app target, the stdio `ES Archive MCP`. The HTTP Server target was
  removed; the tag `last-with-server-target` is the last commit that has it.
- **Agents:** `.claude/agents/` holds read-only roles over the Archive
  (librarian, gardener, curator, scribe). They load `skills/claude/` and never
  restate it; see `.claude/agents/README.md`.
