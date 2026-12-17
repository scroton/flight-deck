---
name: ask-page
description: >-
  Use when a session has MORE THAN 3 items for the user to answer, decide, approve or pick (in a Flight Deck tile: the
  deck's own number, where 0 means ANY ask): one page of cards, the answers read back. Also "read my answers", "I
  answered the page", a message naming an ask_*.answers.json file, or "open the asks".
---

# ask-page: questions and decisions as one answerable page

Questions at the end of a long terminal answer make the user scroll back for the context of each one. Here every
question is a card that carries its own context, its options and a box to answer in, and the answers come back to this
session. The Flight Deck shows the page in its asks tile; without a running deck it opens in the browser.

`ask_page.py` below is `<this skill's folder>/scripts/ask_page.py`, run with Python 3.9 or newer: `python3` on a Mac or
Linux, `python` (or `py -3`) on Windows. The standard library is enough.

## When

- `ask_page.py threshold` says which number applies: the deck's own setting in a deck tile, else 3.
- **More items than that number:** a page. Count decisions, not paragraphs.
- **At or under it:** terminal text, written by the same card rules (context first, the question last). In a deck tile,
  also `build <spec> --background`: the ask is listed in the asks tile, not shown. If the user answers in the terminal,
  record it with `read --text` so the page stops waiting.
- "Use ask pages" off in the deck: ask in the terminal, build no page (`threshold` says so; `build` exits 5).
- `threshold` also says when the deck wants pages in place of the built-in question picker (AskUserQuestion).

## Write a good card

Each card stands alone, in this order:
1. **a title** naming the decision, in full (titles wrap; never cut one with "...");
2. **the context for this item only**: facts, numbers, a small table, paths, links. A fact two cards need goes in both;
3. **the options**, each with what happens if it is picked, and your recommendation starred;
4. **the question**, one plain sentence.

Read every card as if nothing else were on screen, and fix it until each answer is yes:
- Could the user pick from this card alone? No "see above", no "item 4 of the list", no bare codes or internal names.
- Is it ONE decision? Never a question whose honest answer is "yes, no".
- Does each option say what happens, not "as proposed"? Does the recommendation say why?
- Parts of one decision are one card. A related series shares a `group:` (Q3a, Q3b); the first card carries the shared
  explanation.

The **summary** is a few lines of fact, with no question in it. **FYI** holds done items, one line each.

## Steps

1. **Write the spec** as a text file (scratch folder is fine):
   ```
   SUMMARY
   - The import rewrite is merged; 212 tests pass.

   Q When to ship the import fix
   PR #48 passes on staging. Production still drops rows longer than 4 KB: 6 were lost yesterday.
   | tier | state |
   |---|---|
   | staging | merged |
   a) ship tonight -- no more lost rows from 8 PM; nobody has reviewed it
   b*) ship after the review -- one more night of lost rows, reviewed by noon
   ? Ship the import fix tonight, or after the review?

   FYI
   - The nightly backup ran at 2:00 AM.
   ```
   - `Q <title>` starts a card. `a) label -- what happens` is an option, `b*)` the recommended one, `? ...` the question.
     `group: <name>` puts it in a series, `multi` makes it pick-any. No options = a free-text question. Every other line
     is context: `- ` bullets, `|` tables, `> ` quotes, ``` code, `[text](target)`, `**bold**`, a path in backticks.
   - On lines of their own, outside a card: `TITLE <page title>`, `DROP r1-Q3` (a carried card not to ask again),
     `SUPERSEDES <page id>`, `SUNSET +30` (or `SUNSET 17:30`).
2. **Build:** `ask_page.py build <spec file>`. While anything warns it makes no page (exit 3): fix the spec and build
   again. `--check` only checks. `--ok-warnings` is for a warning that is wrong for that card. `--no-open` when the user
   is away from this computer: send them the page file.
3. **Watch:** run the `watch` line it printed (`... wait <page id>`) in the background. Every page gets its own watcher.
4. **Tell the user ONE line**, the one `build` printed, and end the turn. Repeat nothing from the cards.
5. **Read the answers:**
   - a Done in the deck (or the browser) saves `<page id>.answers.json`; the watcher reads it, or run `read <page id>`;
   - pasted `Q3 (title): ...` lines: the whole message on stdin to `read --paste`;
   - plain words in the terminal: `read --text "Q1: the first one<newline>Q3: later"`. Cards still open after that: build
     a new page with them at once, because the deck shows an answered page as done;
   - "my answers are in the deck" without a Done: `read <page id> --from-deck`.
6. **Act on them.** `read` prints each answer with what to do; a note after a picked option is part of the answer.

   | button | do |
   |---|---|
   | Explain | ask it again next round with the missing facts |
   | Later, After others | carry it to the next round |
   | Check first | verify the card's facts; act on the recommendation if they hold, else ask again |
   | Both, All | do every option |
   | Drop it | don't do it, don't ask again |
   | Your call | decide; the recommendation stands unless you find better |
   | Remind me | carry it, and bring it up again at a sensible time |
   | Workaround | go on with a workaround; say what it is |
   | See below | none of the options: the note is the answer |

## A sunset: defaults when nobody answers

`SUNSET +30` at the top of the spec: at that time `wait` gives every unanswered card its default (the starred option; on
a free-text card a `default: <answer>` line), and you act on it and say so in one line. Only for cards whose default is
safe to undo: a card with a line `waits` has no default and waits. Never put an approval only the user can give (a
payment, a message sent in their name, a deletion, a release) on a sunset without `waits`. A later answer replaces the
default: undo what the default did if they differ. If `wait` ended before the sunset with cards still open, start it
again.

## Newer pages, other sessions, unsent answers

- Open cards of your earlier pages carry into a new one by themselves (as `r1-Q3`), and the older page says "Replaced". A
  card you REWROTE gets a line `replaces: r1-Q3` (the key is on the old page; never count cards).
- `build` warns when another session's page asks the same thing. Open there: take it over with `replaces: <page id>:Q3`
  and `SUPERSEDES <page id>`. Answered there: act on that answer. Two answers to one thing: the later one counts.
- `supersede <old id> --by <new id>` does it after the fact; `stale` lists pages whose session has ended.
- `build` refuses (exit 6) to push out a page with unsent answers: wait for Done, or ask for it in one line. `--force`
  only when the user says so.
- `drafts [<page id>]` shows what was typed and never sent. It is read-only: never act on a draft without the user's
  word. "NOT YOURS" from `read` means the page is another session's; nothing was recorded.

## Files and settings

Pages are in `~/.local/state/ask-pages/pages/<date>/`, the state beside them in `~/.local/state/ask-pages/` (the deck
reads it there). `ask_page.py settings` shows the settings, `settings --set threshold=5` changes one; they are kept in
`settings.json` beside this file. Leave `state_dir` as it is, or the deck loses sight of the pages.
