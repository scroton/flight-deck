---
name: summarize-ask
description: >-
  Use when the user wants this session to account for itself on a page: "/summarize-ask", "summarize ask", "summarize
  what you did and decided", "what did you do since I last wrote", "what did you assume", "sum it up as an ask". Makes
  one summary page (what was done, what was decided, how their words were read) with optional comment boxes, and real
  questions only where something needs an answer. They can comment, answer or dismiss it.
---

# summarize-ask

One page that tells the user what happened since THEY last wrote: what you did, what you decided without them, and what
you took their words to mean. Nothing on it waits for an answer, except a question that really needs one.

It is a page of the `ask-page` skill (its script, its place in the Flight Deck). It is not a status report for others and
not a hand-off: change nothing, start nothing and finish nothing while you write it.

## Steps

1. **Find where it starts:** the last message the user wrote before this request. Read it from your own record, not from
   memory (after a compaction the older messages are gone from it): `<python> "<this skill's folder>/scripts/since.py"
   --session-id <your conversation id>`, with `BypassSandbox: true`. It prints that message, what they added since and the
   ones before it. If it finds nothing, take the last message of theirs that you can see. What they added while you worked on it
   belongs to it. These arrive like their messages and are not theirs: a line that starts with `[board`, with
   `[send page` or with `⟦⇄` (a connected session), "A note from the deck", "Carry on: open ...", a timer, a finished
   background task, and an order to compact. **Answers to an ask page are not a message
   either:** go back past them, and say in the summary what they answered and what you did with it. If they name another
   start ("since this morning"), use theirs.
2. **Gather from the record, not from memory.** After a compaction your memory is a summary: read your state file, the
   commits, the files and the messages sent since that point. Say only what you can point at.
3. **Write the spec** (below) in your scratch folder and build it with the ask-page skill's script, which sits beside
   this skill, with `BypassSandbox: true` (without it: exit 8, nothing done):
   `<python> "<skills folder>/ask-page/scripts/ask.py" --session-id <your conversation id> --name "<short title>" build <spec.txt>`.
   `<python>` is `python3` on a Mac or Linux, and on Windows the program's full path called PowerShell's way,
   `& "C:/<where Python is>/python.exe"`: a bare `python` or `py -3` there is often the Store's stub, which starts nothing.
4. **End the turn with the one line `build` prints.** Do not repeat the summary in the terminal.
   If `build` prints a `watch` line, start that watch in the background first.
5. **When something comes back:** the same `ask.py ... read <page id>`. Act on each comment and answer, then say in a line or two
   what you changed. Dismissed, or read with nothing to add: do nothing and say nothing.

## The spec

```
KIND summary
TITLE Summary since your message of 1:14 PM
SUMMARY
- The export runs again and the three late files are in.
- Not done: the monthly file, which waits for the new column names.

NOTE What I did
- Rebuilt the export and ran it twice; both runs gave the same 41 rows.
- The old script is switched off, not deleted.

NOTE How I read "send all of them"
I took it as the 3 late files, not the whole folder of 41.

NOTE Decisions I made without asking
- Kept the old column order, because two other sheets read it by position.

Q Old script
The old export script is off but still in the folder. Nothing calls it any more.
a*) Keep it for a week -- a quick way back if the new export fails
b) Delete it now -- one file less, and no quick way back
? Should the old script stay for a week?
```

- `NOTE <title>` is a **comment area**: a few lines, two buttons ("Not what I meant", "Explain") and a box. Leaving it
  empty is fine. A line `plain` in it leaves out the buttons (use it where they make no sense).
- `Q <title>` is a **question**, written by the ask-page skill's rules: context, options with what each one does, your
  recommendation, one plain question. Only when you cannot go on, or would rather not guess, without the answer.
  Most summaries have none. Never turn a comment area into a question to get a reply.

## What goes on it

Use the areas that have something in them, in this order, and leave out the rest:

1. **What I did**: results, not steps. What exists now that did not, and what was sent, published or changed for others.
2. **What went wrong**: what failed, what you had told them that was not so, what you corrected.
3. **How I read "<their words>"**: one area for each phrase of theirs that could have meant something else, with the
   meaning you acted on and what you did because of it. This is the part they cannot see anywhere else.
4. **Decisions I made without asking**: each with its reason in half a line, and how to undo it if that is not obvious.
5. **Not done, not checked**: what is left, what you did not test, what waits on whom.

Rules:
- **One thing per area when they may want to comment on it by itself.** Two to eight areas; a short stretch of work may
  need only one.
- **Each area stands alone.** They read it hours later with nothing else on the screen: say what a thing is, in their
  words; no code names, no "as above".
- **Plain about doubt.** "Not tested" and "I guessed" belong here. A tidy summary that hides them is worse than none.
- **Short.** One to five lines per area. If it does not help them correct you, leave it out.
- No secrets, and nothing they would not want on a screen others can see.

A newer summary replaces your older one. A page of questions of yours stays beside it: neither pushes the other out.
