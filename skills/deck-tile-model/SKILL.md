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

Models: `opus` `sonnet` `haiku` `fable` (the Deck passes the full id: `claude-opus-5-6` `claude-sonnet-5-6` `claude-haiku-5-5` `claude-fable-5-2`; the Opus and the Sonnet before them only by their full ids, `claude-opus-5-5` `claude-sonnet-5-5`). Efforts: `low` `medium` `high` `xhigh` `max`.

- The Deck restarts THIS tile (the same session, resumed with `--model` / `--effort` for this session only) at its next idle, so it
  happens after your turn ends: the rest of this turn still runs on the OLD model, a running background task holds the restart
  off, and the tile comes back idle at an empty prompt (nothing is typed into it), so stop after asking. If the output says
  `applies no change` the tile already has it and does not restart: carry on. No settings.json is touched: the account's default
  is not changed.
- The first answer afterwards re-reads the whole context at full price once (the prompt cache is dropped).
- Outside a Deck tile (no `CLAUDE_DECK_TILE`) it exits 3 and writes nothing. Do not type `/model` or `/effort` there either (they
  rewrite the account's default): suggest `claude --model <name>` at launch.
- Exit 0 = asked, also when no Deck answered within 8 s (the request then stays live 10 min: do not re-run it); 2 = bad argument;
  4 = the Deck refused (reason on stderr).
- Both decks (Electron and native) take the same request. The same two choices are on the tile's right-click menu (Model, Effort). Claude tiles only: a Gemini tile has no effort and the Deck refuses it (exit 4).
