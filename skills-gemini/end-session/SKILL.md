---
name: end-session
description: >-
  Use when the user is closing this Gemini session now and wants the fast close: "/end-session", "end this", "can we end
  this", "wrap this one up", "I'm closing this", "done with this session", "anything to save before I close this?". It also
  removes what this session itself left on the PC (worktrees, test servers, temporary folders).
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
- **What needs the user's word is not yours to do:** a push, a merge, a release, a message to someone, a deletion
  (section 4 has the one exception), a payment, a password. It goes to **Left for you**, with the exact command or click.
- Amend an existing note before adding a second one on the same thing. Read a file again before you edit it.
- No passwords, tokens or keys in any file.

## 3. Prove it

One cheap check for each thing you claim: the file exists and holds the new lines; `git status` is clean and
`git log -1` shows the commit; the path opens. A check that fails moves the item to **Left for you** with what failed.

## 4. Clean up what this session made on this PC

Only now, with everything saved. A tool does the looking and the removing, and keeps whatever it cannot prove to be yours and
unneeded. Windows with Python 3.12 or newer; anywhere else remove nothing and name what you made in the reply. Below,
`clean_up.py ...` means this, run with `run_command` and `BypassSandbox: true`:

```
& "C:/<where Python is>/python.exe" "<this skill's folder>/scripts/clean_up.py" ...
```

1. `clean_up.py find --session <your conversation id>`: the worktrees, branches, folders, files, test servers and databases
   that this session's own commands made and that are still there, and your scratch folder. It reads your own record, and
   there only a path that a command names in full counts: what you made with a relative path is not found, and stays.
2. In the `items.json` it names, give every item `need` (`yes` or `no`) and `why`, one clause in your own words. **yes**
   when the work goes on in it, a branch waits for its merge, another session or a note was pointed to it, or you are not
   sure. Nothing is yours because it looks old or unused. Always **yes**, whoever made it: your workspace's own folders
   (its tools, set-up, notes, memory, logs, proposals, handoffs), a shared folder that other worktrees borrow from, a
   lock file, and a worktree that your project's rules give another way to remove.
3. `clean_up.py check <items.json>` (up to a minute): GO, STAYS or ASK, with the reason. A GO you did not expect gets
   `need: yes`. A STAYS is final: never remove it another way, and never change the thing so that it passes, except by
   finishing your own work in it (a commit, and a push if you may). "the session that made it is open" for your own
   things: run `check` once more, your record had not caught up.
4. `clean_up.py remove <items.json>`: it looks at each one again and removes the GO ones. The file with your tile's title
   stays in the scratch folder.
5. **A rule stops you** (an ASK, or the remove call itself is refused): do not try another way. Give each such item
   `"blocked": "<the rule, in plain words>"`, run `check` again, then `clean_up.py page <items.json>`. In a deck tile the
   page stands in the asks tile, with every command in full, and the person presses Run; outside the deck it prints one
   line for the person to copy. Name it in **Left for you** in one line.

`references/clean-up.md` has the kinds of things, their fields and the reason for each guard: read it when something is
unclear. Nothing made: say nothing of it.

## 5. Left for you must outlive the window

If the user keeps a task list (`GEMINI.md` or `AGENTS.md` names it, or this session used one), put each item there, once,
in one block of this session's own, and touch nothing else in it. With no such list, do not start one: write each item in
the reply so that it can be acted on cold.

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

- Nothing saved: `- nothing needed saving`. Nothing left: leave the whole **Left for you** block out. Nothing made on the
  PC: no **Cleaned up** block. Only what the tool calls REMOVED is removed.
- The closing line says whether the window can close, and only what is true:
  - all landed: `Safe to close this session.`
  - something waits for the user: `Safe to close this session. The one thing left needs you, not this session: <thing>.`
  - something did not land: `Safe to close, but <thing> did NOT get saved: <what to do>.`
- Not in it: a recap of the conversation, suggestions, other sessions' work, a prompt for a next session.

Then stop. The work goes on after a compaction, a move or a restart? That is `prep-compact`, not this.
