#!/usr/bin/env bash
# Tests for verify-subagent.sh (SubagentStop wrapper) and verify.sh's lead fallback (SP_STORY_WORKTREE marker).
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
S="$here/../verify-subagent.sh"; V="$here/../verify.sh"; fx="$here/fixtures"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }
cfgd=$(mk); mkcfg "$cfgd/config.sh"; export SP_CONFIG="$cfgd/config.sh"

# 1. No markers: nothing runs (fake git/pnpm on a normal PATH record any call).
bin=$(mk); calls=$bin/calls
for t in git pnpm; do printf '#!/bin/sh\necho %s >>"%s"\n' "$t" "$calls" >"$bin/$t"; chmod +x "$bin/$t"; done
st=$(mk)
out=$(jq -nc --arg t "$fx/agent-transcript-nomarkers.jsonl" '{agent_id:"abc",agent_transcript_path:$t,cwd:"/tmp",session_id:"s"}' \
	| PATH="$bin:$PATH" SP_STATE=$st "$S"); rc=$?
eq "no markers: exit 0" 0 $rc
eq "no markers: empty stdout" "" "$out"
ok "no markers: no git/pnpm calls" test ! -s "$calls"

# 2. Markers forwarded to the core.
stub=$(mk)/stub.sh; printf '#!/bin/sh\ncat >/dev/null\nenv | grep ^SP_VERIFY_ | sort\n' >"$stub"; chmod +x "$stub"
out=$(jq -nc --arg t "$fx/agent-transcript.jsonl" '{agent_id:"abc",agent_transcript_path:$t,cwd:"/tmp",session_id:"s"}' \
	| SP_STATE=$st SP_VERIFY_CORE=$stub "$S")
ok "forward: ROOT" grep -qx 'SP_VERIFY_ROOT=/home/dev/app.worktrees/spike--t1' <<<"$out"
ok "forward: BASE" grep -qE '^SP_VERIFY_BASE=0{40}$' <<<"$out"
ok "forward: KEY" grep -qx 'SP_VERIFY_KEY=agent-abc' <<<"$out"
ok "forward: MODE" grep -qx 'SP_VERIFY_MODE=red' <<<"$out"
ok "forward: CRITERION" grep -qx 'SP_VERIFY_CRITERION=a.test.ts,b.test.ts' <<<"$out"

# 2b. Resumed for green: the latest SP_MODE in a user message wins; one quoted in a tool result doesn't.
tr2=$(mk)/resumed.jsonl
cp "$fx/agent-transcript.jsonl" "$tr2"
jq -nc '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"r",content:"SP_MODE=green\n"}]}}' >>"$tr2"
out=$(jq -nc --arg t "$tr2" '{agent_id:"abc",agent_transcript_path:$t,cwd:"/tmp",session_id:"s"}' \
	| SP_STATE=$st SP_VERIFY_CORE=$stub "$S")
ok "resume: marker in a tool result doesn't switch the mode" grep -qx 'SP_VERIFY_MODE=red' <<<"$out"
jq -nc '{type:"user",message:{role:"user",content:"The coordinator sent a message while you were working:\nSP_MODE=green\nRed accepted. Go green."}}' >>"$tr2"
out=$(jq -nc --arg t "$tr2" '{agent_id:"abc",agent_transcript_path:$t,cwd:"/tmp",session_id:"s"}' \
	| SP_STATE=$st SP_VERIFY_CORE=$stub "$S")
ok "resume: latest message's SP_MODE wins" grep -qx 'SP_VERIFY_MODE=green' <<<"$out"
ok "resume: criterion kept from the first prompt" grep -qx 'SP_VERIFY_CRITERION=a.test.ts,b.test.ts' <<<"$out"
ok "resume: worktree kept from the first prompt" grep -qx 'SP_VERIFY_ROOT=/home/dev/app.worktrees/spike--t1' <<<"$out"

# 3. Per-agent counters against a broken-link repo.
repo=$(mk)
git -C "$repo" init -q; git -C "$repo" remote add origin git@github.com:example/app.git
git -C "$repo" config user.email t@t; git -C "$repo" config user.name t
echo base >"$repo/a.txt"; git -C "$repo" add -A; git -C "$repo" commit -qm base
base=$(git -C "$repo" rev-parse HEAD)
printf '[x](missing.md)\n' >"$repo/doc.md"
tr=$(mk)/t.jsonl
jq -nc --arg w "$repo" --arg b "$base" '{type:"user",message:{role:"user",content:("SP_WORKTREE=\($w)\nSP_BASE=\($b)\ndo it")}}' >"$tr"
st=$(mk)
for a in a1 a2; do
	out=$(jq -nc --arg t "$tr" --arg a "$a" '{agent_id:$a,agent_transcript_path:$t,cwd:"/tmp",session_id:"s"}' | SP_STATE=$st "$S")
	eq "per-agent $a: block" block "$(jq -r .decision <<<"$out")"
done
eq "per-agent: a1 counter" 1 "$(cat "$st/agent-a1.blocks" 2>/dev/null)"
eq "per-agent: a2 counter" 1 "$(cat "$st/agent-a2.blocks" 2>/dev/null)"
eq "per-agent: verdict file is agent-<id>.verdict" blocked "$(cat "$st/agent-a1.verdict" 2>/dev/null)"

# 4. Lead fallback (no SP_VERIFY_BASE): root from SP_STORY_WORKTREE, baseline from SP_STORY_BASE or a seeded head file.
git -C "$repo" add -A; git -C "$repo" commit -qm doc
withdoc=$(git -C "$repo" rev-parse HEAD)
lead() { # <transcript> <state>
	jq -nc --arg t "$1" '{transcript_path:$t,cwd:"/tmp",session_id:"s"}' | SP_STATE=$2 "$V"
}
mklead() { # <out> [base]
	jq -nc --arg w "$repo" '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"x",content:("SP_STORY_WORKTREE=\($w)\n")}]}}' >"$1"
	[ -n "${2:-}" ] && jq -nc --arg b "$2" '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"y",content:("SP_STORY_BASE=\($b)\n")}]}}' >>"$1"
	return 0
}
d=$(mk)
mklead "$d/a.jsonl" "$withdoc"
eq "lead: STORY_BASE=HEAD with link committed: no block" "" "$(jq -r '.decision // empty' <<<"$(lead "$d/a.jsonl" "$(mk)")")"
mklead "$d/b.jsonl" "$base"
eq "lead: STORY_BASE=earlier: block" block "$(jq -r .decision <<<"$(lead "$d/b.jsonl" "$(mk)")")"
mklead "$d/c.jsonl"
st=$(mk)
eq "lead: no STORY_BASE first stop: only uncommitted (no block)" "" "$(jq -r '.decision // empty' <<<"$(lead "$d/c.jsonl" "$st")")"
ok "lead: first stop seeds head file" grep -q "$withdoc" "$st"/*.head
printf '[y](gone.md)\n' >"$repo/new.md"
eq "lead: later stop sees new uncommitted: block" block "$(jq -r .decision <<<"$(lead "$d/c.jsonl" "$st")")"
rm "$repo/new.md"
out=$(jq -nc --arg t "$fx/lead-transcript.jsonl" '{transcript_path:$t,cwd:"/tmp",session_id:"s"}' | SP_STATE=$(mk) "$V"); rc=$?
eq "lead fallback: no marker exits 0 quietly" "0:" "$rc:$out"

# 5. Lead started inside a checkout (a "primary clone"): the SP_STORY_WORKTREE marker wins over cwd.
prim=$(mk)
git -C "$prim" init -q; git -C "$prim" remote add origin git@github.com:example/app.git
git -C "$prim" config user.email t@t; git -C "$prim" config user.name t
echo p >"$prim/p.txt"; git -C "$prim" add -A; git -C "$prim" commit -qm base
printf '[z](nowhere.md)\n' >"$prim/dirty.md"   # uncommitted broken link in the primary clone
leadc() { # <transcript> <cwd>
	jq -nc --arg t "$1" --arg c "$2" '{transcript_path:$t,cwd:$c,session_id:"s"}' | SP_STATE=$(mk) "$V"
}
eq "lead in checkout + marker (story clean): story checked, no block" "" "$(jq -r '.decision // empty' <<<"$(leadc "$d/a.jsonl" "$prim")")"
eq "lead in checkout + marker (story dirty): block" block "$(jq -r .decision <<<"$(leadc "$d/b.jsonl" "$prim")")"
ok "lead in checkout + marker: reason names story file, not primary" bash -c 'r=$(jq -r .reason <<<"$1"); grep -q missing.md <<<"$r" && ! grep -q nowhere.md <<<"$r"' _ "$(leadc "$d/b.jsonl" "$prim")"
eq "no marker, cwd in checkout: cwd checked (unchanged)" block "$(jq -r .decision <<<"$(leadc "$fx/agent-transcript-nomarkers.jsonl" "$prim")")"
eq "no transcript, cwd in checkout: cwd checked (unchanged)" block "$(jq -r .decision <<<"$(jq -nc --arg c "$prim" '{cwd:$c,session_id:"s"}' | SP_STATE=$(mk) "$V")")"
eq "stale marker (path gone), cwd in checkout: cwd checked" block "$(jq -r .decision <<<"$(leadc "$fx/lead-transcript.jsonl" "$prim")")"
out=$(jq -nc --arg t "$d/a.jsonl" '{transcript_path:$t,cwd:"/tmp",session_id:"s"}' | SP_STATE=$(mk) SP_VERIFY_ROOT=$prim "$V")
eq "SP_VERIFY_ROOT set (SubagentStop): marker ignored" block "$(jq -r .decision <<<"$out")"
summary
