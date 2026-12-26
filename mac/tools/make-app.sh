#!/usr/bin/env bash
# mac/tools/make-app.sh — wrap the SwiftPM build in "Flight Deck.app" so it has a bundle identifier (toasts
# need one), a Dock icon and its own name. First run on a Mac: 2026-12-17. The Electron deck's counterpart is
# tools/mac-make-app.sh (a launcher bundle); this one holds the real binary.
#
#   cd mac && swift build -c release && tools/make-app.sh            -> ~/Applications/Flight Deck.app
#   tools/make-app.sh /Applications
#
# The pages the deck serves to a phone or a remote desk (renderer/, lib/, assets/, node_modules/@xterm) are copied
# into Contents/Resources: that folder is DBOptions.asset_root. bin/userswitch goes to Contents/Resources/bin.
# The first-run setup goes to Contents/Resources/setup: open-setup-session.sh (which agents you use, each made ready,
# then a session of one of them in Terminal; no admin) and setup/setup-prompt.md beside it. The deck's skills, for each kind of
# session (skills/, skills-gemini/, skills-codex/, skills-grok/: every folder with a SKILL.md, without tests and caches), go to the same
# names in Contents/Resources with their version (skills/shipped.json), and the two commands some of them run to
# Contents/Resources/bin: core/deck/skills.hpp installs them from there.
# Signed AD HOC, not notarised: it opens at once on the machine that built it; a downloaded copy has to be allowed once
# (mac/INSTALL.md). DECK_APP_BIN=<program> wraps another build: tools/make-release.sh gives the two-processor one.
set -euo pipefail
[ "$(uname -s)" = Darwin ] || { echo "make-app: macOS only" >&2; exit 1; }
MAC="$(cd "$(dirname "$0")/.." && pwd)"; REPO="$(cd "$MAC/.." && pwd)"
DEST="${1:-$HOME/Applications}"
# the names: the edition's (core/deck/edition.hpp: "Flight Deck", app.claude-deck.native in this copy)
edname() { sed -n "s/^#define DECK_EDITION_$1 \"\(.*\)\"/\1/p" "$REPO/core/deck/edition.hpp" | head -1; }
APPNAME="$(edname MAC_APP)"; BUNDLE_ID="$(edname MAC_BUNDLE_ID)"; STATE_NAME="$(edname STATE_DIR)"; PRODUCT="$(edname PRODUCT)"
[ -n "$APPNAME" ] && [ -n "$BUNDLE_ID" ] && [ -n "$STATE_NAME" ] || { echo "make-app: no edition names in core/deck/edition.hpp" >&2; exit 1; }
APP="$DEST/$APPNAME.app"
BIN="${DECK_APP_BIN:-$MAC/.build/release/ClaudeDeck}"
[ -x "$BIN" ] || { echo "make-app: build first:  (cd mac && swift build -c release)" >&2; exit 1; }
# The phone page and the browser desk need three packages that git does not carry; without them both come up with no terminal
# (addon-unicode11: wide characters in two cells, 2026-12-17)
for p in xterm-6.0.0 addon-fit-0.11.0 addon-unicode11-0.9.0; do
  x="${p%-*}"; [ ! -f "$REPO/node_modules/@xterm/$x/package.json" ] || continue
  echo "make-app: node_modules/@xterm/$x is missing. Get it with (no npm needed), then run this again:" >&2
  echo "  mkdir -p \"$REPO/node_modules/@xterm/$x\" && curl -fsSL https://registry.npmjs.org/@xterm/$x/-/$p.tgz | tar -xzf - -C \"$REPO/node_modules/@xterm/$x\" --strip-components 1" >&2
  MISSING=1
done
[ -z "${MISSING:-}" ] || exit 1
BUILD="$(git -C "$REPO" log -1 --format=%cd --date=format:%Y%m%d 2>/dev/null || true)"; COMMIT="$(git -C "$REPO" rev-parse --short=7 HEAD 2>/dev/null || true)"
# the version (release 41): the repo's VERSION file (its first line, e.g. 0.9.0), else core/deck/version.hpp; the build's tag:
# DECK_BUILD_TAG when the release names one (the release's own tag), else <commit date>-<commit>. Both show in Settings and About.
VERSION="$(head -n 1 "$REPO/VERSION" 2>/dev/null | tr -d ' \r\n' || true)"
[ -n "$VERSION" ] || VERSION="$(sed -n 's/^#define CLAUDE_DECK_NATIVE_VERSION "\(.*\)"/\1/p' "$REPO/core/deck/version.hpp" | head -1)"
BUILD_TAG="${DECK_BUILD_TAG:-$BUILD${COMMIT:+-$COMMIT}}"
# Another app of this name (the Electron deck's package installs a "Flight Deck.app" too) is never replaced
if [ -e "$APP" ]; then
  HAS="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null || true)"
  [ "$HAS" = "$BUNDLE_ID" ] || { echo "make-app: $APP is another app (${HAS:-no identifier}): not touched. Give another folder:  tools/make-app.sh <folder>" >&2; exit 1; }
fi
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
cp "$BIN" "$APP/Contents/MacOS/ClaudeDeck"
for d in renderer lib assets; do [ -d "$REPO/$d" ] && cp -R "$REPO/$d" "$APP/Contents/Resources/$d"; done
mkdir -p "$APP/Contents/Resources/node_modules"; cp -R "$REPO/node_modules/@xterm" "$APP/Contents/Resources/node_modules/@xterm"
[ -f "$REPO/bin/userswitch" ] && cp "$REPO/bin/userswitch" "$APP/Contents/Resources/bin/userswitch"
for c in deck-link deck-tile-model deck-ctl deck-board; do [ ! -f "$REPO/bin/$c" ] || { cp "$REPO/bin/$c" "$APP/Contents/Resources/bin/$c"; chmod +x "$APP/Contents/Resources/bin/$c"; }; done   # (git on Windows keeps no x bit)
# the command-line launcher (Alex, 2026-12-18: the native deck had none; windows/src/app.cpp installLauncher is its twin):
# starts THIS app with whatever follows (flightdeck --debug). It only sits in the bundle: a link to it in ~/.local/bin is
# made from the palette ("Install the command-line launcher"), never by itself. Its name is the Windows exe's, lower case.
LAUNCHER="$(edname EXE)"; LAUNCHER="${LAUNCHER%.exe}"; LAUNCHER="$(printf %s "$LAUNCHER" | tr A-Z a-z)"; [ -n "$LAUNCHER" ] || LAUNCHER=flightdeck
cat > "$APP/Contents/Resources/bin/deck-launcher" <<'LAUNCH'
#!/bin/sh
# The deck's command-line launcher (written by make-app.sh). $0 may be a link in ~/.local/bin: followed to the bundle.
self="$0"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t";; *) self="$(dirname "$self")/$t";; esac
done
app="$(cd "$(dirname "$self")/../../.." && pwd -P)"
if [ "$#" -gt 0 ] && pgrep -f "$app/Contents/MacOS/ClaudeDeck" >/dev/null 2>&1; then
  echo "The deck is already running: its window comes forward, and the options ($*) are not applied." >&2
  echo "Quit it first, or for the debug port use the palette: Debug port: open for this run." >&2
fi
exec open "$app" --args "$@"
LAUNCH
chmod +x "$APP/Contents/Resources/bin/deck-launcher"
# the one-time import from the Electron deck (windows/package/import-from-electron.ps1 is its twin; Alex, 2026-12-18): run by
# hand, with both decks closed. The edition's own folder name in its examples.
sed -e "s/claude-deck-native/$STATE_NAME/g" "$MAC/tools/import-from-electron.sh" > "$APP/Contents/Resources/bin/import-from-electron.sh"
chmod +x "$APP/Contents/Resources/bin/import-from-electron.sh"
# the guides, to read later (the Windows package carries the same two in docs\: parity row A13; the palette's "Open the
# user guide" / "Open the setup guide" rows show only when the file is there). Alex, 2026-12-18: the 0.9.1 bundle had no docs.
mkdir -p "$APP/Contents/Resources/docs"
[ ! -f "$REPO/docs/USER-GUIDE.md" ] || cp "$REPO/docs/USER-GUIDE.md" "$APP/Contents/Resources/docs/USER-GUIDE.md"
[ ! -f "$REPO/build/guide/setup-guide.html" ] || cp "$REPO/build/guide/setup-guide.html" "$APP/Contents/Resources/docs/setup-guide.html"
# ...and the other docs the Electron app carried (2026-12-19): every docs/*.md of this tree, as the Windows package
# does (make-package.ps1), so the public edition ships what its tree has. NOT the maintainer's two working papers, the
# handoff log and the desk prompt: the private edition's packages are downloaded from a public releases repo.
for f in "$REPO"/docs/*.md; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in HANDOFF.md|DESK-PROMPT.md) continue;; esac
  cp "$f" "$APP/Contents/Resources/docs/$(basename "$f")"
done
# (a tree without setup/ - the public edition's before 2026-12-17 - makes an app without it)
if [ -f "$REPO/setup/setup-prompt.md" ]; then
mkdir -p "$APP/Contents/Resources/setup"
cp "$REPO/setup/setup-prompt.md" "$APP/Contents/Resources/setup/setup-prompt.md"
# (the edition's names in the copy: identity in this one)
sed -e "s/claude-deck-native/$STATE_NAME/g" -e "s/Flight Deck/$APPNAME/g" "$MAC/tools/open-setup-session.sh" > "$APP/Contents/Resources/setup/open-setup-session.sh"
chmod +x "$APP/Contents/Resources/setup/open-setup-session.sh"
fi
# the deck's skills, by listing: a new one needs no change here (what is left out: core/deck/skills.cpp `ships`)
for set in skills skills-gemini skills-codex skills-grok; do
  for d in "$REPO/$set"/*/; do
    [ -f "${d}SKILL.md" ] || continue
    to="$APP/Contents/Resources/$set/$(basename "$d")"; mkdir -p "$to"
    (cd "$d" && find . -type f ! -path '*/test/*' ! -path '*/tests/*' ! -path '*/__pycache__/*' ! -path '*/.*' ! -name '*.pyc' ! -path './settings.json' -print) | while IFS= read -r f; do
      f="${f#./}"; mkdir -p "$to/$(dirname "$f")"; cp "$d$f" "$to/$f"
    done
  done
done
[ ! -f "$REPO/skills/shipped.json" ] || cp "$REPO/skills/shipped.json" "$APP/Contents/Resources/skills/shipped.json"
if [ -f "$REPO/assets/icon.png" ]; then
  ICONSET="$(mktemp -d)/icon.iconset"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$REPO/assets/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$REPO/assets/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/icon.icns"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$APPNAME</string>
  <key>CFBundleDisplayName</key><string>$APPNAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>ClaudeDeck</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION:-0.1.0}</string>
  <key>CFBundleVersion</key><string>${BUILD:-${VERSION:-0.1.0}}</string>
  <key>DeckCommit</key><string>${COMMIT:-}</string>
  <key>DeckBuildTag</key><string>${BUILD_TAG:-}</string>
  <key>DeckLauncherName</key><string>$LAUNCHER</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# The edition's release key (the public half), for the updater: where gpg is on the Mac, a release's signature is checked
# against THIS file and nothing fetched (Updater.swift). The tree's own KEYS: each edition has its own.
[ ! -f "$REPO/KEYS" ] || cp "$REPO/KEYS" "$APP/Contents/Resources/KEYS"
# An AD-HOC signature over the whole bundle (no identity, no Apple account): the linker signs only the binary, and macOS
# wants the Info.plist sealed in before it gives an app notifications. Extended attributes (a download's quarantine mark,
# copied in with the pages) would make codesign refuse. A real Developer ID signature replaces this one (mac/README.md).
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
echo "built $APP"
[ ! -f "$APP/Contents/Resources/setup/open-setup-session.sh" ] || echo "first run (your agents, then the rest by one of them):  \"$APP/Contents/Resources/setup/open-setup-session.sh\""
