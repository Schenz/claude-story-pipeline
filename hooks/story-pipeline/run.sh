#!/usr/bin/env bash
# Usage: run.sh [-C <checkout>] <check> [args...]
# Runs the checks configured in config.sh, so the skill and the agents never hard-code a project's commands. Files are
# repo-relative; each one goes to the project that owns it (docs/projects.md) and runs from that project's dir with
# a project-relative path. Heavy checks go through heavy.sh.
#
#   show                        print the effective configuration
#   projects                    one line per project: name, dir, agent, red
#   owner <files>               print "<project> <file>" per file ("-" when no project's code)
#   install [project...]        INSTALL_CMD (the lead only; never inside an agent). Default: every project
#   format <files>              FORMAT_CMD                       (light)
#   format-fix <files>          FORMAT_FIX_CMD                   (light)
#   lint <files>                LINT_CMD                         (light)
#   extra                       SP_EXTRA_CHECK_CMD               (light, repo-wide)
#   typecheck [project...]      TYPECHECK_CMD                    (heavy). Default: every project
#   test-related <files>        PRE_TEST_CMD, TEST_RELATED_CMD   (heavy)
#   test-file <file>            PRE_TEST_CMD, TEST_FILE_CMD      (heavy)
#   full [project...]           PRE_TEST_CMD, FULL_CMD           (heavy, every slot). Default: every project
#   docs <md files>             the docs gate: relative links, SP_EXTRA_CHECK_CMD, names in mirrored files
#   integrate <base>            the wave integration check: `full` for every project with files changed since
#                               <base> (TYPECHECK + TEST_RELATED where FULL_CMD is empty), then `docs` on changed .md
#
# A check a project hasn't configured prints `run.sh: <project>: <check> not configured` to stderr and counts as
# passed. Exit 75 means a heavy check found no free slot in time (heavy.sh): run it again. Any other non-zero exit is
# a failure. Call it with a Bash tool timeout of 600000 ms: a heavy check can wait minutes for a slot.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

dir=$PWD
if [ "${1:-}" = -C ]; then dir=${2:-}; shift 2 || true; fi
check=${1:-}; shift || true
[ -n "$check" ] || { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 64; }
sp_use "$dir" || { echo "run.sh: $dir is not inside a checkout matching SP_REPO_PATTERN (see config.sh)" >&2; exit 2; }
cd "$SP_ROOT" || exit 2

heavy="$SP_HOOKS_DIR/heavy.sh"
rc=0
# acc <status>: remember the worst result; a real failure beats 75 (no slot), which beats 0.
acc() { case "$1" in 0) ;; 75) [ $rc = 0 ] && rc=75 ;; *) rc=$1 ;; esac; }
lc() { printf '%s' "$1" | tr '[:upper:]_' '[:lower:]-' | sed 's/-cmd$//'; }

# exec_in <project> <KEY> <light|heavy|both> [repo-relative files...]: run the project's command in its dir.
exec_in() {
	local p=$1 key=$2 mode=$3 c d f rel=() r; shift 3
	c=$(sp_get "$p" "$key"); d=$(sp_get "$p" DIR)
	if [ -z "$c" ]; then echo "run.sh: $p: $(lc "$key") not configured (SP_$(sp_upper "$p")_$key is empty)" >&2; return 0; fi
	for f in "$@"; do rel+=("$(sp_rel "$f" "$d")"); done
	(
		cd "$SP_ROOT/$d" || exit 2
		case "$mode" in
			light) bash -c "$c \"\$@\"" _ "${rel[@]}" ;;
			heavy) "$heavy" bash -c "$c \"\$@\"" _ "${rel[@]}" ;;
			both) "$heavy" --both bash -c "$c \"\$@\"" _ "${rel[@]}" ;;
		esac
	) </dev/null # checks never read stdin; the loops that feed project names on it must keep them
	r=$?; acc $r; return $r
}
pre_test() { local c; c=$(sp_get "$1" PRE_TEST_CMD); [ -z "$c" ] || (cd "$SP_ROOT/$(sp_get "$1" DIR)" && bash -c "$c") </dev/null >/dev/null 2>&1 || true; }
projects_or_all() { if [ $# -gt 0 ]; then printf '%s\n' "$@"; else printf '%s\n' $SP_PROJECTS; fi; }
need_projects() { [ -n "$SP_PROJECTS" ] || { echo "run.sh: no projects declared in config.sh (sp_project <name> <dir> [preset])" >&2; exit 0; }; }
known() { [[ " $SP_PROJECTS " == *" $1 "* ]] || { echo "run.sh: unknown project '$1' (projects: ${SP_PROJECTS:-none})" >&2; exit 64; }; }

# by_project <KEY> <mode> <files...>: group files by owning project (code), run each group.
by_project() {
	local key=$1 mode=$2 f p; shift 2
	declare -A groups=()
	for f in "$@"; do
		if p=$(sp_owner "$f" code); then groups[$p]+="$f"$'\n'; else echo "run.sh: $f is not code in any project; skipped" >&2; fi
	done
	for p in $SP_PROJECTS; do
		[ -n "${groups[$p]:-}" ] || continue
		mapfile -t fs < <(printf '%s' "${groups[$p]}")
		[[ $key == TEST_* ]] && pre_test "$p"
		exec_in "$p" "$key" "$mode" "${fs[@]}"
	done
}

docs_gate() {
	local md=() mir=() f out r=0
	for f in "$@"; do case "$f" in *.md) md+=("$f") ;; esac; done
	if [ ${#md[@]} -gt 0 ]; then
		out=$(python3 -I "$SP_HOOKS_DIR/linkcheck.py" "${md[@]}")
		[ -n "$out" ] && { printf 'Broken relative Markdown links:\n%s\n' "$out"; r=1; }
	fi
	if [ -n "$SP_EXTRA_CHECK_CMD" ]; then bash -c "$SP_EXTRA_CHECK_CMD" </dev/null || r=1; fi
	[ -n "$SP_MIRRORED_REGEX" ] && for f in "${md[@]}"; do printf '%s' "$f" | grep -qE -- "$SP_MIRRORED_REGEX" && mir+=("$f"); done
	if [ ${#mir[@]} -gt 0 ] && [ -f "$SP_NAMES_FILE" ]; then
		out=$(grep -H -n -E -f <(grep -v -E '^\s*(#|$)' "$SP_NAMES_FILE") "${mir[@]}" || true)
		[ -n "$out" ] && { printf 'Personal names in issue-mirrored files (roles only):\n%s\n' "$out"; r=1; }
	fi
	[ $r = 0 ] && echo "docs gate passed (${#md[@]} md file(s), ${#mir[@]} mirrored)"
	acc $r
}

case "$check" in
	show)
		for v in $(compgen -v SP_ | sort); do
			case "$v" in SP_GUARD_DENY | SP_GUARD_DENY_TASK) eval "printf '%s=(%s)\n' $v \"\${$v[*]:-}\"" ;; *) printf '%s=%q\n' "$v" "${!v}" ;; esac
		done ;;
	projects)
		for p in $SP_PROJECTS; do printf '%s dir=%s agent=%s red=%s\n' "$p" "$(sp_get "$p" DIR)" "$(sp_get "$p" AGENT)" "$(sp_get "$p" RED)"; done ;;
	owner) for f in "$@"; do printf '%s %s\n' "$(sp_owner "$f" code || echo -)" "$f"; done ;;
	install) need_projects; while read -r p; do known "$p"; exec_in "$p" INSTALL_CMD light; done < <(projects_or_all "$@") ;;
	format) by_project FORMAT_CMD light "$@" ;;
	format-fix) by_project FORMAT_FIX_CMD light "$@" ;;
	lint) by_project LINT_CMD light "$@" ;;
	extra) if [ -n "$SP_EXTRA_CHECK_CMD" ]; then bash -c "$SP_EXTRA_CHECK_CMD"; acc $?; else echo "run.sh: extra not configured (SP_EXTRA_CHECK_CMD is empty)" >&2; fi ;;
	typecheck) need_projects; while read -r p; do known "$p"; exec_in "$p" TYPECHECK_CMD heavy; done < <(projects_or_all "$@") ;;
	test-related) by_project TEST_RELATED_CMD heavy "$@" ;;
	test-file)
		[ $# -eq 1 ] || { echo "usage: run.sh test-file <file>" >&2; exit 64; }
		by_project TEST_FILE_CMD heavy "$1" ;;
	full) need_projects; while read -r p; do known "$p"; pre_test "$p"; exec_in "$p" FULL_CMD both; done < <(projects_or_all "$@") ;;
	docs) docs_gate "$@" ;;
	integrate)
		base=${1:-}; [ -n "$base" ] || { echo "usage: run.sh integrate <base>" >&2; exit 64; }
		git cat-file -e "$base^{commit}" 2>/dev/null || { echo "run.sh: integrate: $base is not a commit" >&2; exit 64; }
		mapfile -t changed < <(git -c core.quotePath=false diff --name-only "$base" HEAD --)
		md=(); declare -A touched=() code=()
		for f in "${changed[@]}"; do
			[ -f "$f" ] || continue
			case "$f" in *.md) md+=("$f"); continue ;; esac
			if p=$(sp_owner "$f"); then touched[$p]=1; else echo "== not in any project (no check): $f"; fi
			if p=$(sp_owner "$f" code); then code[$p]+="$f"$'\n'; fi
		done
		for p in $SP_PROJECTS; do
			[ -n "${touched[$p]:-}" ] || continue
			if [ -n "$(sp_get "$p" FULL_CMD)" ]; then
				echo "== $p: full"; pre_test "$p"; exec_in "$p" FULL_CMD both; echo "== $p: exit $?"
			else
				echo "== $p: typecheck"; exec_in "$p" TYPECHECK_CMD heavy; echo "== $p: exit $?"
				if [ -n "${code[$p]:-}" ]; then
					mapfile -t fs < <(printf '%s' "${code[$p]}")
					echo "== $p: related tests"; pre_test "$p"; exec_in "$p" TEST_RELATED_CMD heavy "${fs[@]}"; echo "== $p: exit $?"
				fi
			fi
		done
		if [ ${#md[@]} -gt 0 ]; then echo "== docs"; docs_gate "${md[@]}"; fi
		[ $rc = 0 ] && echo "== integrate passed" ;;
	*) echo "run.sh: unknown check '$check' (run.sh with no arguments lists them)" >&2; exit 64 ;;
esac
exit $rc
