#!/bin/sh
# quit.sh PID [START]: ask one of your processes to stop (SIGTERM); force-quit it (SIGKILL) if it is still
# running after 5 seconds. START is the start time the menu saw ("Fri Dec 18 17:00:00 2026"): a process
# with that number but another start time is a different program, and is left alone.
# PROCESSES_GRACE changes the wait (for the checks).
pid=${1:-}
expected=${2:-}
grace=${PROCESSES_GRACE:-5}
case "$pid" in
    ''|*[!0-9]*) echo "not a process id: $pid" >&2; exit 64 ;;
esac
owner=$(ps -o uid= -p "$pid" 2>/dev/null | tr -d ' ')
[ -n "$owner" ] || { echo "no process $pid (it may have quit already)" >&2; exit 1; }
[ "$owner" = "$(id -u)" ] || { echo "process $pid is not yours" >&2; exit 1; }
if [ -n "$expected" ]; then
    started=$(ps -o lstart= -p "$pid" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')
    [ "$started" = "$expected" ] || { echo "process $pid is not the one in the menu any more: nothing was quit" >&2; exit 1; }
fi
name=$(ps -o comm= -p "$pid" 2>/dev/null)
name=${name##*/}

kill -TERM "$pid" 2>/dev/null
i=0
while kill -0 "$pid" 2>/dev/null && [ "$i" -lt $((grace * 10)) ]; do
    sleep 0.1
    i=$((i + 1))
done
if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null
    sleep 0.2
    if kill -0 "$pid" 2>/dev/null; then echo "could not quit $name ($pid)" >&2; exit 1; fi
    echo "UTILITY_TRAY_STATUS: force-quit $name ($pid)"
else
    echo "UTILITY_TRAY_STATUS: quit $name ($pid)"
fi
