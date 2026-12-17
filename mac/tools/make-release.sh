#!/usr/bin/env bash
# mac/tools/make-release.sh - the Mac app as a release ships it: one .app for Apple silicon AND Intel, in a zip.
#
#   mac/tools/make-release.sh [<out folder>]      (default mac/out)  -> <out>/<Programs name>-<version>-mac-universal.zip
#
# Each half is built by itself and joined with lipo: `swift build --arch a --arch b` needs the whole Xcode, this needs only
# the Command Line Tools. The bundle is tools/make-app.sh's, signed ad hoc: macOS asks the person who downloads it to allow
# it once (mac/INSTALL.md). The zip is ditto's, so the signature and the x bits survive unpacking.
# A release's workflow: .github/workflows/mac-release.yml.
set -euo pipefail
[ "$(uname -s)" = Darwin ] || { echo "make-release: macOS only" >&2; exit 1; }
MAC="$(cd "$(dirname "$0")/.." && pwd)"; REPO="$(cd "$MAC/.." && pwd)"
OUT="${1:-$MAC/out}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
edname() { sed -n "s/^#define DECK_EDITION_$1 \"\(.*\)\"/\1/p" "$REPO/core/deck/edition.hpp" | head -1; }
NAME="$(edname PROGRAMS_DIR)"; APPNAME="$(edname MAC_APP)"
VERSION="$(head -n 1 "$REPO/VERSION" 2>/dev/null | tr -d ' \r\n' || true)"     # (release 41: the VERSION file first, as make-app.sh)
[ -n "$VERSION" ] || VERSION="$(sed -n 's/^#define CLAUDE_DECK_NATIVE_VERSION "\(.*\)"/\1/p' "$REPO/core/deck/version.hpp" | head -1)"
[ -n "$NAME" ] && [ -n "$APPNAME" ] && [ -n "$VERSION" ] || { echo "make-release: no name or version in core/deck" >&2; exit 1; }
cd "$MAC"
for a in arm64 x86_64; do
  echo "== swift build, $a"
  swift build -c release --arch "$a" --scratch-path "$MAC/.build-$a"
done
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
lipo -create -output "$WORK/ClaudeDeck" \
  "$(swift build -c release --arch arm64 --scratch-path "$MAC/.build-arm64" --show-bin-path)/ClaudeDeck" \
  "$(swift build -c release --arch x86_64 --scratch-path "$MAC/.build-x86_64" --show-bin-path)/ClaudeDeck"
DECK_APP_BIN="$WORK/ClaudeDeck" bash "$MAC/tools/make-app.sh" "$WORK/app"
APP="$WORK/app/$APPNAME.app"
codesign --verify --deep --strict "$APP"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/ClaudeDeck")"
case "$ARCHS" in *arm64*) ;; *) echo "make-release: no arm64 half ($ARCHS)" >&2; exit 1;; esac
case "$ARCHS" in *x86_64*) ;; *) echo "make-release: no x86_64 half ($ARCHS)" >&2; exit 1;; esac
ZIP="$OUT/$NAME-$VERSION-mac-universal.zip"; rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "built $ZIP ($ARCHS)"
shasum -a 256 "$ZIP"
