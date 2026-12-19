#!/bin/sh
# Config Sync: copy each line of the list one way with rsync.
#   sync.sh [--dry-run | --check | --edit]
# Exit 0: every line copied. 1: at least one line failed. 2: another run holds the lock. 3: no list yet.
# --check copies nothing, takes no lock and writes no log: it prints "line N: problem" per bad line (exit 1 if any).
# --edit opens the list in your text editor; the first time it makes the list from sync.conf.example.
# A run prints its result for the Utility Tray menu ("UTILITY_TRAY_STATUS: 4 of 5 OK") and each failure on stderr.
# The list, the log and the lock live in the plugin's data folder (UTILITY_TRAY_DATA_DIR).
# Settings (for checks): CONFIG_SYNC_CONF (the list), CONFIG_SYNC_LOG, CONFIG_SYNC_LOCK, CONFIG_SYNC_RSYNC, CONFIG_SYNC_OPEN.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
DATA=${UTILITY_TRAY_DATA_DIR:-"$HOME/Library/Application Support/UtilityTray/data/config-sync"}
CONF=${CONFIG_SYNC_CONF:-"$DATA/sync.conf"}
LOG=${CONFIG_SYNC_LOG:-"$DATA/sync.log"}
LOCK=${CONFIG_SYNC_LOCK:-"$DATA/lock"}
RSYNC=${CONFIG_SYNC_RSYNC:-/usr/bin/rsync}
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"
STALE_MINUTES=360

if [ "${1:-}" = "--edit" ]; then
  if [ ! -f "$CONF" ]; then mkdir -p "$(dirname "$CONF")" && cp "$HERE/sync.conf.example" "$CONF" || exit 1; fi
  if [ -n "${CONFIG_SYNC_OPEN:-}" ]; then exec "$CONFIG_SYNC_OPEN" "$CONF"; fi
  exec /usr/bin/open -t "$CONF"
fi

DRY=0
CHECK=0
[ "${1:-}" = "--dry-run" ] && DRY=1
[ "${1:-}" = "--check" ] && CHECK=1

log() { mkdir -p "$(dirname "$LOG")"; printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG"; }
# A bad line: --check prints "line N: SHORT"; a run logs "FAIL LONG". Either way the result becomes 1.
bad() { if [ $CHECK = 1 ]; then printf 'line %s: %s\n' "$n" "$1"; else log "FAIL $2"; echo "FAIL $2" >&2; fi; failed=1; }
locked() { log "another run holds the lock $LOCK"; echo "UTILITY_TRAY_STATUS: another sync is running"; exit 2; }

if [ ! -f "$CONF" ]; then
  if [ $CHECK = 1 ]; then echo "no list at $CONF: click Edit sync list"; exit 1; fi
  echo "UTILITY_TRAY_STATUS: no list yet, click Edit sync list"
  exit 3
fi

if [ $CHECK = 0 ]; then
# One run at a time. A lock older than STALE_MINUTES is left from a crash.
if ! { mkdir -p "$(dirname "$LOCK")" && mkdir "$LOCK"; } 2>/dev/null; then
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +$STALE_MINUTES 2>/dev/null)" ]; then
    rm -rf "$LOCK"
    log "removed stale lock $LOCK"
    mkdir "$LOCK" 2>/dev/null || locked
  else
    locked
  fi
fi
trap 'rm -rf "$LOCK"' EXIT INT TERM
fi

# A remote path has "host:" before its first "/" (myserver:~/.zsh/). Its "~" is the server's, so it stays as written.
is_remote() {
  case "$1" in
    /*|~*|./*|../*) return 1 ;;
    *:*) head=${1%%:*}; case "$head" in */*) return 1 ;; *) return 0 ;; esac ;;
    *) return 1 ;;
  esac
}
expand() { # a local path's leading ~ becomes $HOME
  if is_remote "$1"; then printf '%s' "$1"; return; fi
  # shellcheck disable=SC2088  # the list's own "~/" text, matched as written
  case "$1" in
    "~") printf '%s' "$HOME" ;;
    "~/"*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

[ $CHECK = 0 ] && log "start$( [ $DRY = 1 ] && printf ' (dry run)') list=$CONF"
failed=0
n=0
total=0   # lines that ask for a copy
ok=0      # ... and were copied
CR=$(printf '\r')
# Read the whole list now: an editor that saves in place during the run must not change it under the loop.
LIST=$(cat "$CONF")
while IFS= read -r raw || [ -n "$raw" ]; do
  n=$((n + 1))
  raw=${raw%"$CR"}   # Windows line endings
  line=${raw%%#*}
  # read without -r: "\ " keeps a space inside a path.
  # shellcheck disable=SC2162
  read src dst rest <<EOF
$line
EOF
  [ -z "${src:-}" ] && continue
  total=$((total + 1))
  if [ -z "${dst:-}" ]; then bad "no destination" "line $n: no destination: $raw"; continue; fi
  src=$(expand "$src"); dst=$(expand "$dst")

  set -- -a
  [ $DRY = 1 ] && set -- "$@" -n -v   # -v: the log lists what would be copied
  if is_remote "$src" || is_remote "$dst"; then set -- "$@" -e "$SSH"; fi
  set -f
  del=0
  for opt in ${rest:-}; do
    case "$opt" in
      delete) set -- "$@" --delete; del=1 ;;
      exclude=*) set -- "$@" "--exclude=${opt#exclude=}" ;;
      *) bad "unknown option $opt" "line $n: unknown option $opt"; set +f; continue 2 ;;
    esac
  done
  set +f

  if [ ! -e "$src" ] && ! is_remote "$src"; then bad "source not found" "$src -> $dst (source not found)"; continue; fi
  # A local folder copies what is inside it into the destination folder, slash or not (no dst/name/ nesting).
  # With delete, a folder without "/" may have been written for the old rule (copy into dst/name/): mirroring
  # its contents onto dst would delete dst's other files, so it must be written with "/".
  if [ -d "$src" ] && ! is_remote "$src"; then
    case "$src" in
      */) ;;
      *) if [ $del = 1 ]; then bad "folder without / and delete: write the source as $src/" "$src -> $dst (folder without / and delete: write the source as $src/)"; continue; fi ;;
    esac
    src="${src%/}/"; dst="${dst%/}/"
  fi
  if ! is_remote "$dst"; then
    # Make missing parents only below a folder that already exists, never right under $HOME or /:
    # a missing ~/Dropbox link must fail, not become a plain folder that never syncs.
    p=$(dirname "${dst%/}"); while [ ! -d "$p" ]; do p=$(dirname "$p"); done
    want=$(dirname "${dst%/}")
    if [ "$p" != "$want" ]; then
      case "$p" in "$HOME"|/) bad "no parent under $p: create it first" "$src -> $dst (no parent under $p: create it first)"; continue ;; esac
      [ $DRY = 0 ] && [ $CHECK = 0 ] && mkdir -p "$want"
    fi
  fi

  [ $CHECK = 1 ] && continue
  log "run $RSYNC $* $src $dst"
  if "$RSYNC" "$@" "$src" "$dst" >>"$LOG" 2>&1; then
    log "OK $src -> $dst"
    ok=$((ok + 1))
  else
    rc=$?
    log "FAIL $src -> $dst (rsync exit $rc)"
    echo "FAIL $src -> $dst (rsync exit $rc, details in $LOG)" >&2
    failed=1
  fi
done <<EOF
$LIST
EOF
if [ $CHECK = 0 ]; then
  log "end$( [ $failed = 1 ] && printf ' with failures')"
  echo "UTILITY_TRAY_STATUS: $ok of $total OK$( [ $DRY = 1 ] && printf ' (dry run)')"
fi
exit $failed
