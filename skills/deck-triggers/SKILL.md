---
name: deck-triggers
description: >-
  Use when a task prompt names a Flight Deck (Claude Deck) trigger and the condition for it: "when the build passes,
  set the trigger `ci_green`", "raise `migration_ok`", "flip/clear the deck trigger". Not for a trigger
  the prompt does not name.
---

# Deck triggers

A **trigger** is a named boolean the Flight Deck keeps on this machine. Its purpose is to hand off work
between sessions without a human in the loop:

- Another Deck session (or you, later) has a **triggered special prompt** gated on a trigger name — a
  message the user wrote, waiting for that trigger to go true.
- When you set the trigger true, the deck types that waiting prompt into its session the next time the
  session is idle at its prompt. One session decides *"the condition is met"*; another gets told what to
  do about it.

You only act on a trigger when **your own task prompt names one and gives the criterion**. You are the
judge of whether the criterion is met — that is the whole point of routing it through a Claude session
rather than a shell check.

## Set or clear a trigger

Run the bundled tool (in this skill's `scripts/` dir):

```
node scripts/deck-trigger.js <name>          # set it TRUE  (criterion met)
node scripts/deck-trigger.js <name> off      # set it FALSE (retract / reset); the word off, never --off
node scripts/deck-trigger.js --list          # see the current triggers
node scripts/deck-trigger.js --help          # flags: --dry-run, --self-test
```

(Give the full path to `scripts/deck-trigger.js` if your working directory is elsewhere. The script needs
only Node and the deck's data folder, which it locates itself; set `CLAUDE_DECK_USERDATA` if the deck runs
with a non-default `--user-data-dir`.)

- `<name>` is a short slug: letters, digits, `.` `_` `-`, up to 64 characters. Use exactly the name your
  prompt gave you.
- Setting a trigger that is already true does nothing new (the delivery already happened on the rising
  edge). To make a gated prompt fire *again*, clear it (`off`) and set it true once more.

The tool writes a small file into the deck's own data folder (`<userData>/trigger-inbox`), which the deck
watches and applies within seconds. **If the deck is not running, the change waits there and is applied
the next time it starts** — so it is safe to set a trigger whether or not the deck is up.
`--list` reads the deck's applied `triggers.json`, so a change still queued in the inbox does not show there yet.

## When to set one — and when not

- **Do** set the trigger the moment you have genuinely confirmed the criterion your prompt described.
  State in your normal output that you set it and why.
- **Do not** set a trigger your prompt did not name. Do not guess a name. Do not set one "to be safe" or
  because it seems related — a trigger firing starts or steers another session, so a false raise sends a
  real prompt into a real session.
- If you are unsure whether the criterion is met, say so and leave the trigger alone.

## How the other half is set up (context, not your job)

A person configures the waiting prompt in the deck: on a session's tile they add a **special prompt** of
kind *triggered*, name the trigger, and write the message. That is done in the deck UI, not here. Your
job is only to raise or clear the named trigger when the criterion is met.
