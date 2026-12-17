#!/usr/bin/env bash
# mac/kit/selftest.sh <commit> <folder> - the kit as a person gets it, run by itself on a GitHub runner: the zip is made,
# unpacked with macOS's own tool, the code downloaded, built, packaged, and driven with real keys and mouse. No mail, no
# account. Goes on after a failure; the last line counts them. Not part of the zip.
set -u
COMMIT="$1"; W="$2"; HERE="$(cd "$(dirname "$0")" && pwd)"; BAD=0
export KIT_CI=1
python3 "$HERE/make-kit.py" --commit "$COMMIT" --to someone@example.com --id selftest --out "$W/kit.zip" || exit 1
rm -rf "$W/deck-mac-test"; ditto -x -k "$W/kit.zip" "$W" && cd "$W/deck-mac-test" || exit 1
ls -la . .claude
k() { bash kit.sh "$@"; }
step() { local n="$1"; shift; echo "---- $n"; if "$@"; then echo "ok   $n"; else echo "FAIL $n"; BAD=$((BAD + 1)); fi; }
has() { grep -q -F -- "$1"; }
at() { k ui ax | grep -i -E "$1" | head -1 | sed 's/.* at \([0-9-]*\) \([0-9-]*\)$/\1 \2/'; }       # a control's centre, by name
click_named() { local p; p="$(at "$1")"; [ -n "$p" ] || { echo "no control like '$1'"; return 1; }; k ui click $p; }
copied() { [ "$(k clip get)" = "$1" ] || { echo "clipboard: $(k clip get | head -3)"; return 1; }; }

step fetch k fetch
step people k people
step build k build
step begin k begin
step app k app

# a scratch deck under real events
step scratch k scratch start
step place k ui place auto
k ui info; k ui ax | head -60
step shot-empty k shot t-empty
step new-terminal click_named "new terminal|>_"
sleep 2
step typed k ui text 'echo Hello-"Kit" #1'
step enter k ui key enter
sleep 1; step shot-typed k shot t-typed
step two-panes k ui chord opt 1 3
step clear-and-mark k ui text 'clear; echo marked-word'
k ui key enter; sleep 1; k shot t-marked >/dev/null
try_copy() { local y; for y in 60 75 90 105 120; do k clip set none >/dev/null; k ui click 400 $y 2 >/dev/null; k ui click 330 $y 2; sleep 0.4; k ui key cmd+c; sleep 0.4; k clip get | has marked && return 0; done; echo "clipboard: $(k clip get)"; return 1; }
step double-click-copies try_copy
k clip set 'echo pasted-ok' >/dev/null
step paste k ui key cmd+v
k ui key enter; sleep 1; step shot-paste k shot t-paste
step option-is-meta k ui text 'cat -v'
k ui key enter; k ui key opt+b; k ui key enter; sleep 1; k shot t-meta; k ui key ctrl+c
step scroll-fill k ui text 'seq 1 300'
k ui key enter; sleep 1; step scroll k ui scroll 600 200 5 8; sleep 1; k shot t-scrolled
step palette k ui key cmd+shift+p
sleep 1; step shot-palette k shot t-palette area; k ui key esc
step asks k asks
sleep 6; k ui place auto; step asks-open k ui click 170 52; sleep 3; step shot-asks k shot t-asks area
k scratch stop

# the app itself, first as the remote of a second scratch deck, then as this Mac's own
step serve k serve start
click_named "new terminal|>_"; sleep 1; k ui text 'echo from-the-served-deck'; k ui key enter
k real forget; step real-first-start k real start
k ui windows; k ui ax | head -30; k shot r-firstrun; k share r-firstrun
k serve copy-link
step first-run-paste k ui key cmd+v
step first-run-connect k ui key enter
sleep 8; k real start; k ui windows; step shot-remote k shot r-remote; k share r-remote
k status; step no-token k real token-check; k log 25
k real forget; k real start; step use-this-mac click_named "use this"
sleep 8; step real-again k real start; k ui place auto; step shot-app k shot r-app; k share r-app
step app-terminal click_named "new terminal|>_"; sleep 2
k ui text 'echo term=$TERM lang=$LANG; echo café; seq 1 200 | less'; k ui key enter; sleep 2; k shot r-less; k share r-less; k ui key q; sleep 1
k ui text 'clear; echo after-clear'; k ui key enter; sleep 1; step shot-after-clear k shot r-clear; k share r-clear
step second-start k real second
k log 25
step soak k soak 1
step crashes k crashes
k note A1 pass "selftest"; k note B1 fail "selftest: a made-up failure"; printf 'x\n' >> src/README.md; step fix k fix "selftest: a made-up fix"
printf 'The kit ran by itself on a runner.\n' > results/SUMMARY.md
step handback k handback
step handback-holds-the-patch has "a made-up fix" < results/handback/email.txt
if grep -q "$HOME" results/handback/email.txt; then echo "FAIL the mail names the home folder"; BAD=$((BAD + 1)); fi
sed -n 1,60p results/handback/email.txt
step finish k finish
rm -rf "$W/kit-results"; mkdir -p "$W/kit-results"; cp -R results/handback results/shots results/private-shots results/logs "$W/kit-results/"; cp results/results.tsv "$W/kit-results/"
echo "---- selftest: $BAD failed"; [ "$BAD" = 0 ]
