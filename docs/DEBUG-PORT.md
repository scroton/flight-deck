# Reaching a running Flight Deck from a script

Two ways, for two different needs. Both are for the native decks (Windows and Mac) and are the same in both editions.

| You want to | Use | Needs |
|---|---|---|
| list the tiles, end, sleep, wake, rename or close one, from a session running in a tile | `deck-ctl` | the setting **Sessions may manage tiles** (off by default) |
| look at a running deck from outside it, call anything in its call table, drive its window, take its picture | the debug port | the deck started with `--debug` |

The Electron deck had Chrome's own debugging port for the second job. A native deck has no browser inside, so it has
its own port, and for the common job (a clean-up script closing finished sessions) it needs no port at all.

## 1. `deck-ctl`: a session manages tiles, nothing listens

`deck-ctl` is a command a session runs inside its own tile. It writes a small request file into a folder the deck
watches, signed with a key the deck gave that tile when it started; the deck answers in a file beside it. No port is
opened and nothing outside a tile of this deck can ask.

Turn it on once: **Settings → Tiles → Sessions may manage tiles: list, end, sleep, wake, rename, close (deck-ctl)**.
While it is off every request is refused, and the refusal says where the setting is.

```
deck-ctl tiles                     every tile as JSON: id, title, kind, session, status, asleep, mine
deck-ctl end <tile>                the deck's own End session prompt (held for the tile's next turn; typed now if it is working)
deck-ctl sleep <tile>
deck-ctl wake <tile>
deck-ctl rename <tile> "new title"
deck-ctl close <tile> [--force]    a working tile is closed only with --force
```

`<tile>` is a tile's id (its first 8 characters are enough when only one tile starts that way), its session id, or its
title in any case. When more than one tile answers to it the deck refuses and says how many. A session can never end
or close its own tile this way.

Exit codes: 0 done, 2 wrong usage, 3 not inside a deck tile, 4 the deck refused (it prints why), 5 the deck did not
answer in 15 seconds.

The command is installed with the deck's skills (**Settings → Providers → Deck skills → Install the missing ones**),
into `~/.local/bin`. It is a Node script: in PowerShell run it as `node <your home>\.local\bin\deck-ctl tiles`.

Every request is written to the deck's log (`deck.log`, lines marked `[ctl]`): which tile asked, for what, and what
the deck did.

## 2. The debug port: `--debug`

Off unless you ask for it. Start the deck with `--debug` and it listens on this computer only:

```
Windows   FlightDeck.exe --local --debug            port 9334
          FlightDeck.exe --local --debug 9777       another port (also --debug=9777)
Mac       open -a "Flight Deck" --args --debug
          "/Applications/Flight Deck.app/Contents/MacOS/ClaudeDeck" --debug 9777
```

Only one deck runs on a state folder at a time: quit the running deck first, or the new start only brings its window
forward and no port is opened. A deck that restarts itself (an update, Restart when quiet) keeps the option.

Without a restart: the command palette (Ctrl+Shift+P; Cmd+Shift+P on a Mac) has **Debug port: open for this run** and,
while it is open, **Debug port: close**. Opened that way it lasts until the deck is closed or restarted. The row opens
port 9334, or the number in `config.json` under `debugPort` (on a Mac: the app's own default of that name,
`defaults write <the app's bundle id> debugPort -int 9777`).

To start it from any terminal, the palette also has **Install the command-line launcher**: one click puts
`flightdeck` into `.local/bin` of your home folder (Windows: `flightdeck.cmd`; Mac: a link to a script inside the app),
and then `flightdeck --debug` starts this deck with its debug port. Nothing is installed until you click it, and a
file of that name that is not the deck's is left alone.

It speaks plain HTTP, one answer per connection:

| Request | Answer |
|---|---|
| `GET /json/version` | what this deck is: product, version, build, edition, `windows` or `mac`, local or remote, its process id, the routes |
| `GET /json` | what the first window knows: `meta` (the tiles, the settings), and its own selection, panes and layout |
| `POST /call` with `{"fn":"renameTile","args":["<tile id>","a title"]}` | one call of the deck's own call table, the one its window uses: `{"ok":true,"result":…}` or `{"ok":false,"error":…}` |
| `POST /do` with the driver's steps as text | what the steps said, as text |

Examples:

```
curl http://127.0.0.1:9334/json/version
curl http://127.0.0.1:9334/json
curl -X POST http://127.0.0.1:9334/call -d '{"fn":"sleepTile","args":["<tile id>"]}'
curl -X POST http://127.0.0.1:9334/do --data-binary 'dump tiles; dump zones'
curl -X POST http://127.0.0.1:9334/do --data-binary 'shot C:\Users\me\deck.png'
```

`/do` runs the same steps the deck's own tests are written in (`windows/src/script.hpp`, the Mac's `TestDriver.swift`):
`dump <what>` prints what the window holds (`tiles`, `zones`, `windows`, `screen`, `selection`, …), `click`, `zone`,
`key`, `text` act on the window as a person would, `wait <ms>` waits, `shot <path of a .png>` saves the window's
picture. One step a line, or several split by `;`. One `/do` at a time, 400 steps and two minutes at most.

### Who can reach it

- It binds `127.0.0.1` only: nothing on another computer can connect.
- A request that carries an `Origin` header (every request a web page makes) or names another host is refused with
  403, so a page open in a browser on this computer cannot use it.
- There is no token. Any program running as you on this computer can use the port while it is open, and through
  `/call` and `/do` it can do what you can do at the deck's window, typing into sessions included. That is the reason
  it is off by default: start the deck with `--debug` when you need it, and without it otherwise.
- Never put `--debug` into a shortcut or a launcher that other people get.

Port 9334 was chosen so it never meets an Electron deck's 9333.
