# ES Archive — notes for Codex

- **Skills:** edit only `skills/codex/`. `skills/claude/` belongs to Claude; never
  modify it. Deploy with `scripts/sync-skills.sh`. See `skills/README.md`.
- ObjCTokenizer lives in a sibling folder (`../ObjCTokenizer`), not a submodule.
  It is a subproject of `ES Archive.xcodeproj`, so the project builds on its own;
  `ES-Archive.xcworkspace` wraps the same project.
- There is one app target, the stdio `ES Archive MCP`.
