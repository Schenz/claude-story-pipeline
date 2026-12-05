#!/usr/bin/env bash
# Tests for await-verdict.sh: waits for a SubagentStop verdict newer than the agent's last SubagentHandback.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
A="$here/../await-verdict.sh"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }
# tr <projects dir> <agent id> <iso>...: a transcript with one user record and one hand-back per ISO time.
tr() {
	local p=$1 id=$2; shift 2; local f="$p/proj/sess/subagents/agent-$id.jsonl"
	mkdir -p "$(dirname "$f")"
	jq -nc '{type:"user",timestamp:"2026-12-04T20:00:00.000Z",message:{role:"user",content:"SP_WORKTREE=/x\ndo it"}}' >"$f"
	for t in "$@"; do
		jq -nc --arg t "$t" '{type:"assistant",timestamp:$t,message:{role:"assistant",content:[{type:"tool_use",name:"SubagentHandback",input:{message:"done"}}]}}' >>"$f"
	done
}
run() { SP_AWAIT_PROJECTS=$P SP_STATE=$ST SP_AWAIT_POLL=0.1 "$A" "$@"; }

# 1. Verdict already written after the hand-back: exits at once.
P=$(mk); ST=$(mk); tr "$P" a1 2026-12-04T20:35:05.000Z
echo passed >"$ST/agent-a1.verdict"; touch -d 2026-12-04T20:38:28Z "$ST/agent-a1.verdict"
out=$(run a1 5); rc=$?
eq "already fresh: stdout" "verdict: passed" "$out"
eq "already fresh: exit" 0 $rc

# 2. Same second, half a second later: still fresh.
touch -d 2026-12-04T20:35:05.500Z "$ST/agent-a1.verdict"
out=$(run a1 5); rc=$?
eq "same second: stdout" "verdict: passed" "$out"
eq "same second: exit" 0 $rc

# 3. Stale verdict, then the hook rewrites it while waiting.
P=$(mk); ST=$(mk); tr "$P" a3 2026-12-04T20:35:05.000Z
echo blocked >"$ST/agent-a3.verdict"; touch -d 2026-12-04T20:30:00Z "$ST/agent-a3.verdict"
o=$(mk)/out; run a3 5 >"$o" & pid=$!
sleep 0.5; echo passed >"$ST/agent-a3.verdict"
wait $pid; rc=$?
eq "stale then fresh: stdout" "verdict: passed" "$(cat "$o")"
eq "stale then fresh: exit" 0 $rc

# 4. Two hand-backs: a verdict between them is stale.
P=$(mk); ST=$(mk); tr "$P" a4 2026-12-04T20:30:00.000Z 2026-12-04T20:40:00.000Z
echo blocked >"$ST/agent-a4.verdict"; touch -d 2026-12-04T20:35:00Z "$ST/agent-a4.verdict"
out=$(run a4 1); rc=$?
eq "last hand-back wins: stdout" "verdict: timeout" "$out"
eq "last hand-back wins: exit" 1 $rc

# 5. No verdict file at all.
P=$(mk); ST=$(mk); tr "$P" a5 2026-12-04T20:35:05.000Z
out=$(run a5 1); rc=$?
eq "no verdict: stdout" "verdict: timeout" "$out"
eq "no verdict: exit" 1 $rc

# 6. No transcript for the agent.
P=$(mk); ST=$(mk)
out=$(run a6 1); rc=$?
ok "no transcript: message" grep -q '^await-verdict: no transcript' <<<"$out"
eq "no transcript: exit" 2 $rc

# 7. Transcript without a hand-back.
P=$(mk); ST=$(mk); tr "$P" a7
out=$(run a7 1); rc=$?
ok "no hand-back: message" grep -q '^await-verdict: no hand-back' <<<"$out"
eq "no hand-back: exit" 2 $rc

# 8. Timeout 0 is a one-shot freshness check (the lead's status call): fresh → verdict, stale → timeout, no wait.
P=$(mk); ST=$(mk); tr "$P" a8 2026-12-04T20:35:05.000Z
echo blocked >"$ST/agent-a8.verdict"; touch -d 2026-12-04T20:30:00Z "$ST/agent-a8.verdict"
s=$(date +%s); out=$(SP_AWAIT_PROJECTS=$P SP_STATE=$ST SP_AWAIT_POLL=5 "$A" a8 0); rc=$?
eq "check-once stale: stdout" "verdict: timeout" "$out"
eq "check-once stale: exit" 1 $rc
ok "check-once stale: no wait" test $(( $(date +%s) - s )) -lt 2
touch -d 2026-12-04T20:36:00Z "$ST/agent-a8.verdict"
out=$(run a8 0); rc=$?
eq "check-once fresh: stdout" "verdict: blocked" "$out"
eq "check-once fresh: exit" 0 $rc

# 9. Agent resumed after its last hand-back (lead SendMessage): the earlier stop's verdict isn't fresh.
P=$(mk); ST=$(mk); tr "$P" a9 2026-12-04T20:35:05.000Z
f="$P/proj/sess/subagents/agent-a9.jsonl"
jq -nc '{type:"user",timestamp:"2026-12-04T20:40:00.000Z",message:{role:"user",content:"fix the block"}}' >>"$f"
jq -nc '{type:"assistant",timestamp:"2026-12-04T20:40:02.000Z",message:{role:"assistant",content:[{type:"text",text:"on it"}]}}' >>"$f"
echo blocked >"$ST/agent-a9.verdict"; touch -d 2026-12-04T20:38:00Z "$ST/agent-a9.verdict"
out=$(run a9 1); rc=$?
eq "resumed agent: stdout" "verdict: timeout" "$out"
eq "resumed agent: exit" 1 $rc

# 10. Resumed agent hands back again while the waiter runs, then the hook writes: that verdict is returned.
o=$(mk)/out; run a9 5 >"$o" & pid=$!
sleep 0.5
jq -nc --arg t "$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)" '{type:"assistant",timestamp:$t,message:{role:"assistant",content:[{type:"tool_use",name:"SubagentHandback",input:{message:"fixed"}}]}}' >>"$f"
sleep 0.3; echo passed >"$ST/agent-a9.verdict"
wait $pid; rc=$?
eq "re-hand-back while waiting: stdout" "verdict: passed" "$(cat "$o")"
eq "re-hand-back while waiting: exit" 0 $rc

# 11. No arguments.
out=$(run); rc=$?
ok "no args: usage" grep -q '^await-verdict: usage' <<<"$out"
eq "no args: exit" 2 $rc

# A half-written last line (the agent's transcript is still being appended to) is skipped.
P=$(mk); ST=$(mk); tr "$P" ah 2026-12-04T20:35:05.000Z
printf '{"type":"user","message":{"ro' >>"$P/proj/sess/subagents/agent-ah.jsonl"
echo passed >"$ST/agent-ah.verdict"; touch -d 2026-12-04T20:38:28Z "$ST/agent-ah.verdict"
out=$(run ah 5); rc=$?
eq "truncated last line: stdout" "verdict: passed" "$out"
eq "truncated last line: exit" 0 $rc

summary
