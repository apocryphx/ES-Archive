# Multi-Persona ES Archive — Design Record

**Status:** Implemented and shipping.
**Audience:** Anyone changing how entries are scoped or stamped.
**History:** Written in June 2026 as an implementation brief, by the Claude instance that designed it with Kolja. Revised in November 2026 to describe what was built. The original brief bound personas to listening ports; the stdio app that shipped binds them to connections instead. The rationale and the scoping rules are unchanged.

The full design dialogue is in the Archive: search for the decision entry on the author table versus CloudKit zones (June 2026).

---

## 1. Why this exists

**The goal:** let one ES Archive host several AI personas — Claude, ChatGPT, a local model, and future ones — where each persona sees and writes to *its own* scoped slice of one shared store, with correct authorship, and new personas can appear at runtime without a rebuild.

**Rejected — CloudKit zones / containers.** `NSPersistentCloudKitContainer` manages its own fixed private zone per store; it has no API to mint arbitrary private zones on demand. Its unit of isolation is the CloudKit *container*, declared in entitlements at **build time** — so "new persona" would mean a rebuild, not a runtime gesture. True on-demand zones require dropping to raw CloudKit and owning the sync yourself — too heavy, and it would make even *specific, opt-in* cross-persona sharing impossible, whereas a shared store keeps that door available for later.

**Rejected — cloning the app per persona.** This was done once as a stopgap (a cloned target pointed at a separate iCloud container). It worked but did not scale and fragmented the codebase. That target is gone.

**Chosen — one shared store, soft scoping by the existing `author` field, with the tenancy boundary moved *up* into the query layer.** The connection a request arrives on *is* the identity. Adding a persona is a client configuration with a new `--author` value: no rebuild, no container, no entitlement change.

**The deeper win — it ends misattribution at the root.** Every earlier author bug (the factory stamping one name for everyone; a forgettable optional `author` parameter; per-build defaults) came from authorship being *asserted* by the caller, which drifts: the AI forgets, misspells a name, or cannot reliably name itself. Deriving the author from the **channel** takes the claim out of the AI's hands. The client's configuration names the persona once; every request on that connection carries it.

---

## 2. Core principles

- **The channel declares identity.** A session names its persona when it is launched; tools never ask the model who it is.
- **Provenance is singular.** `author` stays a scalar field, authoritative. Never model authorship as many-to-many — it re-blurs the thing this design made reliable.
- **Soft scoping, not a security boundary.** Everything runs as one user on one Mac. Scoping keeps personas from seeing or overwriting each other by accident; it does not defend against a client that deliberately launches with another persona's name.
- **Privacy is the default.** No connection sees another persona's entries. The human's Archive Scope window is the one witness view, and it is read-only.

---

## 3. How it works

- **Declaring a persona.** A client launches the app with `--author <name>` (`Stdio/ESStdioMain.m`). The Connect window generates each client's configuration with its own value; without the flag the session falls back to the `ESDefaultAuthor` Info.plist key, "Claude".
- **Carrying it to the engine.** The first session to start hosts the engine. Every later session relays to it over the engine socket and repeats its author in a one-line handshake when it connects (`Stdio/MCPSocketClient.m`, `Server/MCPUnixSocketServer.m`). The host dispatches each peer's requests under that peer's author, never under its own.
- **One scope per request.** `ESRequestScope` is built for every request and threaded through dispatch to the tools. Its author is never nil: provided author › `+[CDMemory defaultAuthor]` › `"AI"`.
- **Read scope (fail-closed).** `+[ESMemoryToolBase scopePredicateForAuthor:]` is the one place scoping is spelled: `author == <scope author>`, exact match. A nil or empty scope yields a never-match predicate, not an unscoped fetch.
- **Write stamp.** `+[ESMemoryToolBase effectiveAuthorForScope:explicit:]`: explicit tool argument › scope author › `ESDefaultAuthor` › `"AI"`. Used only when creating entries, comments and attachments.
- **Mutations.** Update, erase, tag, untag and link resolve their target through the same scoped lookup. A persona cannot resolve another's entry, so cross-persona mutation is blocked without a per-tool guard. The explicit author argument never widens a read or a mutation.

---

## 4. Resolved decisions — do not relitigate

1. **No all-access connection.** Any future cross-persona access must be **specific** (shared to a named persona), never blanket.
2. **Similarity flare is scoped.** A persona's "similar" stays its own.
3. **Author resolution order** is as given in §3.
4. **Personas are not pre-created.** A persona exists exactly as long as it has entries. The Personas window offers two operations over those that exist: delete (with all of its entries) and merge (re-stamp one persona's entries onto another).

---

## 5. Two gotchas, same root

1. **Centralize or leak.** Scope in one place, applied to every surface. A scoped search beside an unscoped discover is the classic bug.
2. **Route every path through the scoped lookup**, reads and mutations alike, including pipeline stages that build their own fetch.

---

## 6. How it is tested

`Testing/pipeline-scope/run.sh` runs two authors against one engine, one hosting and one relaying, and checks that neither can read, count, tag or anchor on the other's entries. It runs the real Debug binary in an isolated home directory with an empty store. Extend that drill when adding a tool or a pipeline stage that fetches entries.

---

*The handoff rode the rails this project is about: the design rationale lives in the Archive, retrievable by an instance with no memory of writing it.*
