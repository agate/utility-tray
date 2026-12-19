#!/bin/sh
# Runs plugins/processes: the menu script's output, and quit.sh against real throwaway processes.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
P="$HERE/plugins/processes"
fail() { echo "FAIL: $*"; exit 1; }
if [ ! -x "$P/menu.sh" ] || [ ! -x "$P/quit.sh" ]; then fail "no executable menu.sh / quit.sh in $P"; fi

# A busy process to find in the list.
sh -c 'while :; do :; done' &
busy=$!
trap 'kill -KILL "$busy" 2>/dev/null' EXIT
sleep 1.5

out=$(cd "$P" && ./menu.sh) || fail "menu.sh exit $?"
echo "$out" | grep -q '^TOP CPU | disabled=true$' || fail "no TOP CPU header: $out"
echo "$out" | grep -q '^TOP MEMORY | disabled=true$' || fail "no TOP MEMORY header"
echo "$out" | grep -q '^---$' || fail "no separator"
echo "$out" | grep -q "run=\"./quit.sh $busy '" || fail "the busy process ($busy) is not listed: $out"
# Every process line: a title, then run, confirm and refresh.
bad=$(echo "$out" | grep 'quit.sh' | grep -Ecv '^[^|"]+ \| run="\./quit\.sh [0-9]+ .[A-Za-z]{3} [A-Za-z]{3} [0-9]{1,2} [0-9:]{8} [0-9]{4}." confirm="[^"]+" refresh=true tooltip="[^"]*"$')
[ "$bad" -eq 0 ] || fail "$bad malformed process lines: $out"
n=$(echo "$out" | grep -c 'quit.sh')
if [ "$n" -lt 2 ] || [ "$n" -gt 20 ]; then fail "expected 2..20 process lines, got $n"; fi

# The process number may have gone to another program since the menu was drawn: quit.sh gets the start
# time the menu saw and refuses when it no longer matches.
(cd "$P" && ./quit.sh "$busy" 'Mon Jan 1 00:00:00 2001' >/dev/null 2>&1) && fail "quit a process whose start time does not match"
kill -0 "$busy" 2>/dev/null || fail "a refused quit still stopped the process"
# The line the menu printed quits it.
cmd=$(echo "$out" | grep "quit.sh $busy '" | head -n 1 | sed 's/.* run="\([^"]*\)".*/\1/')
(cd "$P" && sh -c "$cmd") | grep -q '^UTILITY_TRAY_STATUS: quit ' || fail "the menu's own command did not quit the process: $cmd"
kill -0 "$busy" 2>/dev/null && fail "the process is still running after the menu's command"
sh -c 'while :; do sleep 1; done' &
busy=$!
sleep 0.3

# quit.sh: a polite stop is enough for a normal process.
(cd "$P" && ./quit.sh "$busy") | grep -q '^UTILITY_TRAY_STATUS: quit ' || fail "quit.sh did not report quitting"
kill -0 "$busy" 2>/dev/null && fail "the process is still running after quit.sh"

# A process that ignores the polite stop is force-quit after the grace time.
sh -c 'trap "" TERM; while :; do sleep 1; done' &
stubborn=$!
sleep 0.3
start=$(date +%s)
(cd "$P" && PROCESSES_GRACE=1 ./quit.sh "$stubborn") | grep -q '^UTILITY_TRAY_STATUS: force-quit ' || { kill -KILL "$stubborn"; fail "no force-quit"; }
kill -0 "$stubborn" 2>/dev/null && { kill -KILL "$stubborn"; fail "stubborn process survived"; }
[ $(( $(date +%s) - start )) -le 4 ] || fail "force-quit took too long"

# Bad input is refused.
(cd "$P" && ./quit.sh "1; rm -rf /" >/dev/null 2>&1) && fail "accepted a non-numeric pid"
(cd "$P" && ./quit.sh 1 >/dev/null 2>&1) && fail "accepted pid 1 (not ours)"
(cd "$P" && ./quit.sh 999999 >/dev/null 2>&1) && fail "accepted a pid that does not exist"

echo PASS
