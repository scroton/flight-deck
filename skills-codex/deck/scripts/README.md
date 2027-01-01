# scripts

| Script | What it does | Run | Test |
|---|---|---|---|
| `deck-trigger.js` | Sets or clears a named Flight Deck trigger by dropping a JSON file into `<userData>/trigger-inbox`; `--list` prints the current triggers; `--dry-run` prints the drop without writing it | `node scripts/deck-trigger.js <name> [off]` · `--list` · `--help` | `node scripts/deck-trigger.js --self-test` (in a temp userData folder; exit 0 on pass) |
| `deck-page.js` | Puts a page of sessions to start, or of text for running sessions, in the asks tile: reads `<folder>/page.json`, writes each text to `<folder>/<dir>/ASK.md` and one record to `~/.local/state/launch-pages` | `node scripts/deck-page.js <folder>` · `--check` · `--forget` · `--help` | `node test/deck-page-unit.js` in the deck's source (scratch folders) |
