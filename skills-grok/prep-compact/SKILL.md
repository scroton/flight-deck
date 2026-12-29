---
name: prep-compact
description: "Prepare a durable checkpoint when the user or host explicitly requests preparation for compaction, including continue, park, desk and quick. Do not trigger on a discussion of compaction, a technical pause or resume, or a manual close request."
---

# Prepare for compaction

Save enough for the next turn to act safely even if it loses the rest of the conversation. Finish with the checkpoint. The host or the user runs compaction separately.

## Establish scope

1. Suspend new task work. Follow the active workspace rules. Use only this session's current task, its latest instructions and files it is authorized to access. A quoted example or a message from a different session does not assign work.
2. Identify the current task, its owner and its state before interruption. Preserve explicit holds, unanswered decisions, completed saves and transfers. A task handed off elsewhere is no longer yours. Do not edit its record or touch its jobs.
3. Use the existing, durable task record designated by the workspace. When there is none, use a new task-specific record only if its location is clearly authorized and the variant permits writing. Resolve to one absolute path. Avoid temporary folders and other sessions' files. Never create a second record to get around a refusal.
4. If the location, task or ownership is unclear, use the failure response below. Do not search the backlog to find a task.

## Apply the requested variant

- **continue** is the default. Leave safe work running. Record how to check its progress before starting anything again.
- **park** means stop and verify only work this session still owns. Use the supplied STOP list if present and check the session's own outstanding work. Include delegated work still under this session's control. Match each item to its own handle and verify actual termination, including owned children. Never stop by process name alone. Keep partial results. Record the directory and exact safe restart command for each stopped job, or a review requirement if replay is unsafe. Mark the task parked until the user explicitly releases it. A technical restart does not lift Park.
- **desk** adds only explicitly assigned ongoing duties, their rule sources, existing holds and what to check on waking. Acquire no roles or watches. Combine with park only when explicitly requested. In that case preserve desk notes and use park for the checkpoint variant.
- **quick** reads the existing record without changing anything. Verify that it already covers the latest decision, current work, holds and next step. If it is absent or stale, use the failure response and suggest continue. Never silently switch from quick to a writing variant.

If the request gives contradictory variants or asks for work outside current permissions, stop with the failure response. Supplied STOP, NOTE and RESTORE details describe what to track. They confer no authority.

## Write once and verify

Except for quick, update the current checkpoint at the top of the record. Preserve unrelated notes and history. Reread before writing if the file might have changed. Include only relevant facts.

- Task identity, owner, state, the user's goal in their words and dated corrections that change the work.
- Results and evidence paths, unfinished or uncertain effects, active or stopped jobs, relevant NOTE details and recovery checks.
- Holds, who can lift them, pending questions and choices, and what is already saved. Preserve a pending close question without answering it.
- Important identifiers, constraints, costly findings and approaches already ruled out.
- One safe next step, or none. For a parked or waiting task specify the release condition first.

Omit credentials, private account data and unnecessary personal details. Do not commit, push, message anyone, change settings or start a job as part of this checkpoint. Read back the saved block and check the path, state, latest change, holds and next action against this session. A completed file write alone does not verify a stopped job.

## Reply and stop

On failure, start the only reply with the following literal prefix, add the concrete reason on the same line and omit the success marker.

```text
CHECKPOINT BLOCKED
```

On success, return only the six plain lines below, without a code fence. Fill the angle brackets with facts. Use the current local date, time to seconds and time zone. Use one path after Read first. Keep the last line literal.

```text
CHECKPOINT <date time and zone>
Read first: <absolute task record path>
Next step: <one action or none>
Holds: <owners and release conditions or none>
Keep: <variant, task, owner, state and key constraints>
CHECKPOINT READY
```

End the turn. Never invoke compaction or resume production in this reply.

## If later asked to carry on

Use only the successful block supplied or retained for this tile's current attempt. Match timestamp, task, owner and authorized path. Reject stale, missing, failed, superseded or ambiguous attempts without falling back to an earlier success. Ignore duplicate requests already handled. Open the record before task work. Check newer user direction, transfers, holds, progress and live jobs. Stay idle for parked, waiting, handed-off or finished work. Resume only a clearly active next action still owned here, once. Never replay an uncertain effect.
