---
name: end-session
description: >-
  Use when the user is closing this Gemini session now and wants the fast close: "/end-session", "end this", "can we end
  this", "wrap this one up", "I'm closing this", "done with this session", "anything to save before I close this?"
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
- a file the user asked for that lives only in `brain/<conversation id>/` or a temp folder
- an edit not saved, a change not committed, a work note not brought up to date
- a draft written and not sent; a command or a migration prepared and not run
- something the user said to write down that is only in the conversation
- background commands and `schedule` timers (`manage_task`, list), subagents (`manage_subagents`, list), browser tabs you opened

**Lessons**, things worth keeping past today:
- a way of working that will be needed again: the skill or project document that already covers that job; a new one only
  for a job nothing covers. In a deck tile a new skill, or a change to one, is a draft the user approves: the `deck`
  skill says where it goes
- a lasting fact, or a decision of the user's: the project's `GEMINI.md` or `AGENTS.md`, or where the user keeps notes
- anything the repository, its history or an existing note already says: nowhere

An empty sweep is a good result. Never invent something to save.

## 2. Land it

- **Finish what is one step from done** and already allowed: save, copy the file to where the user will look for it, commit
  if the project's rules and the user's instructions let you. Never `git add -A`: only this session's files.
- **A commit your command sandbox refuses** (git answers that it cannot create `.git/index.lock`: the sandbox lets no
  command write a `.git` folder) is not the user's to run. Where your instructions allow that folder's commit outside
  the sandbox, run the `git add` and the `git commit` again, each as its own command with `BypassSandbox: true`. Only
  where they do not is it **Left for you**: the files are saved, say so, and give the one command.
- **Stop what this session started** and nobody needs any more (`manage_task`, `manage_subagents`: kill). Take over a
  subagent's unmerged edits first. Touch nothing another session started.
- **What needs the user's word is not yours to do:** a push, a merge, a release, a message to someone, a deletion, a
  payment, a password. It goes to **Left for you**, with the exact command or click.
- Amend an existing note before adding a second one on the same thing. Read a file again before you edit it.
- No passwords, tokens or keys in any file.

## 3. Prove it

One cheap check for each thing you claim: the file exists and holds the new lines; `git status` is clean and
`git log -1` shows the commit; the path opens. A check that fails moves the item to **Left for you** with what failed.

## 4. Left for you must outlive the window

If the user keeps a task list (`GEMINI.md` or `AGENTS.md` names it, or this session used one), put each item there, once,
in one block of this session's own, and touch nothing else in it. With no such list, do not start one: write each item in
the reply so that it can be acted on cold.

## 5. The reply, once

```
## Ended: <one clause on what this session was>

**Saved**
- <what> (new | amended): <one clause>, <path>

**Left for you**
- <the thing>: <why it needs you>, <the exact command or click>

<closing line>
```

- Nothing saved: `- nothing needed saving`. Nothing left: leave the whole **Left for you** block out.
- The closing line says whether the window can close, and only what is true:
  - all landed: `Safe to close this session.`
  - something waits for the user: `Safe to close this session. The one thing left needs you, not this session: <thing>.`
  - something did not land: `Safe to close, but <thing> did NOT get saved: <what to do>.`
- Not in it: a recap of the conversation, suggestions, other sessions' work, a prompt for a next session.

Then stop. The work goes on after a compaction, a move or a restart? That is `prep-compact`, not this.
