# mac/tools/ci-runs/mimp-import.sh - the one-time import from the Electron deck (../import-from-electron.sh). Sourced by
# ../ci-run.sh: uses $HERE, $OUT, $PASS, $FAILN, $SUMMARY. No app is started: the script works on two scratch folders.
# What it proves: a copy with its receipt, the source untouched, a dry run that writes nothing, a destination that has
# state already (refused; --force backs it up first), a file that is not JSON (nothing copied), --phone-off (one value
# changes), a running source deck (refused; --allow-running-source), a file that is never imported, a destination inside
# the source. The Mac's /bin/bash is 3.2: no line break inside ${X%...} in double quotes, no apostrophe inside "$( ... )".

MIMP_SH="$HERE/import-from-electron.sh"
MIMP_DIR="$OUT/mimp-import"
rm -rf "$MIMP_DIR"; mkdir -p "$MIMP_DIR"

mimp_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
mimp_check() { # <what> <command...>: the command succeeds
  what="$1"; shift
  if "$@" > /dev/null 2>&1; then mimp_report 0 "mimp: $what"; else mimp_report 1 "mimp: $what"; fi
}
mimp_source() { # <folder>: an Electron deck's state as it lies on disk
  mkdir -p "$1/uploads"
  printf '%s' '{"tiles":[{"id":"t1","kind":"claude"}],"groups":[],"windows":[]}' > "$1/tiles.json"
  printf '%s' '{ "fontSize": 14, "phone": { "port": 8788, "enabled": true, "bind": "localhost" } }' > "$1/settings.json"
  printf '%s' '{"triggers":{}}' > "$1/triggers.json"
  printf '%s' '{"command":"electron"}' > "$1/relaunch.json"
}
mimp_run() { # <log name> <args...>: the script's own output and its exit code kept
  n="$1"; shift
  /bin/bash "$MIMP_SH" "$@" > "$MIMP_DIR/$n.txt" 2>&1
  echo "exit $?" >> "$MIMP_DIR/$n.txt"
}
mimp_has() { grep -q -F -- "$2" "$MIMP_DIR/$1.txt"; }

# (1) a plain import
S="$MIMP_DIR/s1"; D="$MIMP_DIR/d1/local"; mimp_source "$S"
before="$(cat "$S/tiles.json" "$S/settings.json" "$S/triggers.json")"
mimp_run one --source "$S" --destination "$D"
mimp_check "a plain import ends well" mimp_has one "exit 0"
mimp_check "tiles.json, settings.json and triggers.json are copied as they are" cmp -s "$S/tiles.json" "$D/tiles.json"
mimp_check "...settings.json too (the phone stays on without --phone-off)" cmp -s "$S/settings.json" "$D/settings.json"
mimp_check "a file the source does not have is skipped, and said" mimp_has one "skip     held-prompts.json"
mimp_check "relaunch.json and the uploads folder are not copied" test ! -e "$D/relaunch.json" -a ! -e "$D/uploads"
mimp_check "the receipt names the three files" grep -q '"file" : "triggers.json"' "$D/imported-from-electron.json"
after="$(cat "$S/tiles.json" "$S/settings.json" "$S/triggers.json")"
mimp_check "the source is as it was" test "$before" = "$after"

# (2) a dry run writes nothing
D="$MIMP_DIR/d2/local"
mimp_run dry --source "$S" --destination "$D" --dry-run
mimp_check "a dry run says what it would copy" mimp_has dry "would copy  tiles.json"
mimp_check "...and makes nothing" test ! -e "$D"

# (3) the destination has state already
D="$MIMP_DIR/d1/local"
mimp_run again --source "$S" --destination "$D"
mimp_check "a destination that has the file already: refused" mimp_has again "exists already"
mimp_check "...with exit 1" mimp_has again "exit 1"
printf '%s' '{"tiles":[],"mine":true}' > "$D/tiles.json"
mimp_run force --source "$S" --destination "$D" --force
mimp_check "--force replaces it" cmp -s "$S/tiles.json" "$D/tiles.json"
mimp_check "...after moving the one there to an import-backup folder" grep -q -r '"mine":true' "$D"/import-backup-*/tiles.json

# (4) a file that is not JSON: nothing at all is copied
S2="$MIMP_DIR/s4"; D="$MIMP_DIR/d4/local"; mimp_source "$S2"; printf '%s' '{"triggers":' > "$S2/triggers.json"
mimp_run bad --source "$S2" --destination "$D"
mimp_check "a file that does not parse: refused, by name" mimp_has bad "triggers.json: does not parse as JSON: nothing was copied"
mimp_check "...and nothing was copied (not the good files either)" test ! -e "$D/tiles.json"
printf '%s' '{"groups":[]}' > "$S2/tiles.json"; printf '%s' '{}' > "$S2/triggers.json"
mimp_run notiles --source "$S2" --destination "$D"
mimp_check "a tiles.json without a tiles list: refused" mimp_has notiles "holds no tiles list"

# (5) --phone-off: only that value changes
D="$MIMP_DIR/d5/local"
mimp_run phone --source "$S" --destination "$D" --phone-off
mimp_check "--phone-off: the copied settings say the phone is off" grep -q '"enabled": false' "$D/settings.json"
mimp_check "...everything else in them is as it was" grep -q '"port": 8788, "enabled": false, "bind": "localhost"' "$D/settings.json"
mimp_check "...and the source still says on" grep -q '"enabled": true' "$S/settings.json"

# (6) the source deck runs
S3="$MIMP_DIR/s6"; D="$MIMP_DIR/d6/local"; mimp_source "$S3"; printf '{"pid":%s,"at":1}' "$$" > "$S3/running.json"
mimp_run running --source "$S3" --destination "$D"
mimp_check "a source deck that runs: refused" mimp_has running "is running (running.json)"
mimp_check "...nothing copied" test ! -e "$D/tiles.json"
mimp_run running2 --source "$S3" --destination "$D" --allow-running-source
mimp_check "--allow-running-source copies all the same" test -f "$D/tiles.json"
mimp_check "running.json itself is never copied" test ! -e "$D/running.json"

# (7) what is never imported, and folders inside one another
mimp_run never --source "$S" --destination "$MIMP_DIR/d7/local" --files relaunch.json
mimp_check "relaunch.json named by hand: refused" mimp_has never "relaunch.json is never imported"
mimp_run inside --source "$S" --destination "$S/native"
mimp_check "a destination inside the source: refused" mimp_has inside "two separate folders"
mimp_run inside2 --source "$S" --destination "$S/../s1/native/local"
mimp_check "...also when its path goes round (a .. in it)" mimp_has inside2 "two separate folders"
mimp_run outside --source "$S/../s1" --destination "$MIMP_DIR/d9/../d9/local"
mimp_check "a path with .. in it that is another folder: copied" test -f "$MIMP_DIR/d9/local/tiles.json"
mimp_run nosrc --destination "$MIMP_DIR/d8"
mimp_check "no source named: refused, nothing is assumed" mimp_has nosrc "name the Electron deck"
