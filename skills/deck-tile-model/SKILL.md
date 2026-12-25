---
name: deck-tile-model
description: >-
  Use when a session running in a Flight Deck (Claude Deck) tile should change its OWN model or effort (Sonnet for routine work, lower effort,
  back to Opus, back to the account default) instead of typing /model or /effort, which rewrites the account's default.
---

# Change this tile's model or effort

Run `deck-tile-model` from Bash (a copy of `bin/deck-tile-model` in `~/.local/bin`; in PowerShell `node "$HOME/.local/bin/deck-tile-model" ...`;
`node <the deck's program folder>/bin/deck-tile-model` works too):

```
deck-tile-model --model sonnet --effort medium
deck-tile-model --effort low
deck-tile-model --default        # both back to the account's default
deck-tile-model --effort default # only that field back (also --model default); --show = dry run
```

Models: `opus` `sonnet` `haiku` `fable`, or a full id (`claude-opus-5-6`, `claude-sonnet-5-5`, ...). The word goes to the Deck as you typed it, and the Deck's own list says what it means: the newest model of that kind it has a row for and has seen run (a deck of 0.9.10 or later learns newer models by itself, and its person can add rows and words of their own in Settings). A word or id the Deck does not know is refused (exit 4), and the refusal names the words it takes. Efforts: `low` `medium` `high` `xhigh` `max`.

- The Deck restarts THIS tile (the same session, resumed with `--model` / `--effort` for this session only) at its next idle, so it
  happens after your turn ends: the rest of this turn still runs on the OLD model, a running background task holds the restart
  off, and the tile comes back idle at an empty prompt (nothing is typed into it), so stop after asking. If the output says
  `applies no change` the tile already has it and does not restart: carry on. No settings.json is touched: the account's default
  is not changed.
- The first answer afterwards re-reads the whole context at full price once (the prompt cache is dropped).
- Outside a Deck tile (no `CLAUDE_DECK_TILE`) it exits 3 and writes nothing. Do not type `/model` or `/effort` there either (they
  rewrite the account's default): suggest `claude --model <name>` at launch.
- Exit 0 = asked, also when no Deck answered within 8 s (the request then stays live 10 min: do not re-run it); 2 = bad argument
  (an unknown effort, or something that cannot be a model's word or id); 4 = the Deck refused (reason on stderr: an unknown
  model is refused here).
- Both decks (Electron and native) take the same request. The same two choices are on the tile's right-click menu (Model, Effort). Claude tiles only: a Gemini tile has no effort and the Deck refuses it (exit 4).
