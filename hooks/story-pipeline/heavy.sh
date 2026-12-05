#!/usr/bin/env bash
# Usage: heavy.sh [--both] <cmd> [args...]
# Memory lock for heavy checks (typecheck, test runs): on a big repo each can take several GB, so at most
# SP_HEAVY_SLOTS (config, default 2) run at once, across every session and agent. It holds one of
# $SP_STATE/heavy.<i>.lock (--both: all of them, taken in order so two --both callers can't deadlock) for the
# command's lifetime, via flock on fds this shell holds (closed in the command itself), so the kernel frees the slot
# however this shell ends. Exits with the command's status.
# Waits up to SP_HEAVY_WAIT seconds (default 540), then exits 75 (EX_TEMPFAIL) so the caller can retry or report.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
sp_use "$PWD" || true # per-repo SP_HEAVY_SLOTS, if the config branches on the repo

both=0
[ "${1:-}" = --both ] && { both=1; shift; }
[ $# -gt 0 ] || { echo "usage: heavy.sh [--both] <cmd> [args...]" >&2; exit 64; }

slots=${SP_HEAVY_SLOTS:-2}
wait_s=${SP_HEAVY_WAIT:-540}
deadline=$((SECONDS + wait_s))
cannot_open() { echo "sp-heavy: cannot open lock $1" >&2; exit 75; }
timeout_exit() { echo "sp-heavy: waited ${wait_s}s for a check slot" >&2; exit 75; }

fds=()
if [ "$both" = 1 ]; then
	for ((i = 0; i < slots; i++)); do
		{ exec {fd}>"$SP_STATE/heavy.$i.lock"; } 2>/dev/null || cannot_open "$SP_STATE/heavy.$i.lock"
		fds+=("$fd")
		until flock -n "$fd"; do
			[ $SECONDS -ge $deadline ] && timeout_exit
			sleep 0.5
		done
	done
else
	for ((i = 0; i < slots; i++)); do { exec {fds[i]}>"$SP_STATE/heavy.$i.lock"; } 2>/dev/null || cannot_open "$SP_STATE/heavy.$i.lock"; done
	while :; do
		for ((i = 0; i < slots; i++)); do flock -n "${fds[i]}" && break 2; done
		[ $SECONDS -ge $deadline ] && timeout_exit
		sleep 0.5
	done
fi
# Run the command as a child with the lock fds closed. If it inherited them, a daemon it leaves behind (a compiler
# server like VBCSCompiler, a Gradle daemon) would hold the slot long after the command ended. This shell keeps the
# locks and exits with the command's status; a signal to it is passed on to the command.
(
	for fd in "${fds[@]}"; do eval "exec $fd>&-"; done
	exec "$@"
) &
child=$!
trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP
rc=0
wait "$child" || rc=$?
while kill -0 "$child" 2>/dev/null; do rc=0; wait "$child" || rc=$?; done # woken by a trapped signal: wait again
exit "$rc"
