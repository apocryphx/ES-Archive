# ES Archive — notes for Codex

- **Skills:** edit only `skills/codex/`. `skills/claude/` belongs to Claude; never
  modify it. Deploy with `scripts/sync-skills.sh`. See `skills/README.md`.
- ObjCTokenizer lives in a sibling folder (`../ObjCTokenizer`), not a submodule.
  It is a subproject of `ES Archive.xcodeproj`, so the project builds on its own;
  `ES-Archive.xcworkspace` wraps the same project.
- There is one app target, the stdio `ES Archive MCP`.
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
