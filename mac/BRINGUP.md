# The Mac shell on a real Mac: the brief for the session that brings it up

For a Claude Code or Gemini session on a Mac, started in this repository, working for the person at that Mac
(written 2026-12-16, when the first developer with a Mac took the Swift shell on). Nothing here needs a tool only
one of the two has.

## What you are doing
Flight Deck is a desktop app that hosts terminal AI sessions (Claude Code, Gemini) in tiles. It has one shared C++
core (`core/`) and a native shell per system: Windows (`windows/`, in daily use) and macOS (`mac/`, the Swift shell).
**The Mac shell is written (50 Swift files, AppKit + Metal, on the same core through a C bridge), it compiles, and it
runs on GitHub's macOS runners under a test driver. No person has ever used it at a real Mac.** Your job is to make
it work on this one: build it, run its scripted checks on this screen, sit through the hand test with the person,
fix what is wrong, finish what is drafted, and bring all of it back as a pull request.

You are not starting from an empty folder and you are not porting anything: read before you write.

## Read first, in this order
1. `mac/README.md`: "State", "Architecture" (why there is a C bridge and not Swift's C++ interop), "Layout" (what
   each file is), "First-build checklist", "What is most likely to break".
2. `mac/HAND-TEST.md`: the person's own test, 30 to 45 minutes. It is the minimum that has to pass.
3. `mac/PARITY.md`: every feature of the deck, row by row, and where the Mac stands (drafted / in the core / not
   started). The Windows meaning of a row is in `windows/PARITY.md`.
4. `mac/Tests/TESTDRIVER.md`: how the scripted runs drive the app (`--do`, the dumps, the pictures, `tools/ci-run.sh`).
5. `docs/MAC-TEST-CHECKLIST.md`: sixteen things that went wrong on the Windows remote and must be checked on a Mac.
6. When you need them: `docs/NATIVE-PORT.md` (the design, the R rulings the code cites), `core/PROTOCOL.md`
   (the frames between a shell and the deck).

## Where the code stands (2026-12-16)
- This branch point: `main`. The last commit that went through the Mac runners green is `780ef38` (2026-12-15: 484
  driven checks, 0 failed, as the open-source export `scroton/flight-deck` branch `mac-port`, commit `07b5754`; that
  export is what the first Mac tester's kit built).
- Since `780ef38` the shared core changed in these files only, all plain C++17, tested on Windows and never
  compiled with Apple clang. Changed: `core/deck/agy.cpp`, `agy.hpp`, `deck.cpp`, `deck_impl.hpp`, `deck_more.cpp`,
  `deck.hpp`, `held.cpp`, `held.hpp`, `options.cpp`, `options.hpp`, `pause.hpp`, `platform.cpp`, `platform.hpp`,
  `restorerefresh.hpp`, `rules.cpp`, `seams.hpp`, `server.cpp`, `core/session/meta.cpp`, `transcript.cpp`, `transcript.hpp`. New: `core/deck/codex.cpp`,
  `codex.hpp`, `codex_prompts.hpp`, `deck_codex.cpp` (Codex tiles), `prompts.cpp`, `prompts.hpp` (the user's own
  prompts), `skills.cpp`, `skills.hpp`, `deck_skills.cpp` (the deck's skills, installed for each kind of session: the Mac
  app carries them and refreshes its own at the start; its Settings has no line and no button for them yet). In the
  shell: `mac/Sources/ClaudeDeck/Compaction.swift` and `SendMany.swift`, and three functions of
  `mac/Sources/DeckMacSeams/PosixSeams.cpp` (`isLink`, `realPath`, `makeExecutable`), written on Windows with no Swift
  toolchain. (`git diff --stat 780ef38 -- core mac` is the list as it stands.) If `main` does not build
  here, check whether `780ef38` does, and say which of those files is the cause.
- `grep -rn VERIFY mac/Sources mac/Package.swift` lists the lines whose API shape was written from memory (about
  116). A mark that compiled is not thereby right at runtime: check each one you meet, then delete the mark.

## Rules
- Work on a branch: `git checkout -b mac/bringup-<yyyy-mm-dd> origin/main`. Commit often. Push the branch. **Never
  push to `main`**; open a pull request into `main` when a part is done (title `mac: ...`).
- **In the open-source copy instead** (`github.com/scroton/flight-deck`; the owner, 2026-12-16: "he can integrate into
  the public version also if he wants"): it is the same tree after an export that changes names, and its Mac branch
  is `mac-port`, not `main`. Fork it, branch from `mac-port`, open the pull request into `mac-port`. Everything else
  here holds as written.
- `mac/**` is yours to change. In `core/**` change only what Apple clang or libc++ needs (a missing `#include`, a
  warning), as small as possible, and list every core file you touched in the pull request: Windows ships from the
  same files and its suites run on a Windows PC, not here. Do not change `windows/`, `renderer/`, `lib/`, `main.js`
  or the tests' fixtures. If the right fix is in the core's behaviour, write it up in the pull request and leave it.
- Keep a work file from the start: `docs/work/active/<yyyy-mm-dd>-mac-bringup.md` (what you did, what passed with
  its numbers, what is open, the exact next step). The newest state of the work lives there, not in the chat.
- **Scratch decks only**, until the person says otherwise: `--test --state-dir /tmp/deck-scratch` starts a deck with
  no Claude sessions, no account, loopback only. Never start a Claude Code or Gemini session from the app, never read
  the Keychain, never use `--allow-claude`, never open the real app (part 4 of the hand test) without their word.
- No `sudo`. No password, token or link with a token in the chat, in a file or in a commit: a remote desk's link is
  a secret.
- Say what happened, plainly. A check you did not run is "not run", never "passed". Numbers with every result.

## The order of work
0. **The Mac.** macOS 13 or later. `xcode-select --install` if `swift --version` does not answer (the person clicks
   it). Xcode 15.3 or later / Swift 5.10 is what the code was written for; say what this Mac has.
1. **The core, the bridge, the seams, with Apple clang**: steps 1 to 3 of the README's "First-build checklist"
   (the five core suites, `bridge_test`: 256 passed on Windows, `seams_smoke`). Minutes each. Do these first: a
   failure here is cheaper to read than the same failure inside `swift build`.
2. **`cd mac && swift build`**, then one window: `.build/debug/ClaudeDeck --test --state-dir /tmp/deck-scratch`.
3. **The scripted checks on this screen** (HAND-TEST part 1): `bash tools/ci-run.sh .build/debug/ClaudeDeck`, about
   25 minutes, nobody touches the Mac. It ends `---- summary: N ok, M FAIL`. Every FAIL is a find: keep
   `mac/test-out/`, read the run's `.log.txt` and picture, fix, run that package again
   (`CI_RUNS_ONLY`, see TESTDRIVER.md).
4. **The hand test with the person** (HAND-TEST part 2, 15 minutes): you read them each row, they try it and say
   what they see; you note it, with their screenshot, and fix what is wrong. Real keys, a real trackpad, a real
   input method and a Retina screen have never met this code: this is where most finds will be.
5. **As a remote of a running deck** (HAND-TEST part 3) needs a link from a deck's owner. Ask the person; skip it
   if there is none, and say so.
6. **The app bundle** (`swift build -c release && tools/make-app.sh`): never run on a Mac. Toasts, the Dock icon, a
   restart. Only this step gives notifications.
7. **Then the rows.** `mac/PARITY.md`: the rows marked not started, and the drafted rows with no `Driven:` line, in
   the order the person cares about. Each fix gets a scripted run where the driver can reach it.

## What to bring back
- The branch and its pull request, the work file, and `mac/PARITY.md` / `mac/README.md` brought up to what is now
  true ("No person has used it" stops being true today: say what was tried and on which Mac and macOS).
- From part 3: the summary line and, for each FAIL, its picture and `.log.txt`. From part 4: one line a find, with
  the screenshot. `deck.log` from the state folder used. For a crash: the newest
  `~/Library/Logs/DiagnosticReports/ClaudeDeck*.ips`.
- What you could not do and why, as a list at the top of the pull request.

## Not needed
`mac/kit/` is a test kit for a Mac whose owner is not a developer (it builds, tests and mails results by itself, and
it assumes Claude Code). You are doing the same steps by hand with the person beside you: leave the kit alone.
