# ES Archive — notes for Claude

- **Skills:** edit only `skills/claude/`. `skills/codex/` belongs to Codex; never
  modify it. Deploy with `scripts/sync-skills.sh`. See `skills/README.md`.
- ObjCTokenizer lives in a sibling folder (`../ObjCTokenizer`) so other projects
  can share it, not a submodule. It is a subproject of `ES Archive.xcodeproj`,
  which builds on its own.
- There is one app target, the stdio `ES Archive MCP`. The HTTP Server target was
  removed; the tag `last-with-server-target` is the last commit that has it.
- **Shared core library (`ESArchiveCore.framework`):** targets `ESArchiveCore` and
  `ESArchiveCoreTests` (scheme `ESArchiveCore`) hold the transport-free, UI-free
  core (Core Data schema/stack, vector engine, EmbeddingGemma submodule, 22
  operations, pipeline, `ESWriteGuard`, voice profiles) and are consumed by both
  `ES Archive MCP.app` and sibling `../Apertura/Apertura.xcworkspace`. Keep
  `Electric_Sheep_1_1.xcdatamodel` at `codeGenerationType="none"` (properties,
  `@dynamic`, and `+fetchRequest` live in `CD*.{h,m}`, with `CDMemory.private`
  guarded by `#ifndef __cplusplus` for Obj-C++ module verification) and keep
  `SKIP_INSTALL = YES` on `ESArchiveCore` so Mac App Store archives stay clean.
  `ESArchiveCoreTests` uses in-memory/temp-SQLite stores by default; the opt-in
  live CloudKit smoke test runs only when `ES_LIVE_SMOKE_TEST=1` under the
  `"Testing"` persona.
- **Agents:** `.claude/agents/` holds read-only roles over the Archive
  (librarian, gardener, curator, scribe). They load `skills/claude/` and never
  restate it; see `.claude/agents/README.md`.
