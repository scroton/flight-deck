# Installing the Mac app from a release

Needs macOS 13 or later, Apple silicon or Intel, and at least one AI coding agent: Claude Code, Codex, Gemini's `agy`
or Grok (the setup offers each one's own installer). The app is `Flight Deck.app` (`scroDeck.app` in the public build;
use that name below).

**In one command** (Terminal; no password, nothing as administrator):

```bash
curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh
```

It takes the newest release of the edition's own repo (`--repo <owner/name>` takes another one's), checks the zip's sha256 against the release's `SHA256SUMS` before unpacking anything, puts the app in
`~/Applications` (an older copy of the same app is replaced; another app of that name, or the deck while it runs, is
not; that is your own Applications folder, not the one in the Finder's sidebar: open the app there or with Spotlight),
and starts its setup: which agents you use, each one installed and checked, then one of them does the rest in
Terminal. Fetched with curl, the zip carries no quarantine mark, so macOS should not stop the app at its first start
(step 3 below); if the zip or the app does carry one, the install says so and leaves it. `--unattended` asks nothing
(for an agent that runs it for you: the paragraph at the top of `docs/INSTALL.md`); `--help` lists the options.
**Not yet tried on a real Mac.**

**By hand:**

1. Download the `...-mac-universal.zip` of the release and double-click it: the app appears beside it.
2. Drag the app into Applications (your own `~/Applications` works too, and needs no admin). Do this before opening it: opened
   from Downloads, macOS runs it from a temporary place.
3. Open it. **The first time, macOS refuses:** "Flight Deck" Not Opened. Apple could not verify "Flight Deck" is free of malware
   that may harm your Mac or compromise your privacy. That is expected: the app is signed, but not with a paid Apple
   certificate. **Click Done, not Move to Trash.** Then, once:
   - open **System Settings, Privacy & Security**, scroll down to the line about the app, click **Open Anyway**, and confirm;
   - or, in Terminal, with the path where you put it:
     `xattr -dr com.apple.quarantine "/Applications/Flight Deck.app"` (or `"$HOME/Applications/Flight Deck.app"`).

   (Right-click, Open no longer gets past this on recent macOS.) After that it opens normally. `spctl` goes on calling the app
   "rejected" even then: that says only that it has no paid certificate.
4. macOS asks whether the app may send notifications: that is how the deck says a session is waiting for you. The first
   time it reads a Claude Code sign-in from the Keychain (Claude users only), macOS asks for that too.
5. The first-run setup: `"~/Applications/Flight Deck.app/Contents/Resources/setup/open-setup-session.sh"` in Terminal
   (the one command runs it for you).

**Check the download first** if you like: `SHA256SUMS` of the release lists the zip, and is signed with the release key.
`shasum -a 256 <the zip>` must give the same hash; with GnuPG installed, `gpg --import KEYS` and
`gpg --verify SHA256SUMS.asc SHA256SUMS`.

**Updating.** From the version after 0.9.2 the Mac app updates itself: the command palette (Cmd+Shift+P) has **Check for
updates**. It looks at the releases, downloads the newer Mac app, checks it against the release's list of checksums (and the
list's signature too, when gpg is installed on your Mac), puts it in place of this app and offers a restart, which keeps your
sessions. To have it look by itself, tick **Look for a newer version by itself** in Settings > Layout. An app that was
downloaded this way is not stopped by macOS at its first start. Up to 0.9.2: quit the app, replace it with the one from the
new release, and allow it once more as in step 3. Either way your tiles, layout and settings stay: they are in
`~/Library/Application Support`, not in the app. macOS may ask again about notifications, because each build has a signature
of its own.

**Quitting.** Closing the window (Cmd+W) stops nothing: the deck stays in the Dock with its sessions running. Cmd+Q stops them,
and asks first. Claude, Gemini and Codex sessions come back when the deck opens again; plain terminals do not.

**Beside the Electron deck.** That one is also called Flight Deck on a Mac, so keep the two in different folders. They keep their
state in different places, and a session can only be open in one of them at a time.

**Bringing the Electron deck's tiles and settings over, once.** The first-run setup offers it when it finds an Electron deck's tiles on this Mac and this deck has none of its own yet: answer yes and it stops there and prints the command below with your folders in it. By hand: quit both decks, then in Terminal:

```
"/Applications/Flight Deck.app/Contents/Resources/bin/import-from-electron.sh" \
  --source "$HOME/Library/Application Support/claude-deck" \
  --destination "$HOME/Library/Application Support/claude-deck-native/local" --dry-run
```

It says what it would copy (tiles, settings, triggers, held prompts, the usage cache, ask drafts). The same line without
`--dry-run` copies. It only reads the Electron deck's folder, refuses while either deck runs, and never replaces a file the
native deck already has unless you add `--force` (the old one is kept in an `import-backup` folder). Add `--phone-off` to
try the native deck while the Electron one still serves the phone. (The app in `~/Applications`: use that path instead.)

Building it yourself instead: `cd mac && swift build -c release && tools/make-app.sh` (the Command Line Tools are enough). An app
built on the Mac that uses it opens without step 3.
