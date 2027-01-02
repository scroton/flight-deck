---
name: ask-page
description: >-
  Use when a Gemini session has MORE THAN 3 items for the user to answer, decide, approve or pick (in a Flight Deck
  tile: the deck's own number, where 0 means ANY ask): one page of cards, the answers read back. Also "read my answers",
  "I answered the page", a message naming an ask_*.answers.json file or `ask.py ... read <page id>`.
---

# ask-page: questions and decisions as one answerable page

Every question is a card that carries its own context, its options and a box to answer in, and the answers come back to
this session. The Flight Deck shows the page in its asks tile; without a running deck it opens in the browser.

## The command

`ask.py` below means this, run with `run_command`:

```
python "<this skill's folder>/scripts/ask.py" --session-id <your conversation id> --name "<short title>" <subcommand> ...
```

- `python3` on a Mac or Linux (Python 3.9 or newer, nothing to install). On Windows write the program's full path, called
  PowerShell's way: `& "C:/<where Python is>/python.exe" "<this skill's folder>/scripts/ask.py" ...`. A bare `python` or
  `py -3` there is often the Store's stub, which starts nothing (`Access is denied`, `Unable to create process`).
- `--session-id` is your own conversation id, the uuid in your artifact folder's path (`brain/<conversation id>/`). It comes
  first, every time: without it the page belongs to nobody and the answers do not come back.
- Run it with `BypassSandbox: true`: inside the command sandbox the state folder is hidden (exit 8, nothing done).

## When

- `ask.py ... threshold` says which number applies: the deck's own setting in a deck tile, else 3.
- **More items than that number:** a page, not terminal text and not `ask_question`. Count decisions, not paragraphs.
- **At or under it:** terminal text, context first and the question last. In a deck tile also `build <spec> --background`:
  the ask is listed in the asks tile. If the user answers in the terminal, record it with `read <page id> --text`.
- "Use ask pages" off in the deck: ask in the terminal, build no page (`build` exits 5).

## Write a good card

Each card stands alone: **a full title** naming the decision (never cut with "..."), **the context for this item only**
(facts, numbers, a small table, paths), **the options**, each with what happens if it is picked and your recommendation
starred, then **the question**, one plain sentence. Before building, read each card as if nothing else were on screen:
- Could the user pick from this card alone? No "see above", no list numbers, no bare codes or internal names.
- Is it ONE decision? Never a question whose honest answer is "yes, no".
- Does each option say what happens, not "as proposed"? Does the recommendation say why?
- Parts of one decision are one card; a related series shares a `group:`.

## Steps

1. **Write the spec** to a text file in your scratch folder (`write_file`):
   ```
   SUMMARY
   - The import rewrite is merged; 212 tests pass.

   Q When to ship the import fix
   PR #48 passes on staging. Production still drops rows longer than 4 KB: 6 were lost yesterday.
   a) ship tonight -- no more lost rows from 8 PM; nobody has reviewed it
   b*) ship after the review -- one more night of lost rows, reviewed by noon
   ? Ship the import fix tonight, or after the review?

   FYI
   - The nightly backup ran at 2:00 AM.
   ```
   - `Q <title>` starts a card; `a) label -- what happens` is an option, `b*)` the recommended one; `? ...` the question;
     `group: <name>` a series; `multi` pick-any. No options = a free-text question. Every other line is context: `- `
     bullets, `|` tables, `> ` quotes, `[text](target)`, `**bold**`, a path in backticks.
   - On lines of their own, outside a card: `TITLE <page title>`, `DROP r1-Q3`, `SUPERSEDES <page id>`, `SUNSET +30`.
2. **Build:** `ask.py ... build <spec file>`. While anything warns it makes no page (exit 3): fix the spec, build again.
   `--check` runs every check and makes nothing; `--ok-warnings` only for a warning that is wrong for that card; `--no-open` when the user is away.
3. **Watch:** run the `watch` line it printed (`... wait <page id>`) with `run_command` and a short `WaitMsBeforeAsync` (500),
   so it goes on in the background. Every page gets its own.
4. **Tell the user ONE line**, the one `build` printed, and end the turn. Repeat nothing from the cards.
5. **Read the answers:** Done saves `<page id>.answers.json` and, in a deck tile, types one line naming it: `read <page id>`.
   Pasted `Q3 (title): ...` lines: `read <page id> --paste` on stdin. Plain words: `read <page id> --text "Q1: ..."`. Cards
   still open after that go on a new page at once. "My answers are in the deck" without a Done: `read <page id> --from-deck`.
6. **Act on them.** `read` prints each answer with what to do: Explain = ask again with the missing facts; Later, After
   others, Remind me = carry it; Check first = verify, then the recommendation if it holds; Both / All = do every option;
   Drop it = don't, and don't ask again; Your call = decide; Workaround = go on with one and say which; See below = the note
   is the answer. A note after a picked option is part of the answer.

## A sunset, newer pages, unsent answers

- `SUNSET +30` (or a time): at that moment `wait` gives every unanswered card its default (the starred option, or a
  `default: <answer>` line on a free-text card); act on it and say so in one line. A card with a line `waits` has no default.
  An approval only the user can give (a payment, a message in their name, a deletion, a release) always `waits`.
- Open cards of your earlier pages carry into a new one by themselves. A card you REWROTE gets `replaces: r1-Q3`.
- `build` warns when another session's page asks the same thing: open there, take it over (`replaces: <page id>:Q3` and
  `SUPERSEDES <page id>`); answered there, act on that answer. By hand, afterwards: `supersede <old id> --by <new id>`.
  `stale` lists pages whose session has ended. `read` answers "NOT YOURS" for another session's page and records nothing.
- Exit 6: the user has unsent answers on the page this would replace. Wait for Done; `--force` only when they say so.
- `drafts` shows what was typed and never sent, read-only: never act on a draft without the user's word.
