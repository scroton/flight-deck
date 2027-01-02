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

1. **Find where it starts:** the last message the user wrote before this request. What they added while you worked on it
   belongs to it. These arrive like their messages and are not theirs: a line that starts with `[board`, with
   `[send page` or with `⟦⇄` (a connected session), "A note from the deck", "Carry on: open ...", a timer, a finished
   background task, and an order to compact. **Answers to an ask page are not a message
   either:** go back past them, and say in the summary what they answered and what you did with it. If they name another
   start ("since this morning"), use theirs. If a compaction took that message from you and no record gives it back, start
   from the earliest point you can prove, and say on the page which point that is and what is missing.
2. **Gather from the record, not from memory.** After a compaction your memory is a summary: read your state file, the
   commits, the files and the messages sent since that point. Say only what you can point at.
3. **Write the spec** (below) as UTF-8 and build it with the ask-page skill's `scripts/render_page.py`, which sits beside
   this skill, exactly as that skill says for a tile or outside one. For a second summary in the same session give the
   `--session-id` the first one returned and the next `--round`: without them it counts as another session's, and the
   older summary stays open beside it.
4. **End the turn with one line** that says the summary is there and where: in a Flight Deck tile, the deck's asks tile;
   else the link to the page. Do not repeat the summary in the conversation.
5. **When something comes back**, read the answers file as the ask-page skill says. An area's answer has `"note": true`:
   act on each comment and answer, then say in a line or two what you changed. `"dismissed": true`, or no comment and no
   answer: do nothing and say nothing.

## The spec

JSON, as the ask-page skill's, with `"kind": "summary"` and comment areas (`"note": true`) among the items:

```json
{
  "kind": "summary",
  "title": "Summary since your message of 1:14 PM",
  "summary": ["The export runs again and the three late files are in."],
  "items": [
    {"note": true, "title": "What I did", "context": ["Rebuilt the export and ran it twice; both runs gave the same 41 rows.", "The old script is switched off, not deleted."]},
    {"note": true, "title": "How I read \"send all of them\"", "context": ["I took it as the 3 late files, not the whole folder of 41."]},
    {
      "title": "Old script",
      "context": ["The old export script is off but still in the folder. Nothing calls it any more."],
      "options": [
        {"key": "a", "label": "Keep it for a week", "consequence": "a quick way back if the new export fails"},
        {"key": "b", "label": "Delete it now", "consequence": "one file less, and no quick way back"}
      ],
      "recommend": "a",
      "question": "Should the old script stay for a week?"
    }
  ]
}
```

- An item with `"note": true` is a **comment area**: a few lines, two buttons ("Not what I meant", "Explain") and a box.
  Leaving it empty is fine. `"plain": true` leaves out the buttons (use it where they make no sense).
- An item without it is a **question**, written by the ask-page skill's rules. Only when you cannot go on, or would rather
  not guess, without the answer. Most summaries have none. Never turn a comment area into a question to get a reply.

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
