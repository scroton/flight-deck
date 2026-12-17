# scripts

| Script | What it does | Run | Test |
|---|---|---|---|
| `deck-trigger.js` | Sets or clears a named Flight Deck trigger by dropping a JSON file into `<userData>/trigger-inbox`; `--list` prints the current triggers; `--dry-run` prints the drop without writing it | `node scripts/deck-trigger.js <name> [off]` · `--list` · `--help` | `node scripts/deck-trigger.js --self-test` (in a temp userData folder; exit 0 on pass) |
