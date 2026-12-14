#!/usr/bin/env bash
# Tests for task-status.py: the lead's one-call accept-phase check.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
T="$here/../task-status.py"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }

P=$(mk); ST=$(mk)
run() { SP_AWAIT_PROJECTS=$P SP_STATE=$ST python3 -I "$T" "$@"; }
# agent <id>: start a transcript; handback <id> <iso> <block text>: append a hand-back; resume <id> <text>.
agent() { mkdir -p "$P/proj/sess/subagents"; jq -nc '{type:"user",message:{role:"user",content:"WM_WORKTREE=/x\nWM_MODE=red\ngo"}}' >"$P/proj/sess/subagents/agent-$1.jsonl"; }
handback() {
	jq -nc --arg t "$2" --arg m "$3" '{type:"assistant",timestamp:$t,message:{role:"assistant",content:[{type:"tool_use",name:"SubagentHandback",input:{message:$m}}]}}' >>"$P/proj/sess/subagents/agent-$1.jsonl"
	jq -nc '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"h",content:"Report delivered to your caller."}]}}' >>"$P/proj/sess/subagents/agent-$1.jsonl"
}
resume() { jq -nc --arg m "$2" '{type:"user",message:{role:"user",content:$m}}' >>"$P/proj/sess/subagents/agent-$1.jsonl"; }
block() { # <status> <phase> <commits (space list)> [tests lines]
	local c="" s; for s in $3; do c="$c$s subject"$'\n'; done
	printf 'Report.\n\n```sp-result\nstatus: %s\ntask: T1\nphase: %s\ncommits:\n%sfiles: a.ts\ntests:\n%s\ncommands: x → exit 0\nnotes: %s\n```\n' "$1" "$2" "$c" "${4:-}" "${5:-none}"
}
verdict() { echo "$2" >"$ST/agent-$1.verdict"; touch -d "${3:-2026-12-14T10:00:00Z}" "$ST/agent-$1.verdict"; }

wt=$(mk)
git -C "$wt" init -q; git -C "$wt" config user.email t@t; git -C "$wt" config user.name t
echo base >"$wt/a.ts"; git -C "$wt" add -A; git -C "$wt" commit -qm base; base=$(git -C "$wt" rev-parse HEAD)
echo 'test' >"$wt/a.test.ts"; echo 'stub' >"$wt/a.ts"; git -C "$wt" add -A; git -C "$wt" commit -qm red; red=$(git -C "$wt" rev-parse HEAD)

# 1. Red stop: block, commits match, criterion tagged, verdict fresh → ACCEPT.
agent d1; handback d1 2026-12-14T09:00:00.000Z "$(block done red "$red" 'a.test.ts criterion')"
verdict d1 passed
out=$(run "T1=$wt,$base,d1,a.test.ts"); rc=$?
ok "red accept: line" grep -q "^T1 ACCEPT red commits=1 verdict=passed red=$red$" <<<"$out"
eq "red accept: exit" 0 $rc
ok "prints now:" grep -q '^now: ' <<<"$out"

# 2. Verdict older than the hand-back → WAIT, exit 1.
verdict d1 passed 2026-12-14T08:00:00Z
out=$(run "T1=$wt,$base,d1,a.test.ts"); rc=$?
ok "stale verdict: WAIT" grep -q '^T1 WAIT d1: ' <<<"$out"
eq "stale verdict: exit" 1 $rc
verdict d1 passed

# 3. Criterion test not tagged criterion → FIX.
agent d2; handback d2 2026-12-14T09:00:00.000Z "$(block done red "$red" 'a.test.ts guard')"; verdict d2 passed
ok "untagged criterion: FIX" grep -q '^T1 FIX criterion tests not tagged criterion: a.test.ts' <<<"$(run "T1=$wt,$base,d2,a.test.ts")"

# 4. Resumed for green and not handed back yet → RUNNING.
resume d1 $'The coordinator sent a message while you were working:\nWM_MODE=green\nGo green.'
ok "resumed: RUNNING" grep -q '^T1 RUNNING d1 ' <<<"$(run "T1=$wt,$base,d1,a.test.ts")"

# 5. Green hand-back; union of both blocks' commits; criterion unchanged since red → ACCEPT once the verdict is fresh.
echo impl >"$wt/a.ts"; git -C "$wt" commit -qam green; green=$(git -C "$wt" rev-parse HEAD)
handback d1 2026-12-14T09:30:00.000Z "$(block done green "$green")"
verdict d1 passed 2026-12-14T09:01:00Z
ok "green, verdict from the red stop: WAIT" grep -q '^T1 WAIT d1' <<<"$(run "T1=$wt,$base,d1,a.test.ts")"
verdict d1 passed 2026-12-14T09:31:00Z
ok "green accept" grep -q "^T1 ACCEPT green commits=2 verdict=passed red=$red$" <<<"$(run "T1=$wt,$base,d1,a.test.ts")"

# 6. Criterion test edited after red → FIX, even with a passing verdict.
echo weaker >"$wt/a.test.ts"; git -C "$wt" commit -qam weaken; weak=$(git -C "$wt" rev-parse HEAD)
agent d3; handback d3 2026-12-14T09:00:00.000Z "$(block done red "$red" 'a.test.ts criterion')"
handback d3 2026-12-14T09:30:00.000Z "$(block done refactor "$green $weak")"; verdict d3 passed 2026-12-14T09:31:00Z
ok "criterion changed after red: FIX" grep -q "criterion tests changed after red ${red:0:12}: a.test.ts" <<<"$(run "T1=$wt,$base,d3,a.test.ts")"

# 7. A commit no block reports, and a reported commit not on the branch.
agent d4; handback d4 2026-12-14T09:00:00.000Z "$(block done green "$red $green 1111111111111111111111111111111111111111")"; verdict d4 passed 2026-12-14T09:31:00Z
out=$(run "T1=$wt,$base,d4")
ok "unreported commit: FIX" grep -q "commits no block reports: ${weak:0:12}" <<<"$out"
ok "phantom commit: FIX" grep -q 'reported commits not on the branch: 111111111111' <<<"$out"

# 8. status: test-wrong → FIX with the notes.
agent d5; handback d5 2026-12-14T09:00:00.000Z "$(block test-wrong green "$red $green $weak" '' 'a.test.ts:3 expects the old shape')"; verdict d5 passed 2026-12-14T09:31:00Z
ok "test-wrong: FIX with notes" grep -q '^T1 FIX status: test-wrong: a.test.ts:3 expects the old shape' <<<"$(run "T1=$wt,$base,d5")"

# 9. /red keeps only the old attempt's red block; fix-round agents chain with +.
agent d6; handback d6 2026-12-14T09:00:00.000Z "$(block done green "$green $weak")"; verdict d6 passed 2026-12-14T09:31:00Z
ok "chain: criterion list defaults to the red block's, so the weakened test is caught" grep -q "criterion tests changed after red ${red:0:12}: a.test.ts" <<<"$(run "T1=$wt,$base,d3/red+d6")"
ok "chain with - (freeze off): ACCEPT, red= printed" grep -q "^T1 ACCEPT green commits=3 verdict=passed red=$red$" <<<"$(run "T1=$wt,$base,d3/red+d6,-")"
ok "chain without /red: old blocks whose commits are on the branch still accept" grep -q '^T1 ACCEPT' <<<"$(run "T1=$wt,$base,d3+d6,-")"

# 10. Blocked and skipped verdicts; uncommitted files.
verdict d6 'skipped:typecheck' 2026-12-14T09:31:00Z
ok "skipped verdict: VERIFY" grep -q '^T1 VERIFY d6: skipped:typecheck' <<<"$(run "T1=$wt,$base,d3/red+d6,-")"
verdict d6 blocked 2026-12-14T09:31:00Z
ok "blocked verdict: FIX" grep -q '^T1 FIX d6: verdict: blocked' <<<"$(run "T1=$wt,$base,d3/red+d6,-")"
verdict d6 passed 2026-12-14T09:31:00Z
echo dirty >"$wt/b.ts"
ok "uncommitted: FIX" grep -q 'uncommitted: b.ts' <<<"$(run "T1=$wt,$base,d3/red+d6,-")"
rm "$wt/b.ts"

# 11. Several tasks in one call: exit 1 if any isn't ACCEPT; bad spec exits 2.
out=$(run "T1=$wt,$base,d3/red+d6,-" "T2=$wt,$base,d2,a.test.ts"); rc=$?
ok "multi: T1 line" grep -q '^T1 ACCEPT' <<<"$out"
ok "multi: T2 line" grep -q '^T2 FIX' <<<"$out"
eq "multi: exit" 1 $rc
run "T1=$wt" >/dev/null; eq "bad spec: exit" 2 $?
run >/dev/null; eq "no args: exit" 2 $?
ok "unknown agent: FIX" grep -q '^T1 FIX no transcript for agent zz' <<<"$(run "T1=$wt,$base,zz")"

# 12. A build-mode stop (a project with RED=0) writes its own tests: the criterion freeze doesn't apply.
agent d7; handback d7 2026-12-14T09:00:00.000Z "$(block done build "$red $green $weak")"; verdict d7 passed 2026-12-14T09:31:00Z
ok "build stop with a criterion list: ACCEPT" grep -q '^T1 ACCEPT build commits=3' <<<"$(run "T1=$wt,$base,d7,a.test.ts")"

# 13. Review fixes: empty agent list, green with no criterion list, @key verdicts, classic reports, red order.
run "T1=$wt,$base," >/dev/null; eq "empty agent list: usage exit" 2 $?
agent d8; handback d8 2026-12-14T09:00:00.000Z "$(block done green "$red $green $weak")"; verdict d8 passed 2026-12-14T09:31:00Z
ok "green, no red block, no list: FIX no criterion list" grep -q 'no criterion list' <<<"$(run "T1=$wt,$base,d8")"
echo passed >"$ST/lead-t1-d8.verdict"; verdict d8 'skipped:typecheck' 2026-12-14T09:31:00Z
ok "@key: verdict from the lead's own hook run" grep -q '^T1 ACCEPT green' <<<"$(run "T1=$wt,$base,d8@lead-t1-d8,-")"
ok "@key missing file: FIX" grep -q 'lead-t1-zz.verdict missing' <<<"$(run "T1=$wt,$base,d8@lead-t1-zz,-")"
agent d9; jq -nc --arg m "$(block done green "$red $green $weak")" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$m}]}}' >>"$P/proj/sess/subagents/agent-d9.jsonl"
ok "classic report: VERIFY, not RUNNING" grep -q '^T1 VERIFY d9: classic report; pass d9@agent-d9' <<<"$(run "T1=$wt,$base,d9,-")"
echo passed >"$ST/agent-d9.verdict"
ok "classic report via @agent-<id>: ACCEPT" grep -q '^T1 ACCEPT green' <<<"$(run "T1=$wt,$base,d9@agent-d9,-")"
# Red block listing two commits newest first: red= is the newest by git order, and the freeze diff starts there.
wt2=$(mk)
git -C "$wt2" init -q; git -C "$wt2" config user.email t@t; git -C "$wt2" config user.name t
echo b >"$wt2/a.ts"; git -C "$wt2" add -A; git -C "$wt2" commit -qm base; b2=$(git -C "$wt2" rev-parse HEAD)
echo stub >"$wt2/a.ts"; git -C "$wt2" commit -qam stubs; r1=$(git -C "$wt2" rev-parse HEAD)
echo t >"$wt2/a.test.ts"; git -C "$wt2" add -A; git -C "$wt2" commit -qm tests; r2=$(git -C "$wt2" rev-parse HEAD)
echo impl >"$wt2/a.ts"; git -C "$wt2" commit -qam green; g2=$(git -C "$wt2" rev-parse HEAD)
agent e1; handback e1 2026-12-14T09:00:00.000Z "$(block done red "$r2 $r1" 'a.test.ts criterion')"
handback e1 2026-12-14T09:30:00.000Z "$(block done green "$g2")"; verdict e1 passed 2026-12-14T09:31:00Z
ok "red commits listed newest first: no false freeze FIX, red= newest" grep -q "^T1 ACCEPT green commits=3 verdict=passed red=$r2$" <<<"$(run "T1=$wt2,$b2,e1")"
summary
