---
name: end-session
description: "Prepare the current session for manual close when the user or host explicitly requests End Session, a fast wrap-up or a last save before closing. Use for the answer to a pending close question. Exclude ordinary task completion, handoffs, compaction, restarts and discussion of this skill."
---

# Prepare for manual close

The user decides when to close the tile. Never close it yourself. Review this session once. The final reply should contain only what the user needs to know now.

## 1. Establish what is still yours

- Follow current workspace rules. Use this conversation and the authorized artifacts needed to verify its work. Never sweep other sessions, accounts, global reminders or the backlog.
- Leave parked, dismissed and transferred work alone and out of the reply. Distinguish an independent handoff from delegated work still owned here. A mention does not establish ownership.
- If returning to an unanswered close question, use the saved progress. Check whether the user already answered, skipped or canceled. Never run completed steps again. If the user resumed ordinary work, discard the earlier readiness signal and wait for a fresh close request.

## 2. Preserve work and verify shutdown

Finish authorized local saves. Preserve edits and partial results in approved durable locations. Before finalizing outputs, stop only work this session still owns, using the supplied STOP list if present and this session's outstanding work. Confirm shutdown with task-specific handles or other reliable evidence, including owned children. Never stop by process name alone or treat an interrupted turn as proof of exit.

Update the existing authorized task record as applicable. Include results, paths, holds, unfinished effects, any NOTE details and safe restart instructions, plus a next step if needed. Record genuine outstanding user decisions there once. Do not invent a record for an empty session. Verify saves by reading back the relevant content.

Do not send messages, publish, commit, install, change settings, widen access, copy private account data or start unrelated work. Never save secrets. A close request grants no extra permissions.

**What this session made on the computer** (a worktree, a test server, a temporary folder) is not removed here: from inside the sandbox you cannot see which other programs use a thing, so you cannot show that nobody needs it. Write down what you create when you create it: its full path, or the process with its id and start time. At the close, stop only processes you can still identify that way, and name the rest once under "Left for you", with its path and whether the work in it is saved. Never name anything whose maker you would have to guess.

## 3. Preserve learning at the right scope

Check only the relevant editable sources. Follow workspace authoring guidance. Keep task progress separate from lasting instructions.

- **Corrections.** Apply a clear correction as soon as practical without asking again. By close, verify that the actual lookup, instruction, script, template or memory now says the right thing. Replace stale guidance at its source, including any relevant summary that would still mislead. Skip already correct entries. A permanent folder correction for one project belongs there. A one-time exception changes no future default.
- **Memories.** Merge lasting preferences and decisions into the appropriate approved memory location. Avoid duplicates. Keep project choices local. Do not assume a global memory store or indexing hook exists.
- **Existing skills.** Even for routine work, compare the skill actually used with corrections, repeatable fixes and better verified checks from this session. Amend a matching editable skill before creating another. Preserve unrelated behavior.
- **New skills.** A substantial reusable procedure can qualify after one successful run. If none fits and writing is permitted, create a focused skill with a SKILL.md containing name and description frontmatter, when to use it, inputs, steps, pitfalls and verification. Include reusable scripts or templates only when useful and authorized. Separate tested steps from assumptions. Skip trivial captures.

Read back every change. Check consistency, scope and references. Do not edit protected or generated copies. If the source is restricted, preserve the correction or proposed skill as a clearly labeled draft in an approved location when allowed. In a deck tile that location is the skill-drafts folder the `deck` skill names: the deck shows the draft to the user, who installs or discards it. Record any remaining gap. Never present a draft as installed or claim an untested behavior works.

## 4. Ask only when it helps

Ask when intent or scope is genuinely unclear. For a broad or consequential change, even slight ambiguity is enough. Size alone does not require confirmation. Finish independent saves first and defer the disputed change.

Group related questions in one short turn. Give each decision its own context, options with consequences and one plain question at the end. Keep the context beside each question. Prefer a reviewable page for a long session, consequential choice or detailed reply. Use ask-page when available, or keep each card together in plain text. Reserve a picker for simple low-risk choices. Ignore preselection and drafts. For example:

> You changed the export setting for this run. Keeping it local leaves other work unchanged. A project preference affects later exports here. Changing the shared skill affects every project using it. Which scope did you intend?

Record the pending question, choices and completed saves in the authorized task record if applicable. Wait without either close marker. On restart, show an outstanding question once if the restore has not already shown it. On answer, finish only outstanding steps and verify the change. An explicit skip keeps the change task-only. Silence never grants permission.

## 5. Return the shortest true result

If shutdown or a required save fails or cannot be verified, start the reply with this literal prefix and add the specific reason on the same line. Omit the success marker.

```text
CLOSE BLOCKED
```

Otherwise mention a material result or pending draft only when useful. Include "Left for you" only for action the user still needs to take from this session. No recap, empty headings, routine bookkeeping or unrelated reminders. End with the exact standalone line below, without a code fence. This line alone is enough when nothing needs attention.

```text
SAFE TO CLOSE
```

Stop. Readiness applies only to this completed close request. It never authorizes automatic closure.
