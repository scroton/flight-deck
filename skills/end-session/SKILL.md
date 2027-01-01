---
name: end-session
description: >-
  Use when the user is closing this session now and wants the fast close: "/end-session", "end this", "can we end
  this", "wrap this one up", "I'm closing this", "done with this session", "anything to save before I close this?", or
  the Flight Deck's "End session". It also removes what this session itself left on the PC (worktrees, test servers,
  temporary folders).
---

# end-session

The user is closing this session now. One pass over **this conversation**: save what would be lost, finish what is one
step from done, prove it, and end with a short reply that lets them close the window without checking behind you.

## Two rules

1. **This session only.** Nothing from other sessions, no general to-do list, no "you might also want to". What the user
   waved off ("no, it's fine now") is settled: do not bring it back.
2. **The reply is last, and it is the smallest true thing.** All the work first, then one reply. No "I will now", no
   "you may want to verify", no hedge on something you proved.

## 1. Sweep the conversation once

**Loose ends**, things this session made or changed that are not yet where they belong:
- a file the user asked for that lives only in the scratchpad or a temp folder
- an edit not saved, a change not committed, a commit not pushed, a work note not brought up to date
- a draft written and not sent; a command or a migration prepared and not run
- something the user said to write down that is only in the conversation
- background shells, monitors, loops and scheduled wakeups this session started

**Lessons**, things worth keeping past today:
- a way of working that will be needed again: the skill or the project document that already covers that job; a new one
  only for a job nothing covers
- a lasting fact, or a decision of the user's: the project's `CLAUDE.md`, or the session's memory if it has one
- anything the repository, its history or an existing note already says: nowhere

An empty sweep is a good result. Never invent something to save.

## 2. Land it

- **Finish what is one step from done** and already allowed: save, copy the file out of the scratchpad, commit if the
  project's rules and the user's instructions let you. Do not report as open what you could have finished.
- **Stop the background jobs this session started** that nobody needs any more. Touch nothing another session started.
- **What needs the user's word is not yours to do:** a push, a merge, a release, a message to someone, a deletion (but
  for what section 4 removes), a payment, a password. It goes to **Left for you**, with the exact command or click.
- Amend an existing note before adding a second one on the same thing. Read a file again before you edit it: another
  session may have changed it.
- No passwords, tokens or keys in any file.

## 3. Prove it

One cheap check for each thing you claim: the file exists and holds the new lines; `git status` is clean and
`git log -1` shows the commit; the path opens. A check that fails moves the item to **Left for you** with what failed.

## 4. Clean up what this session made on this PC

Only now, with everything saved. You know what you are still using, so you are the one who can remove it; a tool does the
looking and the removing, and keeps whatever it cannot prove to be yours and unneeded. Windows with Python 3.12 or newer;
anywhere else remove nothing and name what you made in the reply. `references/clean-up.md` has the kinds of things, their
fields and the reason for each guard: read it when something is unclear.

1. `python <this skill>/scripts/clean_up.py find`: the worktrees, branches, folders, files, test servers, databases and
   programs that this session's own commands made and that are still there, and your scratch folder. Add what you know of
   and it did not find.
2. In the `items.json` it names, give every item `need` (`yes` or `no`) and `why`, one clause in your own words. **yes**
   when the work goes on in it, a branch waits for its merge, another session or a note was pointed to it, or you are not
   sure. Nothing is yours because it looks old or unused.
3. `clean_up.py check <items.json>` (up to a minute): GO, STAYS or ASK, with the reason. A GO you did not expect gets
   `need: yes`. A STAYS is final: never remove it another way, and never change the thing so that it passes, except by
   finishing your own work in it (a commit, and a push if you may).
4. `clean_up.py remove <items.json>`: it looks at each one again and removes the GO ones.
5. **A rule stops you** (an ASK, or the remove call itself is refused): do not try another way. Give each such item
   `"blocked": "<the rule, in plain words>"`, run `check` again, then `clean_up.py page <items.json>`. In a deck tile the
   page stands in the asks tile, with every command in full: the person presses Run, the deck closes this tile once you are
   idle and runs them. So make it the last thing before the reply, and name it in **Left for you** in one line. Outside the
   deck it prints one line for the person to copy: put that there.

Nothing made: say nothing of it.

## 5. Left for you must outlive the window

If the user keeps a task list (the project's or the global `CLAUDE.md` names it, or this session used one), put each
**Left for you** item there, once, in one block of this session's own, and touch nothing else in it. With no such list,
do not start one: the reply is the place, so write each item there so that it can be acted on cold.

## 6. The reply, once

```
## Ended: <one clause on what this session was>

**Saved**
- <what> (new | amended): <one clause>, <path>

**Cleaned up**
- removed: <what, and how much room it took>
- stays: <what>, <why>

**Left for you**
- <the thing>: <why it needs you>, <the exact command or click>

<closing line>
```

- Nothing saved: `- nothing needed saving`. Nothing left: leave the whole **Left for you** block out. Nothing made on
  the PC: no **Cleaned up** block. Only what the tool calls REMOVED is removed.
- The closing line says whether the window can close, and only what is true:
  - all landed: `Safe to close this session.`
  - something waits for the user: `Safe to close this session. The one thing left needs you, not this session: <thing>.`
  - something did not land: `Safe to close, but <thing> did NOT get saved: <what to do>.`
- Not in it: a recap of the conversation, suggestions, other sessions' work, a prompt for a next session.

Then stop. If the user goes on working here and ends the session again later, do the pass again for what is new.

## Not this skill

- the work goes on after a compaction, a move or a restart: `prep-compact`
- the user only says "thanks" or "good night": a normal short answer
