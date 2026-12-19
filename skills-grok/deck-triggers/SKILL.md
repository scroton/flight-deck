---
name: deck-triggers
description: "Set or clear a Flight Deck trigger that the current task prompt names together with its condition, such as 'when the build passes, set the trigger ci_green' or 'raise migration_ok'. Exclude triggers the prompt does not name and any guess at one."
---

# Deck triggers

A trigger is a named true or false value the Flight Deck keeps on this computer. It hands work from one session to another without a person in between: another session holds a prompt the user wrote, waiting for that trigger to turn true, and the deck types that prompt into it at its next idle once the trigger is set.

Act only when your own task prompt names a trigger and gives the condition. You judge whether the condition is met.

## Set or clear it

Run the bundled script with your shell tool. Resolve it relative to this skill's directory:

```text
node "<skill directory>/scripts/deck-trigger.js" <name>          # true: the condition is met
node "<skill directory>/scripts/deck-trigger.js" <name> off      # false: retract or reset (the word off)
node "<skill directory>/scripts/deck-trigger.js" --list          # the triggers the deck has applied
node "<skill directory>/scripts/deck-trigger.js" <name> --dry-run   # what it would write; writes nothing
```

- `<name>` is the name your prompt gave: letters, digits, `.` `_` `-`, at most 64 characters.
- The script needs only Node. It writes one small file into the deck's own data folder (`trigger-inbox` in the folder `CLAUDE_DECK_USERDATA` names; the deck sets that variable for every tile). That folder is outside your workspace, so Grok asks the user to approve this one command. Ask for exactly that command, and never for a wider permission mode or anything else.
- If the user declines, or Node is missing, say so plainly and leave the trigger alone. Do not look for another way to write the file.
- Setting a trigger that is already true does nothing new. To fire a waiting prompt again, clear it (`off`) and set it once more.
- If the deck is not running, the file waits and is applied at its next start. `--list` shows only what the deck has applied.

## When to set one

- Set it the moment you have confirmed the condition your prompt described, and say in your reply that you set it and why.
- Never set a trigger your prompt did not name, never guess a name, and never set one "to be safe": a trigger starts or steers another session.
- When you are not sure the condition is met, say so and leave the trigger alone.

The waiting prompt itself is set up by the user in the deck (a tile's special prompt of kind "triggered"). That is not your job.
