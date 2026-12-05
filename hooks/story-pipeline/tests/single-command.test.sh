#!/usr/bin/env bash
# Tests for single-command.py: compound commands and heredocs are denied, single commands pass.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
H="$here/../single-command.py"
# verdict <command>: "deny" or "allow".
verdict() {
	local out
	out=$(jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' | python3 "$H")
	if [ -n "$out" ] && [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" = deny ]; then echo deny; else echo allow; fi
}
nl=$'\n'

eq "simple command" allow "$(verdict 'git -C /x status --porcelain')"
eq "pipe" allow "$(verdict 'git log --oneline | head -5')"
eq "or" allow "$(verdict 'test -f x || echo missing')"
eq "redirects" allow "$(verdict 'run.sh -C /x install app > "${TMPDIR:-/tmp}/i.log" 2>&1')"
eq "backslash continuation" allow "$(verdict "echo a \\${nl}  b")"
eq "operators in quotes" allow "$(verdict "echo 'a && b; c' \"d && e\"")"
eq "find -exec \\;" allow "$(verdict 'find . -name x -exec rm {} \;')"
eq "multi-line quoted message" allow "$(verdict "git commit -m \"subject${nl}${nl}body\"")"
eq "&&" deny "$(verdict 'cd /x && make')"
eq ";" deny "$(verdict 'a; b')"
eq "newline" deny "$(verdict "a${nl}b")"
eq "heredoc" deny "$(verdict "cat <<EOF${nl}x${nl}EOF")"
eq "comment line in quoted blob" deny "$(verdict "python3 -c \"import os${nl}# note${nl}print(1)\"")"
eq "other tools ignored" "" "$(jq -cn '{tool_name:"Read",tool_input:{file_path:"a;b"}}' | python3 "$H")"
eq "bad input ignored" "" "$(echo 'not json' | python3 "$H")"
out=$(jq -cn '{tool_name:"Bash",tool_input:{command:"a && b"}}' | python3 "$H" | jq -r .hookSpecificOutput.permissionDecisionReason)
ok "reason names the operator and the fix" grep -q 'found &&.*one command per Bash call' <<<"$out"
summary
