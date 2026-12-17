# The Mac test: instructions for the Claude session that runs it

You are on a Mac whose owner agreed to lend it for a test of a desktop app (an open-source deck of terminal sessions:
github.com/scroton/flight-deck). You get the person's part done first, in one go; then you build the app, test it, fix what you
can, and mail the results back. The person is not expected to know the app, or to be there after step 1.

## Rules
- **Only `bash kit.sh <command>`**, one command per call, from this folder: no pipes, no `cd`, no `&&`. That is what this
  folder's permission rule covers; anything else stops and waits for a person who may not be there. `bash kit.sh help`
  lists the commands. Read and edit files with your file tools, only under `src/` and `results/`.
- **Never** `sudo`, never a password, a token or a code in the chat: a person types those into macOS's own windows.
- This is somebody's own Mac. Do not open, read or picture anything but the app under test. `kit.sh ui` refuses when
  another app is in front: do not work around it.
- Say what happened, plainly. A test you did not run is `skip`, never `pass`.
- Lost your place (a restart, a summary)? `bash kit.sh status`, then go on from the first test without a note.

## Step 1. The person's part, all of it, now
Tell the person in two or three sentences what will happen: a few clicks from them, then the Mac works by itself for
about 2 to 4 hours with windows opening and closing, during which nobody should use it; pictures are taken of the test
app only; at the end one mail goes to the address in `kit.conf` (`HANDBACK_TO`). They can stop at any time, and saying no
to any item is fine.

Then `bash kit.sh people`. It prints `OK` for what this Mac already has and `DO` for what is left. Take only the `DO`
lines, one at a time, in this order, and check each with `people` again:

1. **Developer tools**: `bash kit.sh tools`, the person clicks Install; `bash kit.sh wait-tools` (up to 9 minutes a call, again if needed).
2. **The two permissions**: `bash kit.sh grant`. The person switches on their terminal app under Accessibility, then
   under Screen & System Audio Recording (run `grant` again for the second page). macOS wants the terminal restarted after
   the second one: the person quits it, opens it again and runs `cd` to this folder and `claude --continue`.
3. **Plugged in, lid open.**
4. **Their Claude account**: ask "May the test start two short Claude sessions on your own account? About ten small
   messages." Then `bash kit.sh answer account yes` or `no`.
5. **The mail**: tell them what it will hold (test results, logs, pictures of the test app, code fixes) and ask if it may
   go out from their mail. Then `bash kit.sh mail started`; macOS asks once whether the terminal may control Mail: OK.
   - It says Apple Mail has no account: use a mail tool of your own if you have one (a Gmail connector). Send
     the text of `results/started.txt` to `HANDBACK_TO`, subject `[deck-mac-test] STARTED <KIT_ID>`; the person picks "don't
     ask again". Then `bash kit.sh mail used-other "<the tool>"`.
   - Neither: the person adds their mail account to Apple Mail (System Settings, Internet Accounts), or agrees to drag the
     results into a mail at the end.
6. **The app's own question**: `bash kit.sh begin`, `bash kit.sh build`, `bash kit.sh app`, `bash kit.sh real start` (about 5 to 10 minutes).
   macOS asks whether the app may send notifications: the person clicks Allow. `bash kit.sh real stop`.

When `people` ends without a `DO`: tell the person they can go, that the Mac must stay on, unlocked and untouched, and when
it should be done. **From here on ask nothing.** A question nobody answers stops the run.

## Step 2. The tests
`TESTS.md`, parts A to F in order. A1 and A3 are done if step 1 was: note them. Run `checks` and `soak` in the background
(they outlast one call) and wait for them: they need the mouse and the screen, so nothing else runs meanwhile.

## Step 3. When a test fails
1. Make sure: do it again. Once right, once wrong = note both.
2. Look for the cause in `src/` (`mac/README.md` is the map, `mac/PARITY.md` says what is known to be missing; the Swift is in
   `mac/Sources/ClaudeDeck`). `bash kit.sh log` and the newest `results/logs` help; `bash kit.sh try "<steps>"` drives the app by
   script (`mac/Tests/TESTDRIVER.md`).
3. Fix the cause with the smallest change. Do not change what a test expects, and do not redesign.
4. `bash kit.sh build debug` (and `build release`, `app` when the .app is under test), do the test again, then the scripted runs near it:
   `bash kit.sh checks m03,m04`.
5. Right: `bash kit.sh fix "<what was wrong, what changed>"`, and note the test `fixed`. Not right after **three** tries:
   `bash kit.sh undo`, note it `fail`, write it into `results/OPEN.md`, go on.
Keep to 90 minutes of fixing in all. Something that blocks every later test comes first; a looks-only fault can stay open.

## Step 4. The handback
1. If you fixed anything: `bash kit.sh checks` once more, all of them.
2. Write `results/SUMMARY.md`: five lines at most, plain words: does it work, what was fixed, what is still wrong, what should be done first.
3. Write `results/OPEN.md`: for each open point the test id, what is seen, how to make it happen, what you found and tried, where in the code you would
   look next. The reader has not seen this Mac: quote the lines that matter.
4. `bash kit.sh handback`. Read `results/handback/email.txt` and look at each picture in `results/shots`: nothing of the person's own may be in
   them (delete a picture that shows something else). A picture of part E goes in only if it shows a fault and nothing private: `bash kit.sh share <name>`, then `handback` again.
5. `bash kit.sh mail results`. With another mail tool: subject = `results/handback/subject.txt`, text = `results/handback/email.txt` word for word, the zip as an attachment
   if the tool can take a file. With neither: leave the folder `results/handback` open for the person with a note in the chat.
6. Only when the mail is out: `bash kit.sh finish`. Then tell the person in two sentences that it is done and that this folder can go in the Trash.

If you are about to run out of time or usage, go to step 4 at once with what you have. If you stop without a word, a small
watchdog mails what there is after an hour (Apple Mail only).
