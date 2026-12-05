#!/usr/bin/env bash
# Usage: ./install.sh [--force] [--dest <dir>]
#        ./install.sh [--force] --project <repo>
#
# User install (default): copies the core into ~/.claude (or --dest): the skill, the three core agents (sp-qa,
# sp-developer, sp-reviewer) and the hooks with their presets and tests. Never touches settings.json: it prints the
# hooks block to merge yourself.
#
# Project install (--project): copies the same core, minus the hook tests, into <repo>/.claude, so the whole team gets
# it from the repository (docs/team-install.md). It merges the hooks into <repo>/.claude/settings.json (with
# $CLAUDE_PROJECT_DIR paths), writes a .gitignore for the per-machine files, and leaves the commit to you.
#
# Either way: existing files that differ are left alone and listed, unless --force, which backs each one up to
# <file>.bak first. config.sh is created from the example only if it's missing; mirrored-names.txt and
# config.local.sh are never written. Nothing under examples/ is installed: copy what you need while tailoring.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
dest="$HOME/.claude" force=0 project="" destset=0
usage() { echo "usage: install.sh [--force] [--dest <dir> | --project <repo>]   (one or the other)" >&2; exit 64; }
while [ $# -gt 0 ]; do
	case "$1" in
		--force) force=1 ;;
		--dest) [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage; dest=$2; destset=1; shift ;;
		--project) [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage; project=$2; shift ;;
		*) usage ;;
	esac
	shift
done
[ -n "$project" ] && [ $destset = 1 ] && usage

for t in jq flock python3 git; do command -v "$t" >/dev/null || echo "warning: $t not found on PATH; the hooks need it" >&2; done

if [ -n "$project" ]; then
	top=$(git -C "$project" rev-parse --show-toplevel 2>/dev/null) || { echo "install.sh: $project is not a git checkout" >&2; exit 2; }
	main=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir)
	[ "$(dirname "$main")" = "$top" ] || echo "warning: $top is a linked worktree; install into the primary clone, where the lead starts" >&2
	dest="$top/.claude"
fi

skipped=()
put() { # <repo-relative source> <dest path>
	local s="$src/$1" d=$2
	mkdir -p "$(dirname "$d")"
	if [ -e "$d" ] && ! cmp -s "$s" "$d"; then
		if [ $force = 1 ]; then cp -p "$d" "$d.bak"; else skipped+=("$d"); return; fi
	fi
	cp -p "$s" "$d"
}

# Only the template's own files: never a config.sh, mirrored-names.txt, .bak or cache someone left in this clone.
files() {
	if git -C "$src" rev-parse --git-dir >/dev/null 2>&1; then
		git -C "$src" ls-files --cached --others --exclude-standard skills agents hooks
	else
		(cd "$src" && find skills agents hooks -type f ! -name config.sh ! -name config.local.sh ! -name mirrored-names.txt \
			! -name '*.bak' ! -path '*/__pycache__/*' -print)
	fi
}
while IFS= read -r f; do
	[ -n "$project" ] && [[ $f == hooks/story-pipeline/tests/* ]] && continue
	put "$f" "$dest/$f"
done < <(files | sort)
h="$dest/hooks/story-pipeline"
if [ ! -e "$h/config.sh" ]; then
	if [ -n "$project" ]; then
		# Each person's clone lives somewhere else: leave the paths to the defaults (or config.local.sh).
		sed -E 's/^(SP_PRIMARY_CLONE|SP_WORKTREES_ROOT)=/# &/' "$h/config.example.sh" >"$h/config.sh"
	else
		cp "$h/config.example.sh" "$h/config.sh"
	fi
fi
chmod +x "$h"/*.sh "$h"/redcheck.py
[ -d "$h/tests" ] && chmod +x "$h"/tests/*.sh

if [ -z "$project" ]; then
	echo "Installed into $dest: skills/story-pipeline, agents/sp-{qa,developer,reviewer}.md, hooks/story-pipeline."
	if [ ${#skipped[@]} -gt 0 ]; then
		echo
		echo "Left alone (they differ from this repo; rerun with --force to replace, keeping a .bak):"
		printf '  %s\n' "${skipped[@]}"
	fi
	cat <<EOF

Next (docs/tailoring.md walks through each step):
  1. Merge the "hooks" block from $src/settings.hooks.json into $dest/settings.json.$(
	[ "$dest" = "$HOME/.claude" ] || printf '\n     Its commands say $HOME/.claude: change them to %s.' "$dest")
  2. Edit $h/config.sh: the repository settings, then one sp_project line per project.
     Check it with: $h/run.sh -C <your clone> projects
  3. Copy any stack or cloud agents you want from $src/examples/agents/ into $dest/agents/.
  4. Run the hook tests: bash $h/tests/run.sh
EOF
	exit 0
fi

# --- Project install: per-machine files stay out of git; hooks go into the repo's settings.json ----------------
# Created once: a team that later shares mirrored-names.txt takes it out, and a rerun mustn't put it back.
[ -e "$h/.gitignore" ] || printf '%s\n' "# Per-machine story-pipeline files (docs/team-install.md)." config.local.sh mirrored-names.txt '*.bak' >"$h/.gitignore"

settings="$dest/settings.json"
add=$(sed 's#\$HOME/\.claude#$CLAUDE_PROJECT_DIR/.claude#g' "$src/settings.hooks.json")
grep -q '[^[:space:]]' "$settings" 2>/dev/null || echo '{}' >"$settings"   # missing, empty or whitespace only
# Append each hook entry unless one of its commands is already registered for that event (so a rerun is a no-op).
merged=$(jq --argjson add "$add" '
	.hooks = (reduce ($add.hooks | keys[]) as $ev (.hooks // {};
		([.[$ev][]?.hooks[]?.command]) as $have
		| .[$ev] = ((.[$ev] // []) + [$add.hooks[$ev][] | select(all(.hooks[].command; . as $c | $have | index([$c]) | not))])))
' "$settings") || { echo "install.sh: $settings is not valid JSON; merge $src/settings.hooks.json by hand" >&2; exit 1; }
printf '%s\n' "$merged" >"$settings"

echo "Installed into $dest: skills/story-pipeline, agents/sp-{qa,developer,reviewer}.md, hooks/story-pipeline,"
echo "and the hooks in $settings."
if [ ${#skipped[@]} -gt 0 ]; then
	echo
	echo "Left alone (they differ from this repo; rerun with --force to replace, keeping a .bak):"
	printf '  %s\n' "${skipped[@]}"
fi
if [ -e "$HOME/.claude/hooks/story-pipeline" ] || [ -e "$HOME/.claude/skills/story-pipeline" ]; then
	cat <<EOF

warning: you also have a user install in ~/.claude. In this repo you'd get both sets of hooks (each check runs twice),
and your personal story-pipeline skill would win over the project's. Remove the user install, or at least its hooks
from ~/.claude/settings.json (docs/team-install.md, "Switching from a user install").
EOF
fi
cat <<EOF

Next (docs/team-install.md, then docs/tailoring.md):
  1. Edit $h/config.sh: the repository settings, then one sp_project line per project.
     Check it with: $h/run.sh -C $top projects
  2. Copy any stack or cloud agents you want from $src/examples/agents/ into $dest/agents/.
  3. Add *.draft.md to the repo's .gitignore (the plan files the lead keeps in each story worktree).
  4. Commit .claude/ in a PR. Teammates get it on their next pull, after accepting the folder trust prompt.
  5. Start the lead in the primary clone ($top), not in the worktrees root.
EOF
