#!/bin/sh
# Runs plugins/config-sync/sync.sh against temp folders. It never touches your real list or folders.
# Each test makes its own temp tree and points sync.sh at it with CONFIG_SYNC_CONF, _LOG and _LOCK.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
SYNC="$HERE/plugins/config-sync/sync.sh"
FAILS=0
unset UTILITY_TRAY_DATA_DIR
setup() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/config-sync-test.XXXXXX")
  export CONFIG_SYNC_CONF="$T/sync.conf" CONFIG_SYNC_LOG="$T/log" CONFIG_SYNC_LOCK="$T/lock"
  mkdir -p "$T/src"
}
# One run with its own setting: run_with NAME=value [args]. A plain "NAME=value run" can leak into later tests.
run_with() { v=$1; shift; env "$v" sh "$SYNC" "$@" >"$T/out" 2>&1; echo $? >"$T/rc"; }
run() { sh "$SYNC" "$@" >"$T/out" 2>&1; echo $? >"$T/rc"; }
check() { # name, then a condition run by sh -c
  name=$1; shift
  if sh -c "$*"; then echo "PASS $name"; else echo "FAIL $name"; FAILS=$((FAILS + 1)); echo "--- log:"; cat "${CONFIG_SYNC_LOG:-$T/data/sync.log}" 2>/dev/null; echo "--- out:"; cat "$T/out" 2>/dev/null; fi
  rm -rf "$T"
}

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run
check copies_a_folder "[ -f '$T/dst/a.txt' ] && [ \"\$(cat '$T/rc')\" = 0 ]"

setup; echo hi >"$T/f"; echo "$T/f $T/out-dir/g" >"$CONFIG_SYNC_CONF"; run
check copies_a_file "[ \"\$(cat '$T/out-dir/g')\" = hi ]"

setup; echo hi >"$T/src/a.txt"; mkdir -p "$T/dst"; echo old >"$T/dst/old.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run
check keeps_extra_files_without_delete "[ -f '$T/dst/old.txt' ] && [ -f '$T/dst/a.txt' ]"

setup; echo hi >"$T/src/a.txt"; mkdir -p "$T/dst"; echo old >"$T/dst/old.txt"; echo "$T/src/ $T/dst/ delete" >"$CONFIG_SYNC_CONF"; run
check delete_removes_extra_files "[ ! -e '$T/dst/old.txt' ] && [ -f '$T/dst/a.txt' ]"

setup; mkdir -p "$T/src/agent"; echo s >"$T/src/agent/s.x"; echo k >"$T/src/key"; echo "$T/src/ $T/dst/ exclude=agent/s.*" >"$CONFIG_SYNC_CONF"; run
check exclude_skips_pattern "[ -f '$T/dst/key' ] && [ ! -e '$T/dst/agent/s.x' ]"

setup; mkdir -p "$T/a b"; echo hi >"$T/a b/x"; printf '%s\n' "$(printf '%s' "$T/a b/" | sed 's/ /\\ /g') $T/dst/" >"$CONFIG_SYNC_CONF"; run
check path_with_spaces "[ -f '$T/dst/x' ]"

setup; echo hi >"$T/src/a.txt"; printf '%s\n' "$T/nope/ $T/d1/" "$T/src/ $T/d2/" >"$CONFIG_SYNC_CONF"; run
check missing_source_fails_but_others_run "[ -f '$T/d2/a.txt' ] && [ \"\$(cat '$T/rc')\" = 1 ] && grep -q 'FAIL' '$CONFIG_SYNC_LOG' && grep -q '$T/nope/' '$CONFIG_SYNC_LOG'"

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/deep/er/dst/" >"$CONFIG_SYNC_CONF"; run
check creates_missing_parent "[ -f '$T/deep/er/dst/a.txt' ]"

setup
# shellcheck disable=SC2088  # the list keeps "~" as written
{ mkdir -p "$T/h/.zsh"; echo '~/.zsh/ myserver:~/.zsh/' >"$CONFIG_SYNC_CONF"; }; run_with HOME="$T/h" --dry-run
check remote_tilde_not_expanded "grep -q 'myserver:~/.zsh/' '$CONFIG_SYNC_LOG' && grep -q 'ssh -o BatchMode=yes -o ConnectTimeout=10' '$CONFIG_SYNC_LOG' && grep -q '$T/h/.zsh/' '$CONFIG_SYNC_LOG'"

setup; mkdir "$CONFIG_SYNC_LOCK"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run
check second_run_exits_2 "[ \"\$(cat '$T/rc')\" = 2 ] && grep -q 'another run holds the lock' '$CONFIG_SYNC_LOG' && [ -d '$CONFIG_SYNC_LOCK' ]"

setup; mkdir "$CONFIG_SYNC_LOCK"; touch -t "$(/bin/date -v-7H +%Y%m%d%H%M)" "$CONFIG_SYNC_LOCK"; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run
check stale_lock_removed "[ \"\$(cat '$T/rc')\" = 0 ] && grep -q 'removed stale lock' '$CONFIG_SYNC_LOG' && [ -f '$T/dst/a.txt' ]"

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run --dry-run
check dry_run_copies_nothing "[ ! -e '$T/dst/a.txt' ] && [ \"\$(cat '$T/rc')\" = 0 ]"

setup; printf '%s\n' "# a comment" "" "   " >"$CONFIG_SYNC_CONF"; run
check comments_and_blank_lines_ignored "[ \"\$(cat '$T/rc')\" = 0 ] && ! grep -q FAIL '$CONFIG_SYNC_LOG'"

setup; mkdir -p "$T/h"; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/h/Dropbox/Backup/zsh/" >"$CONFIG_SYNC_CONF"; run_with HOME="$T/h"
check refuses_new_folder_right_under_home "[ ! -e '$T/h/Dropbox' ] && [ \"\$(cat '$T/rc')\" = 1 ] && grep -q 'no parent' '$CONFIG_SYNC_LOG'"

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run --dry-run
check dry_run_lists_files "grep -q 'a.txt' '$CONFIG_SYNC_LOG' && [ ! -e '$T/dst/a.txt' ]"

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run --check
check check_ok "[ \"\$(cat '$T/rc')\" = 0 ] && [ ! -s '$T/out' ] && [ ! -e '$CONFIG_SYNC_LOG' ] && [ ! -e '$T/dst' ]"

setup; echo hi >"$T/src/a.txt"; printf '%s\n' "$T/src/ $T/d1/" "$T/src/ $T/d2/ delte" "$T/nope/ $T/d3/" "$T/src/" >"$CONFIG_SYNC_CONF"; run --check
check check_reports_problems "[ \"\$(cat '$T/rc')\" = 1 ] && grep -qx 'line 2: unknown option delte' '$T/out' && grep -qx 'line 3: source not found' '$T/out' && grep -qx 'line 4: no destination' '$T/out' && [ \$(wc -l <'$T/out') -eq 3 ] && [ ! -e '$T/d1' ]"

setup; mkdir "$CONFIG_SYNC_LOCK"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; run --check
check check_ignores_lock "[ \"\$(cat '$T/rc')\" = 0 ]"


setup; echo hi >"$T/src/a.txt"; echo "$T/src $T/dst" >"$CONFIG_SYNC_CONF"; run
check folder_without_slash_copies_contents "[ -f '$T/dst/a.txt' ] && [ ! -e '$T/dst/src' ]"

setup; echo hi >"$T/f"; echo "$T/f $T/box/" >"$CONFIG_SYNC_CONF"; run
check file_into_folder "[ \"\$(cat '$T/box/f')\" = hi ]"

setup; mkdir -p "$T/notes" "$T/backup/other"; echo n >"$T/notes/n.txt"; echo k >"$T/backup/other/keep.txt"; echo "$T/notes $T/backup delete" >"$CONFIG_SYNC_CONF"; run --check; cp "$T/out" "$T/check.out"; run
check folder_no_slash_with_delete_refused "grep -qx 'line 1: folder without / and delete: write the source as $T/notes/' '$T/check.out' && [ \"\$(cat '$T/rc')\" = 1 ] && [ -f '$T/backup/other/keep.txt' ]"

setup; for i in 1 2 3; do mkdir -p "$T/s$i"; echo $i >"$T/s$i/f"; done; printf '%s\n' "$T/s1/ $T/d1/" "$T/s2/ $T/d2/" "$T/s3/ $T/d3/" >"$CONFIG_SYNC_CONF"
cat >"$T/fake-rsync" <<'SH'
#!/bin/sh
# Rewrites the list in place (same file) the first time, like an editor saving during a run.
[ -e "$CONFIG_SYNC_CONF.done" ] || { printf '# a much longer comment line that moves every offset\n/x\n' >"$CONFIG_SYNC_CONF"; touch "$CONFIG_SYNC_CONF.done"; }
exit 0
SH
chmod +x "$T/fake-rsync"; run_with CONFIG_SYNC_RSYNC="$T/fake-rsync"
check list_rewritten_during_run "[ \$(grep -c ' OK ' '$CONFIG_SYNC_LOG') -eq 3 ] && ! grep -q 'no destination' '$CONFIG_SYNC_LOG' && [ \"\$(cat '$T/rc')\" = 0 ]"

setup; mkdir -p "$T/src/x"; echo a >"$T/src/a.txt"; printf '%s %s exclude=a.txt\r\n' "$T/src/" "$T/dst/" >"$CONFIG_SYNC_CONF"; run --check; cp "$T/out" "$T/check.out"; run
check crlf_line_endings "[ ! -s '$T/check.out' ] && [ -d '$T/dst/x' ] && [ ! -e '$T/dst/a.txt' ] && [ \"\$(ls '$T/dst' | wc -l)\" -eq 1 ]"

# The one-line result the Utility Tray menu shows, and failure reasons on stderr for its notification.
setup; echo hi >"$T/src/a.txt"; printf '%s\n' "$T/src/ $T/d1/" "$T/src/ $T/d2/" >"$CONFIG_SYNC_CONF"; sh "$SYNC" >"$T/stdout" 2>"$T/stderr"; echo $? >"$T/rc"
check status_line_all_ok "grep -qx 'UTILITY_TRAY_STATUS: 2 of 2 OK' '$T/stdout' && [ ! -s '$T/stderr' ] && [ \"\$(cat '$T/rc')\" = 0 ]"

setup; echo hi >"$T/src/a.txt"; printf '%s\n' "$T/nope/ $T/d1/" "$T/src/ $T/d2/" >"$CONFIG_SYNC_CONF"; sh "$SYNC" >"$T/stdout" 2>"$T/stderr"; echo $? >"$T/rc"
check status_line_counts_failures "grep -qx 'UTILITY_TRAY_STATUS: 1 of 2 OK' '$T/stdout' && grep -q 'source not found' '$T/stderr' && [ \"\$(cat '$T/rc')\" = 1 ]"

setup; mkdir "$CONFIG_SYNC_LOCK"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; sh "$SYNC" >"$T/stdout" 2>"$T/stderr"; echo $? >"$T/rc"
check status_line_when_locked "grep -qx 'UTILITY_TRAY_STATUS: another sync is running' '$T/stdout' && [ \"\$(cat '$T/rc')\" = 2 ]"

setup; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$CONFIG_SYNC_CONF"; sh "$SYNC" --check >"$T/stdout" 2>"$T/stderr"; echo $? >"$T/rc"
check check_prints_no_status_line "[ ! -s '$T/stdout' ] && [ \"\$(cat '$T/rc')\" = 0 ]"


# Inside Utility Tray: the list, the log and the lock live in the plugin's data folder.
datadir() { setup; unset CONFIG_SYNC_CONF CONFIG_SYNC_LOCK; export UTILITY_TRAY_DATA_DIR="$T/data"; CONFIG_SYNC_LOG=; }

datadir; mkdir -p "$T/data"; echo hi >"$T/src/a.txt"; echo "$T/src/ $T/dst/" >"$T/data/sync.conf"; run
check list_and_log_in_data_dir "[ -f '$T/dst/a.txt' ] && grep -q ' OK ' '$T/data/sync.log' && [ ! -e '$T/data/lock' ]"

datadir; run
check no_list_yet_is_skipped "[ \"\$(cat '$T/rc')\" = 3 ] && grep -q '^UTILITY_TRAY_STATUS: no list yet' '$T/out'"

datadir; run --check
check check_without_list_fails "[ \"\$(cat '$T/rc')\" = 1 ] && grep -q 'no list' '$T/out'"

# --edit makes the list from sync.conf.example the first time, then opens it. The opener here is a fake.
datadir; printf '#!/bin/sh\necho "$@" >"%s/opened"\n' "$T" >"$T/fake-open"; chmod +x "$T/fake-open"; run_with CONFIG_SYNC_OPEN="$T/fake-open" --edit
check edit_creates_the_list "[ \"\$(cat '$T/rc')\" = 0 ] && cmp -s '$T/data/sync.conf' '$HERE/plugins/config-sync/sync.conf.example' && grep -q '$T/data/sync.conf' '$T/opened'"

datadir; mkdir -p "$T/data"; echo "# mine" >"$T/data/sync.conf"; printf '#!/bin/sh\n:\n' >"$T/fake-open"; chmod +x "$T/fake-open"; run_with CONFIG_SYNC_OPEN="$T/fake-open" --edit
check edit_keeps_an_existing_list "[ \"\$(cat '$T/data/sync.conf')\" = '# mine' ]"

# The example list copies nothing until the user edits it.
datadir; mkdir -p "$T/data"; cp "$HERE/plugins/config-sync/sync.conf.example" "$T/data/sync.conf"; run
check example_list_copies_nothing "[ \"\$(cat '$T/rc')\" = 0 ] && grep -qx 'UTILITY_TRAY_STATUS: 0 of 0 OK' '$T/out'"

if [ "$FAILS" -eq 0 ]; then echo "ALL PASS"; exit 0; else echo "$FAILS FAILED"; exit 1; fi
