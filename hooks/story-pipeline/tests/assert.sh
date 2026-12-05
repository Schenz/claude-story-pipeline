#!/usr/bin/env bash
# Tiny shared test helpers for the story-pipeline hook tests. Source this, call ok/eq, end with `summary`.
# Tests never read your real config.sh: SP_CONFIG points at /dev/null unless a test writes its own (mkcfg).
PASS=0; FAIL=0
export SP_CONFIG=/dev/null
ok() { local d=$1; shift; if "$@"; then PASS=$((PASS+1)); echo "  ok   $d"; else FAIL=$((FAIL+1)); echo "  FAIL $d"; fi; }
eq() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1 (expected '$2', got '$3')"; fi; }
summary() { echo "$PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]; }
# mkcfg <file> [lines...]: a config that matches origins containing example/app, plus extra lines.
mkcfg() { local f=$1; shift; printf '%s\n' "SP_REPO_PATTERN='example/app'" "$@" >"$f"; }
