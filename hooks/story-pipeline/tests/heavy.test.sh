#!/usr/bin/env bash
# Tests for heavy.sh with real concurrency; each test uses a private SP_STATE. Ordering is judged from start/end
# marks the children write to files (monotonic centiseconds from /proc/uptime: the wall clock jumps under WSL),
# never from total wall-clock bounds, so load can't flake them.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
H="$here/../heavy.sh"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
fresh() { export SP_STATE; SP_STATE=$(mktemp -d); dirs+=("$SP_STATE"); }
# job NAME SECS: child that records NAME.start / NAME.end in $SP_STATE
mono() { local u _; read -r u _ </proc/uptime; echo "${u/./}"; }
job() { mono >"$SP_STATE/$1.start"; sleep "$2"; mono >"$SP_STATE/$1.end"; }
t() { cat "$SP_STATE/$1"; }
started() { [ -s "$SP_STATE/$1.start" ]; }
await() { for _ in $(seq 100); do "$@" && return 0; sleep 0.1; done; return 1; }
lt() { [ "$1" -lt "$2" ]; }
ge() { [ "$1" -ge "$2" ]; }

fresh; "$H" sh -c 'exit 3'; eq "heavy passes exit status" 3 $?


fresh
"$H" bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job a 2" & 
"$H" bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job b 2" &
await started a; await started b
"$H" bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job c 0"
wait
first_end=$(t a.end); [ "$(t b.end)" -lt "$first_end" ] && first_end=$(t b.end)
ok "third starts only after one finishes" ge "$(t c.start)" "$first_end"
ok "two run concurrently (each started before the other ended)" lt "$(t a.start)" "$(t b.end)"
ok "two run concurrently (b)" lt "$(t b.start)" "$(t a.end)"

fresh
"$H" --both bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job x 3" &
await started x
err=$(SP_HEAVY_WAIT=1 "$H" true 2>&1 >/dev/null); rc=$?
kill %1 2>/dev/null; wait 2>/dev/null
eq "--both excludes others: status 75" 75 "$rc"
ok "--both excludes others: stderr says waited" grep -q 'waited' <<<"$err"

fresh
"$H" bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job x 6" & # long enough that a loaded machine can't
"$H" bash -c "$(declare -f mono job); SP_STATE=$SP_STATE job y 6" & # free a slot inside the 1 s wait below
await started x; await started y
SP_HEAVY_WAIT=1 "$H" true 2>/dev/null; eq "timeout returns 75" 75 $?
kill %1 %2 2>/dev/null; wait 2>/dev/null

fresh; mkdir "$SP_STATE/heavy.0.lock"
err=$(SP_HEAVY_WAIT=1 "$H" true 2>&1); rc=$?
eq "unopenable lock: status 75" 75 "$rc"
ok "unopenable lock: message" grep -q 'cannot open lock' <<<"$err"

# A daemon the command leaves behind (a compiler server) must not keep the slot.
fresh
"$H" sh -c "sleep 30 & echo \$! >'$SP_STATE/daemon.pid'"; eq "command with a leftover daemon: exit 0" 0 $?
SP_HEAVY_WAIT=1 "$H" --both true 2>/dev/null; eq "leftover daemon holds no slot" 0 $?
kill "$(cat "$SP_STATE/daemon.pid")" 2>/dev/null
"$H" sh -c 'read -r x; [ -z "$x" ]' <<<"from stdin"; eq "command gets no stdin" 0 $?

summary
