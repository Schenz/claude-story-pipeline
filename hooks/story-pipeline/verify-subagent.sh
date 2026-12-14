#!/usr/bin/env bash
# SubagentStop hook: runs verify.sh against a build subagent's own worktree. Stop does not fire for subagents, and a
# subagent's hook cwd is the LEAD's, so the lead writes `SP_WORKTREE=`, `SP_BASE=`, and optionally `SP_MODE=` and
# `SP_CRITERION_TESTS=` at the top of the agent's prompt and this wrapper reads them back from the agent transcript.
# SP_MODE alone may change later, as the first line of a message that resumes the agent for its next phase.
# Without an SP_WORKTREE marker (any other subagent) it exits at once: no git, no package manager. Block counters are
# per agent (SP_VERIFY_KEY=agent-<id>). SP_VERIFY_CORE replaces verify.sh (tests only). Disable it in /hooks.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
input=$(cat)
tp=$(jq -r '.agent_transcript_path // empty' <<<"$input"); aid=$(jq -r '.agent_id // "unknown"' <<<"$input")
wt=$(sp_marker "$tp" SP_WORKTREE) || exit 0
export SP_VERIFY_ROOT=$wt SP_VERIFY_KEY="agent-$aid"
base=$(sp_marker "$tp" SP_BASE) && export SP_VERIFY_BASE=$base
# The mode is the latest one: a red project's build agent stops once in red, then the lead resumes it with
# `SP_MODE=green`.
mode=$(sp_marker_latest "$tp" SP_MODE) && export SP_VERIFY_MODE=$mode
crit=$(sp_marker "$tp" SP_CRITERION_TESTS) && export SP_VERIFY_CRITERION=$crit
exec "${SP_VERIFY_CORE:-$(dirname "$0")/verify.sh}" <<<"$input"
