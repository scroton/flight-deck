#!/bin/bash
# mac/tools/import-from-electron.sh - a ONE-TIME copy of the Electron deck's state files into the native deck's state
# folder, on a Mac. The twin of windows/package/import-from-electron.ps1 (Alex, 2026-12-18: the Mac had none).
#   import-from-electron.sh --source <folder> --destination <folder>
#       [--files tiles.json,settings.json,...] [--phone-off] [--force] [--allow-running-source] [--dry-run]
# For a real switch, with BOTH decks closed:
#   --source "$HOME/Library/Application Support/claude-deck"
#   --destination "$HOME/Library/Application Support/claude-deck-native/local"
# Neither folder has a default on purpose: nothing is read or written that was not named.
#
# The native deck's files are the Electron deck's own shapes (core/deck is a port of main.js: tiles.json { tiles, groups,
# windows, deskLayout }, settings.json, triggers.json, held-prompts.json, usage-cache.json, ask-drafts.json), so the import
# is a copy. Rules it keeps, as the Windows script does:
#   - it COPIES, never moves, and writes nothing in the source;
#   - it refuses while the source deck runs (its running.json names a live process): the tiles would be the same
#     sessions, open in two decks. --allow-running-source overrides, for a look at the settings only;
#   - it refuses while the destination deck runs (it would write its own tiles.json over the import);
#   - a file already in the destination is never replaced unless --force, and then it is first moved to
#     <destination>/import-backup-<time>/;
#   - each file must parse as JSON (tiles.json must hold a `tiles` list) or nothing at all is copied;
#   - relaunch.json is NEVER imported (it names the Electron deck's launcher: the native deck would restart into the
#     Electron one), nor running.json, config.json, deck-state.json, uploads/, trigger-inbox/ or any backup folder.
# --phone-off: the copied settings.json gets phone.enabled = false. Use it to try the native deck while the Electron
#   one still serves the phone: the port and the token are copied as they are, and two decks cannot listen on one port.
# The Mac's own /bin/bash is 3.2 and its own perl has JSON::PP: nothing else is needed (no Node, no Python).
set -u
# The three small perl programs, each in a variable of its own: the Mac's bash 3.2 cannot be trusted with quotes inside
# "$( ... )", so nothing but a variable stands there. (None of them holds an apostrophe.)
PL_PID='local $/; my $t = <STDIN>; $t =~ s/^\x{EF}\x{BB}\x{BF}//; my $j = eval { JSON::PP->new->decode($t) }; print((ref $j eq "HASH" && defined $j->{pid} && $j->{pid} =~ /^[0-9]+$/) ? $j->{pid} : 0)'
PL_CHECK='
    my ($file) = @ARGV; open(my $h, "<:raw", $file) or do { print "cannot read"; exit 0 }; local $/; my $t = <$h>; close $h;
    my $body = $t; $body =~ s/^\x{EF}\x{BB}\x{BF}//;
    my $j = eval { JSON::PP->new->decode($body) }; if (!defined $j || $@) { print "does not parse as JSON"; exit 0 }
    if ($ENV{NAME} eq "tiles.json" && !(ref $j eq "HASH" && ref $j->{tiles} eq "ARRAY")) { print "holds no tiles list"; exit 0 }
    if ($ENV{NAME} eq "settings.json" && $ENV{PHONE_OFF} eq "1" && ref $j eq "HASH" && ref $j->{phone} eq "HASH" && $j->{phone}{enabled}) {
      my $n = ($t =~ s/("phone"\s*:\s*\{[^{}]*?"enabled"\s*:\s*)true/${1}false/);
      if (!$n) { print "phone.enabled could not be switched off in place"; exit 0 }
      my $b2 = $t; $b2 =~ s/^\x{EF}\x{BB}\x{BF}//; my $k = eval { JSON::PP->new->decode($b2) };
      if (!defined $k || $k->{phone}{enabled}) { print "the edit did not take"; exit 0 }
      open(my $w, ">:raw", $file) or do { print "cannot write the scratch copy"; exit 0 }; print $w $t; close $w;
    }
    print "ok";
'
PL_RECEIPT='
  my @files; while (my $l = <STDIN>) { chomp $l; next unless length $l; my ($f, $b, $s, $r) = split /\t/, $l;
    push @files, { file => $f, bytes => $b + 0, sha256 => $s, replaced => ($r eq "true" ? JSON::PP::true : JSON::PP::false) } }
  print JSON::PP->new->pretty->canonical->encode({ importedAt => $ENV{AT}, from => $ENV{FROM}, phoneOff => ($ENV{PHONE_OFF} eq "1" ? JSON::PP::true : JSON::PP::false), files => \@files });
'
SRC=""; DST=""; FILES="tiles.json,settings.json,triggers.json,held-prompts.json,usage-cache.json,ask-drafts.json"
PHONE_OFF=0; FORCE=0; ALLOW_RUNNING=0; DRY=0
die() { echo "import: $*" >&2; exit 1; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --source) [ "$#" -ge 2 ] || die "--source needs a folder"; SRC="$2"; shift 2 ;;
    --destination) [ "$#" -ge 2 ] || die "--destination needs a folder"; DST="$2"; shift 2 ;;
    --files) [ "$#" -ge 2 ] || die "--files needs a list"; FILES="$2"; shift 2 ;;
    --phone-off) PHONE_OFF=1; shift ;;
    --force) FORCE=1; shift ;;
    --allow-running-source) ALLOW_RUNNING=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "not an option: $1 (see --help)" ;;
  esac
done
[ -n "$SRC" ] || die "name the Electron deck's folder: --source <folder>"
[ -n "$DST" ] || die "name the native deck's state folder: --destination <folder>"
[ -d "$SRC" ] || die "no source folder: $SRC"
command -v perl >/dev/null 2>&1 || die "perl is not here (the Mac has its own in /usr/bin)"
perl -MJSON::PP -e 1 2>/dev/null || die "this perl has no JSON::PP"
SRC="$(cd "$SRC" && pwd -P)" || die "the source folder cannot be read"
# the destination may not exist yet: its parent decides where it really is
case "$DST" in /*) ;; *) DST="$(pwd -P)/$DST" ;; esac
DST="${DST%/}"
# (its nearest folder that is there says where it really is: a path through a link or with ".." in it is the same folder)
rest=""; probe="$DST"
while [ ! -d "$probe" ] && [ "$probe" != "/" ] && [ -n "$probe" ]; do rest="/$(basename "$probe")$rest"; probe="$(dirname "$probe")"; done
base="$(cd "$probe" && pwd -P)" || die "the destination's folder cannot be read"
[ "$base" = "/" ] && base=""
DSTREAL="$base$rest"; DST="$DSTREAL"
case "$DSTREAL/" in "$SRC"/*) die "source and destination must be two separate folders (neither inside the other)" ;; esac
case "$SRC/" in "$DSTREAL"/*) die "source and destination must be two separate folders (neither inside the other)" ;; esac

# main.js markRunning: running.json { pid, at } while the deck is up
deck_runs() {
  f="$1/running.json"
  [ -f "$f" ] || return 1
  pid=$(perl -MJSON::PP -e "$PL_PID" < "$f" 2>/dev/null)
  [ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null || return 1
  kill -0 "$pid" 2>/dev/null
}
if deck_runs "$SRC" && [ "$ALLOW_RUNNING" -eq 0 ]; then die "the deck that owns $SRC is running (running.json): close it first - its sessions must not be open in two decks. (--allow-running-source overrides.)"; fi
if deck_runs "$DST"; then die "the deck that owns $DST is running: close it first (it would write its own files over the import)"; fi

# ---- read and check everything before anything is written. What will be copied is made ready in a scratch folder.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/deck-import.XXXXXX")" || die "no scratch folder"
trap 'rm -rf "$WORK"' EXIT
PLAN=""; COUNT=0
OLDIFS="$IFS"; IFS=","
for name in $FILES; do
  IFS="$OLDIFS"
  case "$name" in */*|"") die "not a state file name: $name" ;; esac
  case "$name" in *.json) ;; *) die "not a state file name: $name" ;; esac
  low="$(printf %s "$name" | tr A-Z a-z)"
  case "$low" in relaunch.json|running.json|config.json|deck-state.json) die "$name is never imported (see the top of this script)" ;; esac
  from="$SRC/$name"
  if [ ! -f "$from" ]; then echo "skip     $name  (not in the source)"; IFS=","; continue; fi
  cp "$from" "$WORK/$name" || die "$from could not be read: nothing was copied"
  # parses as JSON; tiles.json holds a `tiles` list; with --phone-off, settings.json's phone.enabled true becomes false in
  # place (only that one value changes: the text is edited, not rewritten)
  out=$(NAME="$name" PHONE_OFF="$PHONE_OFF" perl -MJSON::PP -e "$PL_CHECK" "$WORK/$name" 2>/dev/null)
  [ "$out" = "ok" ] || die "$from: ${out:-could not be checked}: nothing was copied"
  to="$DST/$name"
  if [ -e "$to" ] && [ "$FORCE" -eq 0 ]; then die "$to exists already: the native deck has state of its own. Nothing was copied. (--force replaces it, after moving it to an import-backup folder.)"; fi
  PLAN="$PLAN$name
"
  COUNT=$((COUNT + 1))
  IFS=","
done
IFS="$OLDIFS"
if [ "$COUNT" -eq 0 ]; then echo "nothing to import"; exit 0; fi
size_of() { wc -c < "$1" | tr -d ' '; }
if [ "$DRY" -eq 1 ]; then
  printf %s "$PLAN" | while IFS= read -r name; do
    [ -n "$name" ] || continue
    if [ -e "$DST/$name" ]; then echo "would copy  $name  ($(size_of "$WORK/$name") bytes)  replacing the one there (backed up first)"; else echo "would copy  $name  ($(size_of "$WORK/$name") bytes)"; fi
  done
  exit 0
fi

# ---- write
mkdir -p "$DST" || die "$DST could not be made"
STAMP="$(date +%Y%m%d-%H%M%S)"; BACKUP="$DST/import-backup-$STAMP"
RECEIPT=""
OLDIFS="$IFS"; IFS="
"
for name in $PLAN; do
  IFS="$OLDIFS"
  [ -n "$name" ] || continue
  to="$DST/$name"; replaced=false
  if [ -e "$to" ]; then mkdir -p "$BACKUP" && mv "$to" "$BACKUP/$name" || die "$to could not be moved to $BACKUP: stopped (what was copied so far stays)"; replaced=true; fi
  cp "$WORK/$name" "$to.importing" && mv "$to.importing" "$to" || die "$to could not be written: stopped (what was copied so far stays)"
  bytes="$(size_of "$to")"
  sum=$( (shasum -a 256 "$to" 2>/dev/null || sha256sum "$to" 2>/dev/null) | cut -c1-64)
  RECEIPT="$RECEIPT$name	$bytes	$sum	$replaced
"
  if [ "$replaced" = true ]; then echo "copied   $name  ($bytes bytes)  (the one there before: $BACKUP)"; else echo "copied   $name  ($bytes bytes)"; fi
  IFS="
"
done
IFS="$OLDIFS"
# the receipt, as the Windows script writes it
printf %s "$RECEIPT" | FROM="$SRC" PHONE_OFF="$PHONE_OFF" AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)" perl -MJSON::PP -e "$PL_RECEIPT" > "$DST/imported-from-electron.json" || echo "import: the receipt could not be written (the files are copied)" >&2
echo "done: $COUNT file(s) into $DST. The source was only read."
