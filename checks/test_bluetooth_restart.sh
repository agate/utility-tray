#!/bin/sh
# Runs plugins/bluetooth-restart/restart.sh against a fake blueutil.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HERE/plugins/bluetooth-restart/restart.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

[ -x "$SCRIPT" ] || fail "no executable $SCRIPT"

# A fake blueutil: logs its arguments, keeps the power state in a file; FAKE_STUCK_OFF=1 ignores "-p 1".
mkdir -p "$TMP/bin"
cat >"$TMP/bin/blueutil" <<'FAKE'
#!/bin/sh
echo "$*" >>"$CALLS"
if [ "$#" -eq 1 ] && [ "$1" = "-p" ]; then cat "$STATE"; exit 0; fi
if [ "$1" = "-p" ]; then
    if [ "$2" = "1" ] && [ "${FAKE_STUCK_OFF:-0}" = "1" ]; then exit 0; fi
    echo "$2" >"$STATE"
fi
FAKE
chmod +x "$TMP/bin/blueutil"
export PATH="$TMP/bin:$PATH" CALLS="$TMP/calls" STATE="$TMP/state"

# Case 1: off, on, check.
echo 1 >"$STATE"; : >"$CALLS"
out=$("$SCRIPT"); code=$?
[ "$code" -eq 0 ] || fail "case 1 exit $code"
[ "$(cat "$CALLS")" = "$(printf -- '-p 0\n-p 1\n-p')" ] || fail "case 1 calls: $(cat "$CALLS")"
echo "$out" | grep -qx "UTILITY_TRAY_STATUS: Bluetooth is on" || fail "case 1 output: $out"

# Case 2: killed while Bluetooth is off: it turns it back on and exits 143.
echo 1 >"$STATE"; : >"$CALLS"
"$SCRIPT" >/dev/null &
pid=$!
sleep 0.3
kill -TERM "$pid"
i=0
while kill -0 "$pid" 2>/dev/null; do
    i=$((i + 1)); [ "$i" -le 30 ] || fail "case 2 still running after 3 s"; sleep 0.1
done
wait "$pid"; code=$?
[ "$code" -eq 143 ] || fail "case 2 exit $code"
# The trap's power-on runs detached: give it a moment.
i=0
until [ "$(tail -n 1 "$CALLS")" = "-p 1" ] && [ "$(cat "$STATE")" = "1" ]; do
    i=$((i + 1)); [ "$i" -le 30 ] || fail "case 2 left Bluetooth off (last call: $(tail -n 1 "$CALLS"))"; sleep 0.1
done

# Case 3: Bluetooth stays off: non-zero exit and says so.
echo 1 >"$STATE"; : >"$CALLS"
out=$(FAKE_STUCK_OFF=1 "$SCRIPT"); code=$?
[ "$code" -ne 0 ] || fail "case 3 exit 0"
echo "$out" | grep -qx "UTILITY_TRAY_STATUS: Bluetooth is off" || fail "case 3 output: $out"

# Case 4: stopped like the runner stops a timed-out run (TERM to the whole group, KILL 5 s later),
# while the power-on itself is slow: Bluetooth must still end up on.
cat >"$TMP/bin/blueutil" <<'FAKE'
#!/bin/sh
echo "$*" >>"$CALLS"
if [ "$#" -eq 1 ] && [ "$1" = "-p" ]; then cat "$STATE"; exit 0; fi
if [ "$2" = "0" ]; then echo 0 >"$STATE"; sleep 30; fi
if [ "$2" = "1" ]; then sleep 3; echo 1 >"$STATE"; fi
FAKE
echo 1 >"$STATE"; : >"$CALLS"
/usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV' "$SCRIPT" >/dev/null 2>&1 &
pid=$!
sleep 0.5
kill -TERM -- "-$pid"
sleep 1
kill -KILL -- "-$pid" 2>/dev/null
i=0
until [ "$(cat "$STATE")" = "1" ]; do
    i=$((i + 1)); [ "$i" -le 60 ] || fail "case 4 left Bluetooth off after the group was killed"; sleep 0.1
done

echo PASS
