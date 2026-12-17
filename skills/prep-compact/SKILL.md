---
name: prep-compact
description: >-
  Use when a session is about to be compacted, moved to another account or restarted and must land its state on disk
  first: "/prep-compact", "prepare for compaction", "commit everything to file, you're about to get compacted", "park
  and compact", or the Flight Deck's "Prepare for compaction". Variants: continue (default), park, desk, quick.
---

# prep-compact

The user is about to compact this session, move it, or restart the computer. You know what it needs to carry on; the
summariser does not. Put that in ONE durable file, then end with ONE reply whose CHECKPOINT block names the file. The
`/compact` line tells the summary to lead with that block, so the block survives and the next turn opens the file.

A dump of everything at the last minute adds little. What counts is the pointer: a file the summary names, in a place a
restart cannot empty.

## The argument picks the variant (none = `continue`)

| argument | use it | adds to the steps below |
|---|---|---|
| `continue` | compact and carry on | nothing |
| `park` | before an account move, a restart of the computer, or the night | stop what this session runs (background shells, monitors, loops, scheduled wakeups, workflows); list each in **Stopped** with the command that starts it again; check that a stopped job which writes live data is really gone |
| `desk` | a long-running session: a watch, a monitor, an on-call or review desk | a **Standing rules** section: each rule in force and where it is written down, every pending hold, what to check on waking |
| `quick` | the home file is already current | write nothing; check that the file exists and holds the last change, then reply. Missing or behind: do `continue` |

`desk` and `park` combine: do both. If the user's message also asks for something else, do that first; the checkpoint
reply is always last.

## 1. Pick the ONE home file (first that applies)

1. Work in a repository that keeps work notes (its `CLAUDE.md` or docs say where): this branch's own note.
2. A folder this session already writes its run to, with a STATE.md, RESUME.md or similar: that file.
3. Otherwise a new `RESUME.md` in a folder for this task, where the user keeps such work; with no such place,
   `~/claude-work/<YYYY-MM-DD> <topic>/RESUME.md`. List the folder first: if another session's RESUME.md is there, name
   yours `RESUME-<your session's name>.md`.

Never the scratchpad or a temp folder: a restart can empty it. Not a new file in a repository that does not expect one.

## 2. Write the RESUME HERE block at the top of it

Replace this session's previous block; the history stays below. A section only when it has content:

- **Goal**: one line, in the user's words where possible.
- **Now**: what is in flight, and the exact next step.
- **The user's decisions this session**: the date, their words (a short quote), what it changes.
- **Holds and waits**: what is held, on whom, and what lifts it.
- **Open IDs**: pull requests, tickets, run and session ids, message links, file paths still in play.
- **Learned**: what cost time, and what not to try again.
- **Done**: one line per finished item, with where the evidence is.
- (`desk`) **Standing rules**. (`park`) **Stopped**, each with its restart command.

No passwords, tokens or keys in it.

## 3. Land the rest where it belongs

- Finished changes in a repository: commit them if the project's rules and the user's instructions let you. Otherwise
  leave them and name them under **Now**. Never push, merge or deploy for this.
- A lasting fact or rule: where the user keeps those (the project's `CLAUDE.md`, the session's memory), not only here.
- A wait on another person: under **Holds and waits**. A hold kept only in the conversation is easily lost.

## 4. Reply last: at most about 12 lines, then the block and the compact line

````
```
CHECKPOINT <YYYY-MM-DD HH:MM>
Read first: <home file path>  (+ any other file to open before acting)
Next step:  <one line>
Holds:      <each hold and what lifts it, or "none">
Keep:       <ids, names, numbers the next turn needs at hand>
```
Ready. Compact with:
/compact Lead the summary with the CHECKPOINT block from your last reply, verbatim, and open its Read first file before acting; keep the user's rulings, numbers, holds, open IDs, and exact next step in full, and summarise finished work to one line each.
````

For `park`, also say in one line what you stopped. Then stop: no more tool calls. When the Flight Deck's menu asked for
this, the deck types the `/compact` line by itself.

## After the compaction

When the summary or the kept messages hold a CHECKPOINT block, open its **Read first** file before any other action, then
go on from **Next step**. After `park`, check what is already running before starting anything from **Stopped**:
scheduled jobs can survive a move, and starting one twice is worse than late.
