#!/usr/bin/env bash
# Waits for a build agent's SubagentStop verdict, for the pipeline lead to run with run_in_background.
# Since Claude Code 2.1.336 an agent's report (SubagentHandback) reaches the lead before its SubagentStop hook runs,
# and the later "agent finished" notification doesn't start a lead turn. So a lead that ends its turn to wait for the
# verdict stalls. This script's exit is the wake-up: it returns once agent-<id>.verdict is newer than the agent's last
# SubagentHandback, so a verdict left by an earlier stop doesn't count and one the hook already wrote does.
#   await-verdict.sh <agentId> [timeout_s=900]
# Prints one line: `verdict: <content>` (exit 0), `verdict: timeout` (exit 1), or `await-verdict: <reason>` (exit 2).
# Env: SP_STATE (verdict dir), SP_AWAIT_PROJECTS (default ~/.claude/projects), SP_AWAIT_POLL (seconds, default 1).
set -uo pipefail
id=${1:-}; timeout=${2:-900}
[ -n "$id" ] || { echo "await-verdict: usage: await-verdict.sh <agentId> [timeout_s]"; exit 2; }
state="${SP_STATE:-${TMPDIR:-/tmp}/sp-verify}"; vf="$state/agent-$id.verdict"
projects="${SP_AWAIT_PROJECTS:-$HOME/.claude/projects}"; poll=${SP_AWAIT_POLL:-1}

tp=$(compgen -G "$projects/*/*/subagents/agent-$id.jsonl" | head -1)
[ -n "$tp" ] || { echo "await-verdict: no transcript for agent $id under $projects"; exit 2; }
# Prints "<true if the agent has spoken since its last hand-back, i.e. the lead resumed it> <that hand-back's timestamp>".
handback() {
	# Line by line (`fromjson?`), so the half-written last line of a live transcript is skipped, not fatal.
	jq -Rrn 'reduce (inputs | fromjson? | select(type == "object" and .type == "assistant")) as $r ({hb: "", after: false};
		if any($r.message.content[]?; .type == "tool_use" and .name == "SubagentHandback")
		then {hb: $r.timestamp, after: false} else .after = (.hb != "") end) | "\(.after) \(.hb)"' "$tp" 2>/dev/null
}
read -r running hb < <(handback)
[ -n "$hb" ] || { echo "await-verdict: no hand-back in $tp"; exit 2; }

deadline=$(( $(date +%s) + timeout ))
while :; do
	# Re-read each poll: a resumed agent hands back again, and only the verdict after that hand-back counts.
	read -r running hb < <(handback)
	if [ "$running" = false ] && [ -f "$vf" ] && ref=$(date -d "$hb" +%s.%N 2>/dev/null) \
		&& awk -v m="$(stat -c %.9Y "$vf")" -v r="$ref" 'BEGIN { exit !(m > r) }'; then
		echo "verdict: $(cat "$vf")"; exit 0
	fi
	[ "$(date +%s)" -lt "$deadline" ] || { echo "verdict: timeout"; exit 1; }
	sleep "$poll"
done
