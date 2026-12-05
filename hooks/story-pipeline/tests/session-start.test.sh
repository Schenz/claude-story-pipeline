#!/usr/bin/env bash
# Tests for session-start.sh: the session's baseline HEAD is recorded once, and a compaction or resume keeps it.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
S="$here/../session-start.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export SP_STATE="$tmp/state"; mkdir -p "$SP_STATE"
r="$tmp/app"; git init -q "$r"; git -C "$r" remote add origin git@github.com:example/app.git
git -C "$r" config user.email t@t; git -C "$r" config user.name t
git -C "$r" commit -q --allow-empty -m one; first=$(git -C "$r" rev-parse HEAD)
mkcfg "$tmp/c.sh"; export SP_CONFIG="$tmp/c.sh"
start() { jq -nc --arg d "$r" --arg s "$1" '{cwd:$d,session_id:"s1",source:$s}' | "$S"; }
head_file() { cat "$SP_STATE"/s1-*.head; }

start startup; eq "startup records HEAD" "$first" "$(head_file)"
git -C "$r" commit -q --allow-empty -m two; second=$(git -C "$r" rev-parse HEAD)
start compact; eq "compact keeps the first baseline" "$first" "$(head_file)"
start resume; eq "resume keeps it" "$first" "$(head_file)"
start clear; eq "clear records a new one" "$second" "$(head_file)"
rm -f "$SP_STATE"/s1-*.head
start compact; eq "compact with no baseline records one" "$second" "$(head_file)"
summary
