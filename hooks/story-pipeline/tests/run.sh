#!/usr/bin/env bash
# Runs every tests/*.test.sh from any cwd; exits non-zero if any file fails.
dir=$(cd "$(dirname "$0")" && pwd); rc=0
for t in "$dir"/*.test.sh; do echo "== $(basename "$t")"; bash "$t" || rc=1; done
exit $rc
