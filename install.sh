#!/bin/sh
# install.sh - the deck in one command, on a Mac: the newest release, checked, installed for you alone (no admin, no
# password), then its first-run setup. In Terminal:
#     curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh
# With options:
#     curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh -s -- --unattended --agents codex
#   --repo <owner/name>   the GitHub repo whose newest release is taken (default: this edition's own)
#   --tag <tag>           that release instead of the newest
#   --from <folder>       take SHA256SUMS and the zip from this folder instead of GitHub (offline; the tests)
#   --dest <folder>       where the app goes (default ~/Applications: yours alone, no password)
#   --agents <list>       the agents you use: claude, gemini (agy), codex, grok - for the setup (default: the ones found)
#   --driver <agent>      the one that runs the rest of the setup (default: the first of them)
#   --unattended          ask nothing: every question takes its default, no dialog, no Terminal window; the setup
#                         prompt's path is printed for the agent that ran this
#   --dry-run             the setup opens, installs and starts nothing (the app itself is still put in place)
#   --no-setup            install only
#   --remote-control yes  for the setup: your sessions also reachable from the AI makers' own apps (default no; it lets
#                         that company's app or website steer sessions on this computer; the deck does not need it)
# Or as environment variables: DECK_REPO, DECK_TAG, DECK_FROM, DECK_DEST, DECK_AGENTS, DECK_DRIVER, DECK_UNATTENDED=1,
# DECK_REMOTE_CONTROL.
# In order: the release's SHA256SUMS; the Mac zip it lists (by name: *-mac-universal.zip); its sha256 against that list -
# a mismatch stops everything before a single file is unpacked; a quarantine mark, if the zip or the app has one, is
# shown and left as it is; the app put in --dest (an older copy of the same app is replaced; another app of that name, or
# the deck while it runs, is not); then the app's own setup (Contents/Resources/setup/open-setup-session.sh).
# Fetched with curl the files carry no quarantine mark, so macOS does not stop the app at its first start.
# Not checked here: the release's signature (SHA256SUMS.asc): with GnuPG, `gpg --verify SHA256SUMS.asc SHA256SUMS`.
# Plain POSIX sh: the whole script is read before anything runs (main at the end), so `curl ... | sh` is safe.
set -eu

main() {
  PRODUCT='scroDeck'
  REPO="${DECK_REPO:-scroton/flight-deck}"   # the edition's releases repo (each edition's copy has its own)
  TAG="${DECK_TAG:-}"; FROM="${DECK_FROM:-}"; DEST="${DECK_DEST:-$HOME/Applications}"
  AGENTS="${DECK_AGENTS:-}"; DRIVER="${DECK_DRIVER:-}"; UNATT="${DECK_UNATTENDED:-}"; DRY=0; SETUP=1; REMOTE="${DECK_REMOTE_CONTROL:-}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) REPO="${2:?--repo needs owner/name}"; shift;;
      --tag) TAG="${2:?--tag needs a tag}"; shift;;
      --from) FROM="${2:?--from needs a folder}"; shift;;
      --dest) DEST="${2:?--dest needs a folder}"; shift;;
      --agents) AGENTS="${2:?--agents needs a list}"; shift;;
      --driver) DRIVER="${2:?--driver needs an agent}"; shift;;
      --remote-control) REMOTE="${2:?--remote-control needs yes or no}"; shift;;
      --unattended) UNATT=1;;
      --dry-run) DRY=1;;
      --no-setup) SETUP=0;;
      -h|--help) sed -n '2,26p' "$0" 2>/dev/null || true; return 0;;
      *) die "unknown option: $1 (--help lists them)";;
    esac
    shift
  done
  [ "$UNATT" = 1 ] || UNATT=0
  [ "$(uname -s)" = Darwin ] || die "this is the Mac install; on Windows, in PowerShell: irm https://raw.githubusercontent.com/scroton/flight-deck/main/install.ps1 | iex"
  case "$REPO" in */*/*|/*|*/|*[!A-Za-z0-9_./-]*) die "--repo must be owner/name, not '$REPO'";; */*) ;; *) die "--repo must be owner/name, not '$REPO'";; esac
  # inside another program (an agent's shell tool) there is no terminal: the setup's dialogs would wait on the screen
  if [ "$UNATT" = 0 ] && [ ! -t 0 ] && ! (exec < /dev/tty) 2>/dev/null; then UNATT=1; say '(no terminal to ask in: unattended, every question takes its default)'; fi
  if command -v shasum >/dev/null 2>&1; then SHA='shasum -a 256'; elif command -v sha256sum >/dev/null 2>&1; then SHA='sha256sum'; else die 'no shasum on this Mac'; fi

  say "$PRODUCT - install, for you alone (no administrator password)"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/deck-install.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  trap 'exit 1' INT TERM HUP

  # ---- 1. the release: its list of hashes, and the Mac zip by name
  if [ -n "$FROM" ]; then
    [ -f "$FROM/SHA256SUMS" ] || die "no SHA256SUMS in $FROM"
    say "  release    from the folder $FROM"
    cp "$FROM/SHA256SUMS" "$WORK/SHA256SUMS"
  else
    command -v curl >/dev/null 2>&1 || die 'curl is missing'
    if [ -z "$TAG" ]; then
      url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")" || die "cannot reach the releases of $REPO"
      TAG="${url##*/tag/}"
      [ -n "$TAG" ] && [ "$TAG" != "$url" ] || die "$REPO has no release yet"
    fi
    BASE="https://github.com/$REPO/releases/download/$TAG"
    say "  release    $REPO $TAG"
    curl -fsSL "$BASE/SHA256SUMS" -o "$WORK/SHA256SUMS" || die "the release $TAG of $REPO has no SHA256SUMS: nothing was downloaded"
  fi
  line="$(tr -d '\r' < "$WORK/SHA256SUMS" | grep -E '^[0-9A-Fa-f]{64}[[:space:]]+\*?[^/[:space:]]+-mac-universal\.zip$' | head -n 1 || true)"
  [ -n "$line" ] || die 'the release lists no Mac zip (*-mac-universal.zip) in its SHA256SUMS: nothing was downloaded'
  want="$(printf '%s' "$line" | awk '{print tolower($1)}')"
  name="$(printf '%s' "$line" | awk '{print $2}')"; name="${name#\*}"
  if [ -n "$FROM" ]; then cp "$FROM/$name" "$WORK/$name"; origin="$FROM/$name"
  else curl -fsSL "$BASE/$name" -o "$WORK/$name" || die "SHA256SUMS lists $name but it could not be downloaded"; origin="$WORK/$name"; fi

  # ---- 2. its sha256, before anything is unpacked
  got="$($SHA "$WORK/$name" | awk '{print tolower($1)}')"
  [ "$got" = "$want" ] || die "the sha256 of $name is $got, but SHA256SUMS says $want: NOTHING was unpacked or installed"
  say "  zip        $name  (sha256 as SHA256SUMS lists it)"

  # ---- 3. a quarantine mark: said, never removed
  if command -v xattr >/dev/null 2>&1 && q="$(xattr -p com.apple.quarantine "$origin" 2>/dev/null)" && [ -n "$q" ]; then
    say "  mark       the zip carries macOS's quarantine mark ($q). It is left on it as it is."
  else
    say "  mark       none on the zip: fetched this way, macOS does not stop the app at its first start"
  fi

  # ---- 4. unpacked into the temp folder: no entry may point outside it
  if command -v unzip >/dev/null 2>&1; then
    unzip -Z1 "$WORK/$name" > "$WORK/entries" 2>/dev/null || die "$name is not a zip"
    if grep -E '(^|/)\.\.(/|$)|^/' "$WORK/entries" >/dev/null; then die "the zip holds a path outside its folder: not installed"; fi
  fi
  mkdir "$WORK/unpacked"
  if command -v ditto >/dev/null 2>&1; then ditto -x -k "$WORK/$name" "$WORK/unpacked"
  else unzip -q "$WORK/$name" -d "$WORK/unpacked"; fi
  app=''
  for a in "$WORK"/unpacked/*.app "$WORK"/unpacked/*/*.app; do [ -d "$a" ] && { app="$a"; break; }; done
  [ -n "$app" ] || die "the zip holds no .app: not a release of the deck"
  appname="$(basename "$app")"
  if command -v xattr >/dev/null 2>&1 && xattr -r -l "$app" 2>/dev/null | grep -q com.apple.quarantine; then
    say "  mark       $appname carries macOS's quarantine mark: it is left as it is, so macOS asks once at its first"
    say "             start (System Settings, Privacy & Security, Open Anyway: mac/INSTALL.md)"
  fi

  # ---- 5. into --dest: an older copy of the SAME app (its bundle id) is replaced; nothing else is
  mkdir -p "$DEST"
  target="$DEST/$appname"
  newid="$(bundle_id "$app")"
  if [ -e "$target" ]; then
    oldid="$(bundle_id "$target")"
    [ "$oldid" = "$newid" ] || die "$target is another app (${oldid:-no identifier}): not touched. Give another folder: --dest <folder>"
    if command -v pgrep >/dev/null 2>&1 && pgrep -f "$target/Contents/MacOS/" >/dev/null 2>&1; then die "$appname is running: quit it (Cmd+Q), then run this again"; fi
  fi
  rm -rf "$target.installing"
  if command -v ditto >/dev/null 2>&1; then ditto "$app" "$target.installing"; else cp -R "$app" "$target.installing"; fi
  [ ! -e "$target" ] || mv "$target" "$WORK/previous.app"
  mv "$target.installing" "$target" || { [ ! -e "$WORK/previous.app" ] || mv "$WORK/previous.app" "$target"; die "could not put $appname in $DEST: the copy there is as it was"; }
  say "  installed  $target  (open it there - ~/Applications is not the Finder sidebar's Applications - or Spotlight: ${appname%.app})"

  # ---- 6. its setup
  [ "$SETUP" = 1 ] || { say "  setup      later: \"$target/Contents/Resources/setup/open-setup-session.sh\""; return 0; }
  s="$target/Contents/Resources/setup/open-setup-session.sh"
  [ -f "$s" ] || { say "  setup      this release's app has no setup script: start $appname from $DEST"; return 0; }
  say ''
  flag=''; flag2=''
  if grep -q SETUP_AGENTS "$s" 2>/dev/null; then
    [ -z "$AGENTS" ] || export SETUP_AGENTS="$AGENTS"
    [ -z "$DRIVER" ] || export SETUP_DRIVER="$DRIVER"
    case "$REMOTE" in yes|no) grep -q SETUP_REMOTE_CONTROL "$s" 2>/dev/null && export SETUP_REMOTE_CONTROL="$REMOTE";; esac
    [ "$UNATT" = 0 ] || flag='--unattended'
    [ "$DRY" = 0 ] || flag2='--dry-run'           # both: a preview of exactly the unattended run
  else
    # a release from before 2026-12-17: its setup knows Claude Code only, and has no unattended mode: --dry-run is the
    # one that asks nothing (it writes the prompt and opens nothing)
    [ -z "$AGENTS$DRIVER" ] || say "  note       this release's setup asks about Claude Code only; the next one asks which agents you use"
    if [ "$UNATT" = 1 ]; then flag='--dry-run'; export SETUP_SESSION="${SETUP_SESSION:-paste}"; fi
    [ "$DRY" = 0 ] || flag='--dry-run'
  fi
  bash "$s" $flag $flag2 < /dev/null
}

say() { printf '%s\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }
bundle_id() {     # an app's CFBundleIdentifier, read from its Info.plist (plutil when there is one)
  if command -v plutil >/dev/null 2>&1; then plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null && return 0; fi
  tr -d '\r\n\t' < "$1/Contents/Info.plist" 2>/dev/null | sed -n 's/.*<key>CFBundleIdentifier<\/key> *<string>\([^<]*\)<\/string>.*/\1/p'
}

main "$@"
