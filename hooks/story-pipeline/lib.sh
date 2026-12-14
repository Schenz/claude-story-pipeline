#!/usr/bin/env bash
# Shared helpers for the story-pipeline hooks and run.sh. Every hook reads the hook's JSON from stdin, then calls
# sp_use to decide whether to act at all: the hooks fire only in checkouts whose `origin` matches SP_REPO_PATTERN.
#
# Configuration lives in config.sh next to this file (copy config.example.sh), or in the file named by SP_CONFIG, plus
# an optional config.local.sh beside it. Both are sourced as bash, after the defaults below, every time a checkout is
# resolved. "Next to this file" is ~/.claude/hooks/story-pipeline for a user install, or the repo's
# .claude/hooks/story-pipeline for a project install (docs/team-install.md). SP_ROOT and SP_ORIGIN are set while
# it runs, so one config can branch per repository with `case "$SP_ORIGIN" in ...`.
#
# A repository is a list of projects (SP_PROJECTS), each declared with `sp_project <name> <dir> [preset]` and tuned
# with SP_<NAME>_<KEY> variables. docs/projects.md has the full reference.

SP_HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SP_STATE="${SP_STATE:-${TMPDIR:-/tmp}/sp-verify}"
mkdir -p "$SP_STATE" 2>/dev/null || true

# Per-project keys. Every one defaults to empty (that check is off) except DIR (.), AGENT (sp-developer) and RED (0).
SP_PROJECT_KEYS="DIR CODE_REGEX AGENT RED TOOL DEPS_DIR INSTALL_CMD FORMAT_CMD FORMAT_FIX_CMD LINT_CMD TYPECHECK_CMD
PRE_TEST_CMD TEST_RELATED_CMD TEST_JSON_ARGS RED_REASON_REGEX TEST_FILE_CMD FULL_CMD"
# Project names become part of variable names, so these would collide with the hooks' own variables.
SP_RESERVED_NAMES="verify heavy await story state config hooks root origin repo gh primary worktrees base protected
knowledge extra mirrored names guard projects project"

sp_defaults() {
	SP_REPO_PATTERN=""
	SP_GH_REPO=""
	SP_PRIMARY_CLONE=""
	SP_WORKTREES_ROOT=""
	SP_BASE_BRANCH=main
	SP_PROTECTED_BRANCHES="main"
	SP_KNOWLEDGE_DIR=docs/knowledge
	SP_HEAVY_SLOTS=2
	SP_EXTRA_CHECK_CMD=""
	SP_MIRRORED_REGEX=""
	SP_NAMES_FILE="$SP_HOOKS_DIR/mirrored-names.txt"
	SP_GUARD_DENY=()      # EREs denied in any configured checkout (presets add deploy commands)
	SP_GUARD_DENY_TASK=() # EREs denied inside pipeline task worktrees (presets add dependency changes)
	local p k
	for p in ${SP_PROJECTS:-}; do for k in $SP_PROJECT_KEYS; do unset "SP_$(sp_upper "$p")_$k"; done; done
	SP_PROJECTS=""
}

sp_upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

# sp_get <project> <KEY>: print the project's value, with the DIR/AGENT/RED defaults.
sp_get() {
	local v="SP_$(sp_upper "$1")_$2"
	if [ -n "${!v+x}" ]; then printf '%s' "${!v}"; return; fi
	case "$2" in DIR) printf . ;; AGENT) printf sp-developer ;; RED) printf 0 ;; esac
}

# --- Config helpers (used in config.sh and presets) ---------------------------------------------------------
# sp_project <name> <dir> [preset]: declare a project rooted at <dir> (repo-relative; . = the repo root), optionally
# filled from presets/<preset>.sh. Later SP_<NAME>_<KEY>=... lines override the preset.
sp_project() {
	local name=$1 dir=${2:-.} preset=${3:-}
	if ! [[ $name =~ ^[a-z][a-z0-9_]*$ ]] || [[ " $(echo $SP_RESERVED_NAMES) " == *" $name "* ]]; then
		echo "story-pipeline config: bad project name '$name' (lowercase letters, digits, _; not one of: $SP_RESERVED_NAMES)" >&2
		return 1
	fi
	[[ " $SP_PROJECTS " == *" $name "* ]] || SP_PROJECTS="${SP_PROJECTS:+$SP_PROJECTS }$name"
	sp_set_for "$name" DIR "${dir%/}"
	if [ -n "$preset" ]; then
		local f="$SP_HOOKS_DIR/presets/$preset.sh"
		[ -r "$f" ] || { echo "story-pipeline config: no preset '$preset' ($f)" >&2; return 1; }
		SP_P=$name
		# shellcheck source=/dev/null
		. "$f"
		unset SP_P
	fi
}
sp_set_for() { printf -v "SP_$(sp_upper "$1")_$2" '%s' "$3"; }
# In a preset: sp_set <KEY> <value> sets it for the project being declared.
sp_set() { sp_set_for "$SP_P" "$1" "$2"; }
# sp_guard_deny <ERE> / sp_guard_deny_task <ERE>: add a guard pattern (duplicates are harmless).
sp_guard_deny() { SP_GUARD_DENY+=("$1"); }
sp_guard_deny_task() { SP_GUARD_DENY_TASK+=("$1"); }

# sp_main_worktree <dir>: the main worktree (the primary clone) of the checkout containing <dir>.
sp_main_worktree() {
	local c
	c=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
	[ "$(basename "$c")" = .git ] || return 1
	dirname "$c"
}

# sp_load_config [root] [origin]: defaults, then config.sh, then config.local.sh (per-machine overrides; a project
# install commits config.sh and keeps this one untracked). With SP_CONFIG set (the tests), the local file is read only
# if SP_CONFIG_LOCAL names it. With a root known, SP_PRIMARY_CLONE defaults to its main worktree and SP_WORKTREES_ROOT
# to "<primary clone>.worktrees".
sp_load_config() {
	sp_defaults
	SP_ROOT=${1:-} SP_ORIGIN=${2:-}
	local cfg=${SP_CONFIG:-$SP_HOOKS_DIR/config.sh} loc=""
	# shellcheck source=/dev/null
	[ -r "$cfg" ] && . "$cfg"
	if [ -n "${SP_CONFIG_LOCAL+x}" ]; then loc=$SP_CONFIG_LOCAL; elif [ -z "${SP_CONFIG:-}" ]; then loc=$SP_HOOKS_DIR/config.local.sh; fi
	# shellcheck source=/dev/null
	[ -n "$loc" ] && [ -r "$loc" ] && . "$loc"
	[ -n "$SP_PRIMARY_CLONE" ] || [ -z "$SP_ROOT" ] || SP_PRIMARY_CLONE=$(sp_main_worktree "$SP_ROOT") || SP_PRIMARY_CLONE=""
	[ -n "$SP_WORKTREES_ROOT" ] || { [ -n "$SP_PRIMARY_CLONE" ] && SP_WORKTREES_ROOT="$SP_PRIMARY_CLONE.worktrees"; }
	return 0
}
sp_load_config

# sp_use <dir>: if <dir> is inside a configured checkout (primary clone or any worktree), load its config, set SP_ROOT
# to the checkout's top level and succeed. Otherwise fail, so the hooks never act in other repositories.
# Call it directly, not in $(...), or the loaded config stays in the subshell.
sp_use() {
	local dir="${1:-$PWD}" root origin
	root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || return 1
	origin=$(git -C "$root" remote get-url origin 2>/dev/null) || return 1
	sp_load_config "$root" "$origin"
	[ -n "$SP_REPO_PATTERN" ] && printf '%s' "$origin" | grep -qE -- "$SP_REPO_PATTERN" || return 1
	return 0
}

# --- Files to projects --------------------------------------------------------------------------------------
# sp_under <file> <dir>: is the repo-relative <file> inside the project dir?
sp_under() { [ "$2" = . ] || [[ $1 == "$2"/* ]]; }
# sp_rel <file> <dir>: the file's path relative to the project dir.
sp_rel() { if [ "$2" = . ]; then printf '%s' "$1"; else printf '%s' "${1#"$2"/}"; fi; }

# sp_owner <file> [code]: the project that owns a repo-relative file: the deepest project dir containing it. With
# `code`, only projects whose CODE_REGEX matches the file's project-relative path count. Fails with no output if none.
sp_owner() {
	local f=$1 want=${2:-} best="" bestlen=-1 p d len re
	for p in $SP_PROJECTS; do
		d=$(sp_get "$p" DIR); sp_under "$f" "$d" || continue
		if [ "$want" = code ]; then
			re=$(sp_get "$p" CODE_REGEX); [ -n "$re" ] || continue
			printf '%s' "$(sp_rel "$f" "$d")" | grep -qE -- "$re" || continue
		fi
		len=${#d}; [ "$d" = . ] && len=0
		[ "$len" -gt "$bestlen" ] && { best=$p; bestlen=$len; }
	done
	[ -n "$best" ] && printf '%s' "$best"
}

# A per-session, per-checkout key, so a session that moves between worktrees keeps separate baselines.
sp_key() { printf '%s-%s' "$1" "$(printf '%s' "$2" | md5sum | cut -c1-8)"; }

# --- Transcript markers -------------------------------------------------------------------------------------
# The lead writes `NAME=value` lines (SP_WORKTREE, SP_BASE, SP_MODE, SP_CRITERION_TESTS) at the top of each build
# agent's prompt, and echoes SP_STORY_WORKTREE / SP_STORY_BASE via Bash; hooks read them back from the transcript
# JSONL. Only `type=="user"` lines count (real transcripts also hold `api-request-blob` copies). Value = rest of the
# line after `NAME=`, trimmed.

# Text of any content value: a string, a text block, a tool_result block (its content, recursively), or an array of those.
_sp_jq_text='def txt: if type=="string" then . elif type=="array" then map(txt)|join("\n") elif type=="object" then (if .type=="text" then (.text//"") elif .type=="tool_result" then (.content//""|txt) else "" end) else "" end;'

# sp_marker <transcript.jsonl> <NAME>: value from the first user message; fails with no output if absent.
# Lines are parsed one by one (`fromjson?`) so a truncated last line of a live transcript is skipped, not fatal.
sp_marker() {
	local f=$1 name=$2 v
	[ -r "$f" ] || return 1
	# `|| true` on jq: grep -m1 stops reading at the first match, so with a long prompt jq dies of SIGPIPE, and under
	# pipefail that would read as "no marker".
	v=$( { jq -Rrn "$_sp_jq_text"'first(inputs|fromjson?|select(type=="object" and .type=="user"))|(.message.content//"")|txt' "$f" 2>/dev/null || true; } \
		| grep -m1 -E "^[[:space:]]*${name}=" | sed -E "s/^[[:space:]]*${name}=//; s/[[:space:]]+\$//") || return 1
	[ -n "$v" ] || return 1
	printf '%s\n' "$v"
}

# sp_marker_latest <transcript.jsonl> <NAME>: value from the latest user message that has one, counting the first
# prompt and every message the lead sent after it (a resumed agent's next phase: `SP_MODE=green`). Tool results don't
# count, so a file the agent printed that quotes a marker can't switch it. Fails with no output if absent.
sp_marker_latest() {
	local f=$1 name=$2 v
	[ -r "$f" ] || return 1
	v=$(jq -Rr 'def own: if type=="string" then . elif type=="array" then map(select(type=="object" and .type=="text")|.text//"")|join("\n") else "" end;
		fromjson?|select(type=="object" and .type=="user")|(.message.content//"")|own' "$f" 2>/dev/null \
		| grep -E "^[[:space:]]*${name}=" | tail -1 | sed -E "s/^[[:space:]]*${name}=//; s/[[:space:]]+\$//") || return 1
	[ -n "$v" ] || return 1
	printf '%s\n' "$v"
}

# sp_marker_last <transcript.jsonl> <NAME> [sha]: last absolute-path value in any user tool_result (the lead echoes it
# via Bash; a resume can change it). Non-absolute values (docs quoting `NAME=<placeholder>`) are skipped. With a third
# argument `sha`, the value must instead be a full 40-hex SHA (SP_STORY_BASE).
sp_marker_last() {
	local f=$1 name=$2 v pat='/'
	[ "${3:-}" = sha ] && pat='[0-9a-f]{40}[[:space:]]*$'

	[ -r "$f" ] || return 1
	v=$(jq -R "$_sp_jq_text"'fromjson?|select(type=="object" and .type=="user")|(.message.content//"")|if type=="array" then map(select(type=="object" and .type=="tool_result"))|txt else "" end' -r "$f" 2>/dev/null \
		| grep -E "^[[:space:]]*${name}=${pat}" | tail -1 | sed -E "s/^[[:space:]]*${name}=//; s/[[:space:]]+\$//") || return 1
	[ -n "$v" ] || return 1
	printf '%s\n' "$v"
}
