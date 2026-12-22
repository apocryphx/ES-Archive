# The main session writes; an agent reads

*December 21, 2026. Status: `--tools` is built, not released. The setup below is not switched on anywhere.*

## Decision

A main session needs three Archive tools: `archive_store`, `archive_update` and
`archive_link`. Questions go to the `archive-reader` agent, which has its own
connection. There is no writer agent.

Kolja asked for agents that keep intermediate results and tool definitions out
of the main context. The rest is what the measurements suggested.

## Why

- **Reading was the cost.** It was about 78% of Archive traffic in main sessions
  since September 18. In a 20-question trial (one run each) both ways answered
  20 of 20; the main context grew by a median of 16,576 tokens searching
  directly and 1,674 asking the reader. The reader was slower: 21 s against 11.5 s.
- **Writing was not.** 155 of 169 appends went to an entry the same session had
  already written to: nothing to search for, nothing to decide. A writer agent
  was estimated, not measured, to save about 1,000 tokens in a session with four
  writes, and it adds ways to lose or repeat text.
- **A writer cannot catch the worst error**, a session's own conclusion stored as
  the user's decision. Only the session heard the conversation.

A writer may still pay for a closing batch of several entries to place and link.

## Setup, once a build with `--tools` is installed

1. Install the reader: `cp .claude/agents/archive-reader.md ~/.claude/agents/`.
2. Give the main connection the extra arguments
   `--tools archive_store,archive_update,archive_link`.
3. Put the rule below where every session reads it, such as `~/.claude/CLAUDE.md`.

Step 2 takes tools away from the librarian, gardener, curator and scribe, which
use the main connection. Give each its own `mcpServers` entry first, as the reader has.
Older builds ignore `--tools` and offer everything.

## The rule

> **ES Archive.** For anything from earlier sessions, ask the `archive-reader`
> agent one self-contained question. Before storing on a subject that may have
> history, ask it "is this already recorded?".
> Save with `archive_store`, or `archive_update` with `append: true` when you know
> the entry. First line: a findable title, no date. Summary: two to four plain
> sentences with the conclusion; renew it when an append changes that.
> Say whose each claim is: quote the user's decisions, never present your own
> conclusion as theirs, keep doubts as doubts, and write "not verified" unless
> something showed it.
> After an error, ask the reader what is stored before sending it again.
> Tell the user in a clause what you stored.
