#!/usr/bin/env bash
# PreToolUse (Bash) guard for configured checkouts (SP_REPO_PATTERN). It refuses a few commands that are hard to undo:
#   - `git clean -x/-X`: deletes ignored files too (.env files, local notes, a local knowledge base)
#   - adding or committing `*.draft.md`: the plan and message drafts stay local and uncommitted
#   - pushing straight to a protected branch (SP_PROTECTED_BRANCHES): changes go through a PR
#   - anything matching SP_GUARD_DENY (presets add deploy/apply commands), anywhere in a configured checkout
#   - anything matching SP_GUARD_DENY_TASK (presets add dependency changes) inside a pipeline task worktree
#     (<worktrees root>/<name>--t<n>[-r<n>]): only the lead changes dependencies, with `run.sh -C <wt> install`
# Patterns are EREs matched against each simple command (the command split at ; & | ( and newlines). A command that
# starts with `git` is checked only up to its first newline, so a commit message may mention a denied command.
# Disable it in /hooks.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input"); cwd=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$cmd" ] || exit 0
deny() {
	jq -n --arg r "sp-guard: $1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
	exit 0
}

# The first `git -C <path>` in the command (the lead drives worktrees without entering them). Quoted paths are
# unquoted; paths containing spaces are not supported.
cpath=$(printf '%s' "$cmd" | sed -nE "s/.*git -C ([^ ;&|]+).*/\1/p" | head -1 | sed -E "s/^[\"']//; s/[\"']\$//")
root="" croot=""
[ -n "$cpath" ] && sp_use "$cpath" && croot=$SP_ROOT
sp_use "${cwd:-$PWD}" && root=$SP_ROOT
# Neither cwd nor a `git -C` path is a configured checkout: load the config for its no-checkout defaults, and act only
# if cwd is under, or the command names, the worktrees root or the primary clone.
if [ -z "$root" ] && [ -z "$croot" ]; then
	sp_load_config
	named=0
	for p in "$SP_WORKTREES_ROOT" "$SP_PRIMARY_CLONE"; do
		[ -n "$p" ] || continue
		[[ $cmd == *"$p"* || "${cwd:-}/" == "$p/"* ]] && named=1
	done
	[ $named = 1 ] || exit 0
elif [ -n "$croot" ]; then
	sp_use "$croot" || true # the -C checkout's config wins: that's the one being acted on
fi

pcmd=$cmd
[[ $cmd =~ ^[[:space:]]*git([[:space:]]|$) ]] && pcmd=${cmd%%$'\n'*}
pcmd=${pcmd//$'\\\n'/ } # join backslash-continued lines
mapfile -t segs < <(printf '%s\n' "$pcmd" | sed -E 's/[;&|(]/\n/g')
# first_match <pattern...>: print the first simple command that matches one of the patterns.
first_match() {
	local s pat
	for s in "${segs[@]}"; do for pat in "$@"; do
		[ -n "$pat" ] && printf '%s' "$s" | grep -qE -- "$pat" && { printf '%s' "$s" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'; return 0; }
	done; done
	return 1
}

if [ ${#SP_GUARD_DENY[@]} -gt 0 ] && hit=$(first_match "${SP_GUARD_DENY[@]}"); then
	deny "\`$hit\` is denied in this repository (SP_GUARD_DENY): deploys and other changes to live systems go through the team's release process, not an agent session."
fi
seg="[^/ ;&|\"']+--t[0-9]+(-r[0-9]+)?([/ ;&|\"']|\$)"
wtre="/[^ ;&|\"']*\.worktrees/$seg"
[ -n "$SP_WORKTREES_ROOT" ] && wtre="($wtre|${SP_WORKTREES_ROOT}/$seg)"
if [ ${#SP_GUARD_DENY_TASK[@]} -gt 0 ] && { printf '%s/' "${cwd:-}" | grep -qE "$wtre" || printf '%s' "$cmd" | grep -qE "$wtre"; } \
	&& hit=$(first_match "${SP_GUARD_DENY_TASK[@]}"); then
	deny "\`$hit\` is denied in a task worktree: never change dependencies there. Stop with status: blocked and say what's needed; the lead installs with \`run.sh -C <worktree> install\`."
fi

if first_match '^[[:space:]]*git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+clean([[:space:]]+[^[:space:]]+)*[[:space:]]+-[a-zA-Z]*[xX]([[:space:]]|$)' >/dev/null; then
	deny "\`git clean -x\` deletes ignored files too (.env files, local notes, the knowledge base). Use \`git clean -n\` to see what it would remove, or remove the files by name."
fi
if printf '%s' "$cmd" | grep -qE 'git( -C [^ ]+)? add[^;&|]*\.draft\.md'; then
	deny "\`*.draft.md\` files (the plan and message drafts) stay uncommitted."
fi
if printf '%s' "$cmd" | grep -qE 'git( -C [^ ]+)?( -[^ ]+( [^ -][^ ]*)?)* commit'; then
	# `git -C <path> commit` checks that checkout, not cwd.
	cr=$root; printf '%s' "$cmd" | grep -qE "git -C [^ ]+[^;&|]*[[:space:]]commit([[:space:]]|\$)" && [ -n "$croot" ] && cr=$croot
	if [ -n "$cr" ]; then
		staged=$(git -C "$cr" diff --cached --name-only 2>/dev/null | grep -E '\.draft\.md$' || true)
		[ -n "$staged" ] && deny "a \`*.draft.md\` draft is staged ($staged). Unstage it with \`git restore --staged <file>\`."
	fi
fi
prot=$(printf '%s' "$SP_PROTECTED_BRANCHES" | tr -s ' ' '|'); prot=${prot#|}; prot=${prot%|}
if [ -n "$prot" ] && printf '%s' "$cmd" | grep -qE "git( -C [^ ]+)? push( [^;&|]*)? ([^ ;&|]*:)?\+?(refs/heads/)?($prot)([[:space:];&|]|\$)"; then
	deny "no direct pushes to ${SP_PROTECTED_BRANCHES}. Push your branch and open a PR."
fi
# A push that names no branch (`git push`, `git push origin`, `git push -u origin HEAD`) pushes the current one.
pseg=$(printf '%s' "$pcmd" | grep -oE "git( -C [^ ]+)? push( [^;&|]*)?" | head -1)
if [ -n "$prot" ] && [ -n "$pseg" ] && pr=${croot:-$root} && [ -n "$pr" ]; then
	pargs=$(printf '%s' "${pseg#*push}" | tr ' ' '\n' | grep -vE '^(-.*)?$')
	ref=$(printf '%s\n' "$pargs" | sed -n 2p)
	if { [ -z "$ref" ] || [ "$ref" = HEAD ]; } && ! [[ " ${pseg#*push} " =~ [[:space:]](--tags|--delete|-d)[[:space:]] ]]; then
		cur=$(git -C "$pr" symbolic-ref --short -q HEAD 2>/dev/null || true)
		[[ -n $cur && " $SP_PROTECTED_BRANCHES " == *" $cur "* ]] &&
			deny "this push would update \`$cur\` (the checked-out branch), and there are no direct pushes to ${SP_PROTECTED_BRANCHES}. Push your branch and open a PR."
	fi
fi
exit 0
