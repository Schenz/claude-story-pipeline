#!/usr/bin/env bash
# Tests for the transcript-marker helpers in lib.sh, against the fixtures recorded from real transcript shapes.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
export SP_STATE; SP_STATE=$(mktemp -d); tmp=$(mktemp -d); trap 'rm -rf "$SP_STATE" "$tmp"' EXIT
. "$here/../lib.sh"
F="$here/fixtures"

eq "first message wins" /home/dev/app.worktrees/spike--t1 "$(sp_marker "$F/agent-transcript.jsonl" SP_WORKTREE)"
eq "other markers" "red" "$(sp_marker "$F/agent-transcript.jsonl" SP_MODE)"
eq "comma list" "a.test.ts,b.test.ts" "$(sp_marker "$F/agent-transcript.jsonl" SP_CRITERION_TESTS)"
out=$(sp_marker "$F/agent-transcript-nomarkers.jsonl" SP_BASE); st=$?
eq "absent marker status" 1 "$st"; eq "absent marker output" "" "$out"
out=$(sp_marker "$tmp/nope.jsonl" SP_BASE); st=$?
eq "missing file status" 1 "$st"; eq "missing file output" "" "$out"
eq "content blocks" /home/dev/app.worktrees/arr--t1 "$(sp_marker "$F/agent-transcript-blocks.jsonl" SP_WORKTREE)"
eq "last occurrence" /home/dev/app.worktrees/second "$(sp_marker_last "$F/lead-transcript.jsonl" SP_STORY_WORKTREE)"
printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"a","content":"SP_STORY_WORKTREE=/x/real"}]}}' \
	'{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"b","content":"SP_STORY_WORKTREE=<story worktree>"}]}}' >"$tmp/noise.jsonl"
eq "placeholder noise skipped" /x/real "$(sp_marker_last "$tmp/noise.jsonl" SP_STORY_WORKTREE)"
out=$(sp_marker_last "$F/agent-transcript-nomarkers.jsonl" SP_STORY_WORKTREE); st=$?
eq "last absent status" 1 "$st"
printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"a","content":"SP_STORY_WORKTREE=/x/str"},{"type":"tool_result","tool_use_id":"b","content":[{"type":"text","text":"SP_STORY_WORKTREE=/x/arr"}]}]}}' >"$tmp/arr.jsonl"
eq "array-form tool_result" /x/arr "$(sp_marker_last "$tmp/arr.jsonl" SP_STORY_WORKTREE)"
printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"b","content":[{"type":"text","text":"SP_STORY_WORKTREE=/x/arr"}]},{"type":"tool_result","tool_use_id":"a","content":"SP_STORY_WORKTREE=/x/str"}]}}' >"$tmp/mixed.jsonl"
eq "mixed string+array keeps last" /x/str "$(sp_marker_last "$tmp/mixed.jsonl" SP_STORY_WORKTREE)"
cp "$F/agent-transcript.jsonl" "$tmp/trunc.jsonl"; printf '{"type":"user","message":{"role":"us' >>"$tmp/trunc.jsonl"
eq "truncated last line: sp_marker" /home/dev/app.worktrees/spike--t1 "$(sp_marker "$tmp/trunc.jsonl" SP_WORKTREE)"
cp "$F/lead-transcript.jsonl" "$tmp/ltrunc.jsonl"; printf '{"type":"user","mess' >>"$tmp/ltrunc.jsonl"
eq "truncated last line: sp_marker_last" /home/dev/app.worktrees/second "$(sp_marker_last "$tmp/ltrunc.jsonl" SP_STORY_WORKTREE)"

{ echo SP_WORKTREE=/x/big--t1; head -c 400000 /dev/zero | tr '\0' 'x' | fold -w 100; } \
	| jq -Rsc '{type:"user",message:{role:"user",content:.}}' >"$tmp/big.jsonl"
eq "marker found in a 400 KB prompt" /x/big--t1 "$(set -o pipefail; sp_marker "$tmp/big.jsonl" SP_WORKTREE)"

# --- config.local.sh and the derived clone paths ---------------------------------------------------------------
git init -q -b main "$tmp/app"; git -C "$tmp/app" commit -q --allow-empty -m init
git -C "$tmp/app" remote add origin https://github.com/example/app.git
git -C "$tmp/app" worktree add -q -b s "$tmp/app.worktrees/s"
mkcfg "$tmp/c.sh" "SP_HEAVY_SLOTS=3"
SP_CONFIG="$tmp/c.sh"
sp_use "$tmp/app.worktrees/s"
eq "no local file read under SP_CONFIG" 3 "$SP_HEAVY_SLOTS"
eq "clone derived from a linked worktree" "$tmp/app" "$SP_PRIMARY_CLONE"
eq "worktrees root derived" "$tmp/app.worktrees" "$SP_WORKTREES_ROOT"
echo 'SP_HEAVY_SLOTS=5; SP_PRIMARY_CLONE=/elsewhere' >"$tmp/l.sh"
SP_CONFIG_LOCAL="$tmp/l.sh" sp_use "$tmp/app"
eq "local file overrides config" 5 "$SP_HEAVY_SLOTS"
eq "explicit clone wins over derived" /elsewhere "$SP_PRIMARY_CLONE"
eq "worktrees root follows it" /elsewhere.worktrees "$SP_WORKTREES_ROOT"
sp_load_config
eq "no root: no derived clone" "" "$SP_PRIMARY_CLONE"
SP_CONFIG=/dev/null
summary
