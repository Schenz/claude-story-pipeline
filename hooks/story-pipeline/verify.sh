#!/usr/bin/env bash
# Stop hook: a deterministic verifier for work in a configured checkout (SP_REPO_PATTERN). It checks what changed
# (committed since the baseline, plus uncommitted and untracked files) and blocks the stop with the failing output, so
# the work is fixed before it's handed back. What it runs comes from config.sh: each changed code file goes to the
# project that owns it (docs/projects.md), and that project's commands run from its dir.
#
# Tiered to stay fast, because a full check can take minutes and several GB. Per project with changed code:
#   light: FORMAT_CMD and LINT_CMD on the changed files      heavy (one heavy.sh slot each): TYPECHECK_CMD, then
#   TEST_RELATED_CMD on the changed files (in red mode, its JSON report is judged by redcheck.py)
# Repo-wide: SP_EXTRA_CHECK_CMD once if anything checkable changed; Markdown: relative links resolve, and no personal
# names in issue-mirrored files (SP_MIRRORED_REGEX). CI stays the full gate.
# It gives up after 3 blocked stops in a row (one chain of stop_hook_active continuations) and says so, rather than
# looping; the next fresh stop checks again.
# Disable it in /hooks, or set SP_VERIFY_OFF=1 in the environment.
# Optional overrides (all unset = the behavior above; the SubagentStop wrapper sets them from transcript markers):
#   SP_VERIFY_ROOT      checkout to verify instead of cwd (must still be a configured checkout)
#   SP_VERIFY_BASE      baseline SHA instead of the session-head file / merge-base
#   SP_VERIFY_KEY       block-counter key instead of session+checkout
#   SP_VERIFY_MODE=red  red phase: SP_VERIFY_CRITERION's test files (comma list, repo-relative) must fail for the right
#                       reason. Each criterion test is judged in the project that owns it, which needs RED=1 and a
#                       TEST_JSON_ARGS that writes the contract JSON (docs/red-phase.md). Projects with no criterion
#                       tests run green. With no code files changed it all runs as green.
# Lead path (SP_VERIFY_ROOT unset, i.e. a Stop, not a SubagentStop): the lead never enters a worktree, so the root is
# the last `SP_STORY_WORKTREE=<abs path>` echoed in the lead transcript when that names a configured checkout, even if
# cwd is one too (a lead started inside the primary clone must still check the story, not the clone). Without that
# marker, cwd decides. The baseline is the last `SP_STORY_BASE=<40-hex sha>` (the lead re-echoes it after a wave's
# merges and after each passing integration check). Without a usable SP_STORY_BASE, the story's HEAD is recorded in
# $SP_STATE/<key>.head on first sight, so the first stop checks only uncommitted work.
# Heavy checks wait for a slot only for what the hook budget leaves (SP_VERIFY_DEADLINE minus elapsed time minus the
# SP_VERIFY_CAP run cap; see "Hook budget" below); with none left, or no slot free in time, that check is skipped.
# Verdict: every run that reaches one writes $SP_STATE/<key>.verdict (overwritten each run): `passed`,
# `skipped:<comma list of checks>`, `gave-up` or `blocked`. The lead reads agent-<agentId>.verdict before accepting a
# phase, because systemMessage notes reach the user, not the model.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
[ "${SP_VERIFY_OFF:-}" = 1 ] && exit 0

input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input"); sid=$(jq -r '.session_id // "nosession"' <<<"$input")
tp=$(jq -r '.transcript_path // empty' <<<"$input")
# Lead: it echoes `SP_STORY_WORKTREE=<path>` via Bash; the last one that names a configured checkout wins over cwd.
# The grep keeps the jq transcript scan off every other session's Stop.
lead=""
if [ -z "${SP_VERIFY_ROOT:-}" ]; then
	if [ -r "$tp" ] && grep -q 'SP_STORY_WORKTREE=/' "$tp" 2>/dev/null \
		&& sw=$(sp_marker_last "$tp" SP_STORY_WORKTREE) && sp_use "$sw"; then
		SP_VERIFY_ROOT=$sw lead=1
	fi
fi
sp_use "${SP_VERIFY_ROOT:-${cwd:-$PWD}}" || exit 0
root=$SP_ROOT
cd "$root" || exit 0
key=${SP_VERIFY_KEY:-$(sp_key "$sid" "$root")}
if [ "$lead" = 1 ] && [ -z "${SP_VERIFY_BASE:-}" ]; then
	sb=$(sp_marker_last "$tp" SP_STORY_BASE sha 2>/dev/null) && git cat-file -e "$sb^{commit}" 2>/dev/null && SP_VERIFY_BASE=$sb
	if [ -z "${SP_VERIFY_BASE:-}" ] && [ ! -s "$SP_STATE/$key.head" ]; then
		git rev-parse HEAD >"$SP_STATE/$key.head" 2>/dev/null || true
	fi
fi

note() { jq -n --arg m "$1" '{systemMessage: $m}'; exit 0; }
verdict() { printf '%s\n' "$1" >"$SP_STATE/$key.verdict" 2>/dev/null || true; }
csv() { local IFS=,; printf '%s' "$*"; }

# The counter covers one chain of blocked stops: Claude Code sets stop_hook_active while it continues because of a
# block, so a stop without it (the next turn, a resumed agent, a manual run) starts the count again.
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = true ] || rm -f "$SP_STATE/$key.blocks"
blocks=$(cat "$SP_STATE/$key.blocks" 2>/dev/null || echo 0)
if [ "$blocks" -ge 3 ]; then
	case "$key" in agent-*) who="for this agent" ;; *) who="in this session" ;; esac
	verdict gave-up
	note "sp-verify: gave up after 3 blocked stops $who; run the checks yourself."
fi

# Baseline: HEAD at session start. Without one (the session entered this worktree later), use the branch's fork point
# from the base branch, or HEAD itself on a base or protected branch, where only uncommitted work counts.
base=${SP_VERIFY_BASE:-$(cat "$SP_STATE/$key.head" 2>/dev/null || true)}
if [ -z "$base" ] || ! git cat-file -e "$base" 2>/dev/null; then
	branch=$(git branch --show-current 2>/dev/null)
	if [ -z "$branch" ] || [[ " $SP_BASE_BRANCH $SP_PROTECTED_BRANCHES " == *" $branch "* ]]; then
		base=HEAD
	else
		base=$(git merge-base HEAD "origin/$SP_BASE_BRANCH" 2>/dev/null || echo HEAD)
	fi
fi

mapfile -t changed < <({ git -c core.quotePath=false diff --name-only "$base" -- 2>/dev/null; git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u)
md=(); declare -A code=()
for f in "${changed[@]}"; do
	[ -f "$f" ] || continue
	if [[ $f == *.md ]]; then md+=("$f"); continue; fi
	p=$(sp_owner "$f" code) || continue
	d=$(sp_get "$p" DIR); dd=$(sp_get "$p" DEPS_DIR)
	rel=$(sp_rel "$f" "$d")
	[ -n "$dd" ] && case "$rel" in "$dd"/* | */"$dd"/*) continue ;; esac
	code[$p]+="$rel"$'\n'
done
[ ${#code[@]} -eq 0 ] && [ ${#md[@]} -eq 0 ] && { verdict passed; exit 0; }

# Criterion tests per project (red mode).
declare -A crit=(); orphan=()
if [ "${SP_VERIFY_MODE:-}" = red ] && [ ${#code[@]} -gt 0 ]; then
	IFS=, read -ra cs <<<"${SP_VERIFY_CRITERION:-}"
	for c in "${cs[@]}"; do
		[ -n "$c" ] || continue
		if p=$(sp_owner "$c"); then crit[$p]+="${crit[$p]:+,}$c"; else orphan+=("$c"); fi
	done
fi

tail_out() { tail -n 40; }
heavy="$SP_HOOKS_DIR/heavy.sh"
# Hook budget: the hook itself is killed at 600 s, so every heavy call may wait for a slot only for what is left of
# SP_VERIFY_DEADLINE (default 570 s from hook start) after reserving its own 300 s run cap; an explicitly preset
# SP_HEAVY_WAIT is an upper bound. No budget left, or heavy.sh exiting 75 (no slot / lock unavailable), skips that
# check: it is recorded, other failures still block, and with no failures the stop passes with a note.
deadline=${SP_VERIFY_DEADLINE:-570}; cap=${SP_VERIFY_CAP:-300}; skipped=(); skip_reason=()
# hv <label> <dir> <command string> [args...]: run it in <dir> under a heavy slot; sets hv_out, hv_rc; hv_rc=75 means
# skipped (already recorded).
hv() {
	local label=$1 d=$2 c=$3 w; shift 3
	w=$((deadline - SECONDS - cap)); [ -n "${SP_HEAVY_WAIT:-}" ] && [ "$SP_HEAVY_WAIT" -lt "$w" ] && w=$SP_HEAVY_WAIT
	hv_out=""; hv_rc=75
	if [ "$w" -le 0 ]; then skipped+=("$label"); return; fi
	hv_out=$(cd "$d" && SP_HEAVY_WAIT=$w "$heavy" timeout "$cap" bash -c "$c \"\$@\"" _ "$@" 2>&1); hv_rc=$?
	[ $hv_rc -eq 75 ] && skipped+=("$label")
	[ $hv_rc -eq 124 ] && hv_out="${hv_out}"$'\n'"(timed out after ${cap}s)"
	return 0
}
# light <label> <failure heading> <dir> <command string> [args...]: a light check, at most 120 s and never past what's
# left of the hook budget (SP_VERIFY_DEADLINE plus 25 s, still under the hook's 600 s), so a slow heavy check before it
# can't push the hook into being killed with no verdict. With no time left it's skipped, like a heavy check.
light() {
	local label=$1 msg=$2 d=$3 c=$4 t out; shift 4
	t=$((deadline + 25 - SECONDS)); [ "$t" -gt 120 ] && t=120
	if [ "$t" -le 0 ]; then skipped+=("$label"); skip_reason+=("time budget used up"); return; fi
	out=$(cd "$d" && timeout "$t" bash -c "$c \"\$@\"" _ "$@" 2>&1 </dev/null) || add_fail "$msg" "$out"
	ran+=("$label")
}
fails=""; ran=()
nl=$'\n'
add_fail() { fails="${fails}${nl}## $1${nl}$(printf '%s' "$2" | tail_out)${nl}"; }
for c in "${orphan[@]}"; do add_fail "Red phase not proven" "criterion test $c is not in any project"; done
if [ "${SP_VERIFY_MODE:-}" = red ] && [ ${#code[@]} -gt 0 ] && [ -z "${SP_VERIFY_CRITERION:-}" ]; then
	add_fail "Red phase not proven" "red mode without criterion tests"
fi

for p in $SP_PROJECTS; do
	[ -n "${code[$p]:-}" ] || continue
	mapfile -t files < <(printf '%s' "${code[$p]}")
	d=$(sp_get "$p" DIR); pd="$root/$d"; tool=$(sp_get "$p" TOOL); dd=$(sp_get "$p" DEPS_DIR)
	fmt=$(sp_get "$p" FORMAT_CMD); lint=$(sp_get "$p" LINT_CMD); tc=$(sp_get "$p" TYPECHECK_CMD)
	tr_cmd=$(sp_get "$p" TEST_RELATED_CMD); pre=$(sp_get "$p" PRE_TEST_CMD)

	# Without the tool or the deps dir nothing runs for this project: every check it would have had is skipped.
	miss=""
	[ -n "$tool" ] && ! command -v "$tool" >/dev/null && miss="$tool not on PATH"
	[ -z "$miss" ] && [ -n "$dd" ] && [ ! -d "$pd/$dd" ] && miss="no $d/$dd (the lead installs with \`run.sh -C $root install $p\`)"
	if [ -n "$miss" ]; then
		for x in format:"$fmt" lint:"$lint" typecheck:"$tc" "related tests:$tr_cmd"; do [ -n "${x#*:}" ] && skipped+=("$p ${x%%:*}"); done
		skip_reason+=("$p: $miss")
		continue
	fi

	if [ -n "$fmt" ]; then
		light "$p format" "$p: formatting failed ($fmt on the changed files).$(fx=$(sp_get "$p" FORMAT_FIX_CMD); [ -n "$fx" ] && printf ' Fix with `%s <files>` in %s/.' "$fx" "$d")" \
			"$pd" "$fmt" "${files[@]}"
	fi
	[ -n "$lint" ] && light "$p lint" "$p: lint failed ($lint on the changed files)" "$pd" "$lint" "${files[@]}"
	if [ -n "$tc" ]; then
		hv "$p typecheck" "$pd" "$tc"
		if [ $hv_rc -ne 75 ]; then
			[ $hv_rc -ne 0 ] && add_fail "$p: typecheck failed ($tc)" "$hv_out"
			ran+=("$p typecheck")
		fi
	fi
	[ -n "$tr_cmd" ] || continue
	case "$root" in */.claude/worktrees/*)
		fails="${fails}${nl}## $p: tests not run${nl}This worktree is nested inside the primary clone, where compilers and test runners read the outer clone's config. Move it with \`git worktree move <path> ${SP_WORKTREES_ROOT:-<clone>.worktrees}/<name>\` and reinstall.${nl}"
		continue ;;
	esac
	[ -z "$pre" ] || (cd "$pd" && timeout 120 bash -c "$pre") >/dev/null 2>&1 || true
	if [ -n "${crit[$p]:-}" ]; then
		ja=$(sp_get "$p" TEST_JSON_ARGS)
		if [ "$(sp_get "$p" RED)" != 1 ] || [ -z "$ja" ]; then
			add_fail "Red phase not proven" "$p has criterion tests (${crit[$p]}) but no red adapter: set SP_$(sp_upper "$p")_RED=1 and SP_$(sp_upper "$p")_TEST_JSON_ARGS (docs/red-phase.md)"
			continue
		fi
		vj=$(mktemp)
		hv "$p related tests" "$pd" "$tr_cmd ${ja//\{json\}/$vj}" "${files[@]}"
		if [ $hv_rc -ne 75 ]; then
			rr=$(sp_get "$p" RED_REASON_REGEX)
			out=$(python3 -I "$SP_HOOKS_DIR/redcheck.py" "$vj" --criterion "${crit[$p]}" ${rr:+--reason "$rr"} 2>&1); rc=$?
			[ $rc -ne 0 ] && [ -z "$out" ] && out="redcheck.py exited $rc with no output"
			# No JSON means the runner died before reporting; its own output says why.
			case "$out" in *"tests did not run"*) out="$out"$'\n'"test runner output (last 20 lines):"$'\n'"$(printf '%s\n' "$hv_out" | tail -n 20)" ;; esac
			[ -n "$out" ] && add_fail "$p: red phase not proven" "$out"
			ran+=("$p related tests")
		fi
		rm -f "$vj"
	else
		hv "$p related tests" "$pd" "$tr_cmd" "${files[@]}"
		if [ $hv_rc -ne 75 ]; then
			[ $hv_rc -ne 0 ] && add_fail "$p: tests failed ($tr_cmd on the changed files)" "$hv_out"
			ran+=("$p related tests")
		fi
	fi
done

for p in "${!crit[@]}"; do
	[ -n "${code[$p]:-}" ] || add_fail "Red phase not proven" "criterion tests ${crit[$p]} not run: no changed code in project $p"
done

if [ -n "$SP_EXTRA_CHECK_CMD" ]; then
	light extra "Extra check failed ($SP_EXTRA_CHECK_CMD)" "$root" "$SP_EXTRA_CHECK_CMD"
fi

if [ ${#md[@]} -gt 0 ]; then
	out=$(python3 -I "$SP_HOOKS_DIR/linkcheck.py" "${md[@]}")
	[ -n "$out" ] && add_fail "Broken relative Markdown links" "$out"
	ran+=("docs links")
	if [ -n "$SP_MIRRORED_REGEX" ]; then
		mirrored=(); for f in "${md[@]}"; do printf '%s' "$f" | grep -qE -- "$SP_MIRRORED_REGEX" && mirrored+=("$f"); done
		if [ ${#mirrored[@]} -gt 0 ] && [ -f "$SP_NAMES_FILE" ]; then
			out=$(grep -H -n -E -f <(grep -v -E '^\s*(#|$)' "$SP_NAMES_FILE") "${mirrored[@]}" || true)
			[ -n "$out" ] && add_fail "Personal names in issue-mirrored files (these mirror issue bodies, which name roles only)" "$out"
		fi
		ran+=("mirrored-file names")
	fi
fi

skipmsg=""
if [ ${#skipped[@]} -gt 0 ]; then
	why="no check slot free, or lock unavailable"; [ -n "${skip_reason[*]:-}" ] && why="$(printf '%s; ' "${skip_reason[@]}")or no check slot free"
	skipmsg="Checks skipped: $(IFS=,; printf '%s' "${skipped[*]}" | sed 's/,/, /g') ($why); run them yourself."
fi

if [ -z "$fails" ]; then
	rm -f "$SP_STATE/$key.blocks"
	passed=$(IFS=,; printf '%s' "${ran[*]}" | sed 's/,/, /g')
	if [ -n "$skipmsg" ]; then verdict "skipped:$(csv "${skipped[@]}")"; note "sp-verify: ${passed:-nothing} passed. $skipmsg"; fi
	verdict passed
	note "sp-verify passed: ${passed:-nothing to check}."
fi
[ -n "$skipmsg" ] && fails="${fails}${nl}## $skipmsg${nl}"

echo $((blocks + 1)) > "$SP_STATE/$key.blocks"
verdict blocked
reason=$(printf 'sp-verify: checks failed for the files changed this session. Fix the following, then finish again:\n%s' "$fails")
jq -n --arg r "$reason" '{decision: "block", reason: $r}'
exit 0
