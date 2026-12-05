#!/usr/bin/env bash
# Usage: ./install.sh [--force] [--install-deps] [--dest <dir>]
#        ./install.sh [--force] [--install-deps] --project <repo>
#
# User install (default): copies the core into ~/.claude (or --dest): the story-pipeline, recall and compound skills,
# the three core agents (sp-qa, sp-developer, sp-reviewer) and the hooks with their presets and tests. Never touches
# settings.json: it prints the hooks block to merge yourself.
#
# Project install (--project): copies the same core, minus the hook tests, into <repo>/.claude, so the whole team gets
# it from the repository (docs/team-install.md). It merges the hooks into <repo>/.claude/settings.json (with
# $CLAUDE_PROJECT_DIR paths), writes a .gitignore for the per-machine files, and leaves the commit to you.
#
# Requirements: checks gh (and that it's logged in), git, jq, python3, flock, bash 4.4+, Claude Code and the
# superpowers plugin. Missing packages are installed with apt-get, dnf or brew if you pass --install-deps or answer
# yes at the prompt (only when run from a terminal); otherwise it prints the command.
#
# Upgrades: rerun it from an updated clone of this repo, with the same flags. install-manifest.txt (in the hooks dir)
# records what it last wrote, so files you haven't changed are updated, files the template dropped are removed, and
# files you changed are kept and listed. --force replaces those too, backing each one up to <file>.bak first.
# config.sh is created from the example only if it's missing; mirrored-names.txt and config.local.sh are never
# written. Nothing under examples/ is installed: copy what you need while tailoring.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
dest="$HOME/.claude" force=0 project="" destset=0 deps=ask
usage() { echo "usage: install.sh [--force] [--install-deps] [--dest <dir> | --project <repo>]   (one or the other)" >&2; exit 64; }
while [ $# -gt 0 ]; do
	case "$1" in
		--force) force=1 ;;
		--install-deps) deps=yes ;;
		--dest) [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage; dest=$2; destset=1; shift ;;
		--project) [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage; project=$2; shift ;;
		*) usage ;;
	esac
	shift
done
[ -n "$project" ] && [ $destset = 1 ] && usage
version=$(cat "$src/VERSION" 2>/dev/null || echo unknown)

# --- Requirements ---------------------------------------------------------------------------------------------
min_claude=2.1.336
pm=""
if command -v apt-get >/dev/null; then pm=apt; elif command -v dnf >/dev/null; then pm=dnf; elif command -v brew >/dev/null; then pm=brew; fi
pkg() { # <tool>: its package name for $pm
	case "$pm:$1" in
		*:flock) [ $pm = brew ] && echo flock || echo util-linux ;;
		brew:python3) echo python ;;
		*) echo "$1" ;;
	esac
}
# The hooks run under the first bash on PATH, as this script does (#!/usr/bin/env bash).
if [ "${BASH_VERSINFO[0]}" -lt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 4 ]; }; then
	echo "install.sh: the pipeline needs bash 4.4 or later first on PATH; this is $BASH_VERSION." >&2
	echo "On macOS: brew install bash flock coreutils, put $(brew --prefix 2>/dev/null || echo /opt/homebrew)/bin first on PATH, and rerun." >&2
	exit 1
fi
missing=() notes=()
for t in gh git jq python3 flock; do command -v "$t" >/dev/null || missing+=("$t"); done
if [ ${#missing[@]} -gt 0 ]; then
	pkgs=$(for t in "${missing[@]}"; do pkg "$t"; done | sort -u | tr '\n' ' ')
	case $pm in
		apt) cmd=(apt-get install -y $pkgs) ;;
		dnf) cmd=(dnf install -y $pkgs) ;;
		brew) cmd=(brew install $pkgs) ;;
		*) cmd=() ;;
	esac
	sudo=()
	[ "$pm" != brew ] && [ "$(id -u)" != 0 ] && command -v sudo >/dev/null && sudo=(sudo)
	echo "Missing: ${missing[*]}. The pipeline needs gh (each story starts from a GitHub issue, read and written with gh),"
	echo "git, jq, python3 and flock."
	if [ ${#cmd[@]} -eq 0 ]; then
		echo "  No apt-get, dnf or brew found: install them with your package manager."
	else
		if [ $deps = ask ] && [ -t 0 ]; then
			read -r -p "  Install them now with: ${sudo[*]:+${sudo[*]} }${cmd[*]} ? [y/N] " a
			[[ $a == [yY]* ]] && deps=yes
		fi
		if [ $deps = yes ]; then
			[ $pm = apt ] && { "${sudo[@]}" apt-get update -q || true; }
			"${sudo[@]}" "${cmd[@]}" || echo "  That failed. For gh, see https://github.com/cli/cli#installation" >&2
		else
			echo "  Install them with: ${sudo[*]:+${sudo[*]} }${cmd[*]}   (or rerun with --install-deps)"
		fi
	fi
	still=()
	for t in "${missing[@]}"; do command -v "$t" >/dev/null || still+=("$t"); done
	[ ${#still[@]} -eq 0 ] || notes+=("still missing: ${still[*]}")
	command -v git >/dev/null || { echo "install.sh: git is needed to install" >&2; exit 1; }
fi
if command -v gh >/dev/null && ! gh auth status >/dev/null 2>&1; then notes+=("gh isn't logged in: run gh auth login"); fi
if command -v claude >/dev/null; then
	cv=$(claude --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
	if [ -n "$cv" ] && [ "$(printf '%s\n' "$min_claude" "$cv" | sort -V | head -1)" != "$min_claude" ]; then
		notes+=("Claude Code $cv is older than $min_claude: run claude update")
	fi
else
	notes+=("claude isn't on PATH; the pipeline needs Claude Code $min_claude or later")
fi
grep -qs '"superpowers@' "$HOME/.claude/plugins/installed_plugins.json" ||
	notes+=("the superpowers plugin isn't installed: in Claude Code, run /plugin install superpowers@claude-plugins-official")
for n in "${notes[@]}"; do echo "warning: $n" >&2; done

# --- Where ---------------------------------------------------------------------------------------------------
if [ -n "$project" ]; then
	command -v jq >/dev/null || { echo "install.sh: --project needs jq, to merge the hooks into settings.json" >&2; exit 1; }
	top=$(git -C "$project" rev-parse --show-toplevel 2>/dev/null) || { echo "install.sh: $project is not a git checkout" >&2; exit 2; }
	main=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir)
	[ "$(dirname "$main")" = "$top" ] || echo "warning: $top is a linked worktree; install into the primary clone, where the lead starts" >&2
	dest="$top/.claude"
fi
h="$dest/hooks/story-pipeline"
manifest="$h/install-manifest.txt"

# --- Copy, guided by the manifest ----------------------------------------------------------------------------
blob() { git hash-object "$1"; }
declare -A was=()   # repo-relative path -> blob hash install.sh last wrote there
old_version=""
if [ -f "$manifest" ]; then
	while read -r a b; do
		case $a in '#'*|'') ;; version) old_version=$b ;; source) ;; *) was[$b]=$a ;; esac
	done <"$manifest"
fi
declare -A now=()
added=() updated=() kept=() replaced=() removed=() orphaned=()
put() { # <repo-relative path>
	local f=$1 s="$src/$1" d="$dest/$1" new cur
	new=$(blob "$s")
	mkdir -p "$(dirname "$d")"
	if [ ! -e "$d" ]; then
		cp -p "$s" "$d"; added+=("$f")
	else
		cur=$(blob "$d")
		if [ "$cur" = "$new" ]; then :
		elif [ -n "${was[$f]:-}" ] && [ "$cur" = "${was[$f]}" ]; then
			cp -p "$s" "$d"; updated+=("$f")
		elif [ $force = 1 ]; then
			cp -p "$d" "$d.bak"; cp -p "$s" "$d"; replaced+=("$f")
		else
			kept+=("$f")
			[ -n "${was[$f]:-}" ] && now[$f]=${was[$f]}   # still compared with what we last wrote
			return
		fi
	fi
	now[$f]=$new
}

# Only the template's own files: never a config.sh, mirrored-names.txt, .bak or cache someone left in this clone.
files() {
	if git -C "$src" rev-parse --git-dir >/dev/null 2>&1; then
		git -C "$src" ls-files --cached --others --exclude-standard skills agents hooks
	else
		(cd "$src" && find skills agents hooks -type f ! -name config.sh ! -name config.local.sh ! -name mirrored-names.txt \
			! -name '*.bak' ! -name install-manifest.txt ! -path '*/__pycache__/*' -print)
	fi
}
while IFS= read -r f; do
	[ -f "$src/$f" ] || continue   # deleted in the clone but still in its index
	[ -n "$project" ] && [[ $f == hooks/story-pipeline/tests/* ]] && continue
	put "$f"
done < <(files | sort)

# Files an earlier version installed that the template no longer has: remove them if you never changed them.
for f in "${!was[@]}"; do
	[ -n "${now[$f]:-}" ] && continue
	d="$dest/$f"
	[[ " ${kept[*]} " == *" $f "* ]] && continue
	if [ ! -e "$d" ]; then continue
	elif [ "$(blob "$d")" = "${was[$f]}" ]; then rm -f "$d"; rmdir "$(dirname "$d")" 2>/dev/null || true; removed+=("$f")
	else orphaned+=("$f")
	fi
done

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

srcrev=$(git -C "$src" rev-parse --short HEAD 2>/dev/null || echo -)
{
	echo "# Written by story-pipeline's install.sh: what it last installed here, so a rerun can tell your changes from"
	echo "# upgrades. Don't edit it.$([ -n "$project" ] && echo ' Commit it with the rest of .claude/.')"
	echo "version $version"
	echo "source $srcrev"
	for f in "${!now[@]}"; do echo "${now[$f]} $f"; done | sort -k2
} >"$manifest.tmp"
mv "$manifest.tmp" "$manifest"

# --- Report ----------------------------------------------------------------------------------------------------
list() { # <heading> <files...>
	local head=$1; shift
	[ $# -gt 0 ] || return 0
	echo; echo "$head"; printf '  %s\n' "$@"
}
if [ -z "$old_version" ]; then
	echo "Installed story-pipeline $version into $dest: skills/{story-pipeline,recall,compound},"
	echo "agents/sp-{qa,developer,reviewer}.md, hooks/story-pipeline."
else
	echo "Updated story-pipeline in $dest: $old_version -> $version."
	echo "${#added[@]} added, ${#updated[@]} updated, ${#replaced[@]} replaced, ${#removed[@]} removed, ${#kept[@]} kept."
	[ "$old_version" = "$version" ] || echo "What changed, and any step to do by hand: $src/CHANGELOG.md"
	[ -n "$old_version" ] && [ ${#added[@]} -gt 0 ] && list "Added:" "${added[@]}"
	list "Updated (you hadn't changed them):" "${updated[@]}"
	list "Removed (no longer in the template; you hadn't changed them):" "${removed[@]}"
fi
list "Kept your version (it differs from what install.sh last wrote; compare with $src/<path>, or rerun with --force to replace it, keeping a .bak):" "${kept[@]}"
list "Replaced (your version is in <file>.bak):" "${replaced[@]}"
list "No longer in the template, but you changed them, so they're still there (delete them if unused):" "${orphaned[@]}"
if [ -n "$old_version" ] && [[ " ${updated[*]} ${replaced[*]} " == *" hooks/story-pipeline/config.example.sh "* ]]; then
	echo
	echo "config.example.sh changed: compare it with your config.sh for new settings."
fi

if [ -z "$project" ]; then
	[ -n "$old_version" ] && exit 0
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

shadow=()
for s in story-pipeline recall compound; do [ -e "$HOME/.claude/skills/$s" ] && shadow+=("~/.claude/skills/$s"); done
if [ -e "$HOME/.claude/hooks/story-pipeline" ] || [ ${#shadow[@]} -gt 0 ]; then
	cat <<EOF

warning: you also have a user install in ~/.claude. In this repo you'd get both sets of hooks (each check runs twice),
and a personal skill wins over the project's one of the same name${shadow[*]:+ (${shadow[*]})}. Remove the user
install, or at least its hooks from ~/.claude/settings.json (docs/team-install.md, "Switching from a user install").
EOF
fi
if [ -n "$old_version" ]; then
	echo
	echo "Review the changes with git -C $top diff -- .claude, then commit them in a PR."
	exit 0
fi
cat <<EOF

The hooks are in $settings.
Next (docs/team-install.md, then docs/tailoring.md):
  1. Edit $h/config.sh: the repository settings, then one sp_project line per project.
     Check it with: $h/run.sh -C $top projects
  2. Copy any stack or cloud agents you want from $src/examples/agents/ into $dest/agents/.
  3. Add *.draft.md to the repo's .gitignore (the plan files the lead keeps in each story worktree).
  4. Commit .claude/ in a PR. Teammates get it on their next pull, after accepting the folder trust prompt.
  5. Start the lead in the primary clone ($top), not in the worktrees root.
EOF
