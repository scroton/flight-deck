#!/usr/bin/env bash
# mac/tools/make-release.sh - the Mac app as a release ships it: one .app for Apple silicon AND Intel, in a zip, and
# (2026-12-19, the user: "finish the installer pkg"; Alex's list: the old Electron app came as a .pkg and a .dmg) as an
# installer .pkg and a disk image.
#
#   mac/tools/make-release.sh [<out folder>]      (default mac/out)  -> <out>/<Programs name>-<version>-mac-universal.zip
#                                                                       the same name .pkg  (Installer: for me only, or all users)
#                                                                       the same name .dmg  (drag the app to Applications)
# The zip is what the updater and the one-command install read; the .pkg and the .dmg are for a person. mac/pkg holds
# the installer's pages and its postinstall (it starts the app's first-run setup as the person at the console).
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

# ---- the installer (.pkg): the same bundle, put in Applications by Installer. Not signed with a Developer ID (no paid
# signing): macOS asks the person to allow the package once (right-click, Open). An app Installer puts in place is not
# quarantined, so the app itself then opens without the "Open Anyway" step the zip needs.
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
PKGROOT="$WORK/pkgroot"; mkdir -p "$PKGROOT" "$WORK/scripts" "$WORK/res"
ditto "$APP" "$PKGROOT/$APPNAME.app"
# (never moved to wherever another copy of the app happens to be: it goes where the person said)
pkgbuild --analyze --root "$PKGROOT" "$WORK/component.plist" > /dev/null
/usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$WORK/component.plist"
sed "s/@APP@/$APPNAME/g" "$MAC/pkg/postinstall" > "$WORK/scripts/postinstall"; chmod +x "$WORK/scripts/postinstall"
for f in welcome conclusion; do sed -e "s/@APP@/$APPNAME/g" -e "s/@VERSION@/$VERSION/g" "$MAC/pkg/$f.html" > "$WORK/res/$f.html"; done
sed -e "s/@APP@/$APPNAME/g" -e "s/@PKGID@/$BUNDLE_ID.pkg/g" -e "s/@VERSION@/$VERSION/g" "$MAC/pkg/distribution.xml" > "$WORK/distribution.xml"
pkgbuild --root "$PKGROOT" --component-plist "$WORK/component.plist" --identifier "$BUNDLE_ID.pkg" --version "$VERSION" \
  --install-location /Applications --scripts "$WORK/scripts" "$WORK/component.pkg" > /dev/null
PKG="$OUT/$NAME-$VERSION-mac-universal.pkg"; rm -f "$PKG"
productbuild --distribution "$WORK/distribution.xml" --resources "$WORK/res" --package-path "$WORK" "$PKG" > /dev/null
[ -s "$PKG" ] || { echo "make-release: no package was written" >&2; exit 1; }
echo "built $PKG"
shasum -a 256 "$PKG"

# ---- the disk image (.dmg): the app beside a link to Applications
DMGROOT="$WORK/dmg"; mkdir -p "$DMGROOT"
ditto "$APP" "$DMGROOT/$APPNAME.app"; ln -s /Applications "$DMGROOT/Applications"
DMG="$OUT/$NAME-$VERSION-mac-universal.dmg"; rm -f "$DMG"
hdiutil create -quiet -volname "$APPNAME $VERSION" -srcfolder "$DMGROOT" -ov -format UDZO "$DMG"
[ -s "$DMG" ] || { echo "make-release: no disk image was written" >&2; exit 1; }
echo "built $DMG"
shasum -a 256 "$DMG"
