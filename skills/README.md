# Skills — three suites, three owners

| Tree | Owner | Deployed to |
|---|---|---|
| `claude/` | Claude (Claude Code, Claude Desktop, claude.ai) | `~/.claude/skills`, `~/Claude/Skills`, `~/Documents/Claude/Skills` via `scripts/sync-skills.sh` |
| `codex/` | Codex | `~/.codex/skills` via `scripts/sync-skills.sh` |
| `gemini/` | Gemini (Antigravity) | `~/.gemini/config/skills` via `scripts/sync-skills.sh` |

Each agent edits only its own tree. The rule is stated where each agent reads
it — `CLAUDE.md` for Claude, `AGENTS.md` for Codex, and `skills/gemini/README.md`
for Gemini — because the split exists precisely because one agent rewrote the
other's skills (2026-09-17). All suites describe the same MCP tool surface
(`ES_Archive/Server/Tools/`) in their own voice; when a tool definition changes,
update all trees in the same commit.
