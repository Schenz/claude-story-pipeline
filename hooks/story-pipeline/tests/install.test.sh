#!/usr/bin/env bash
# Tests for install.sh: the user install into --dest, and the project install into a repo's .claude/.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
repo=$(cd "$here/../../.." && pwd)
# An installed copy (~/.claude/hooks/...) has no install.sh above it: these tests only run in the template clone.
[ -f "$repo/install.sh" ] || { echo "  skip (no install.sh here; run this from the template clone)"; exit 0; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
# Fake gh and claude first on PATH: no network, and the requirement checks see what each test sets.
fake="$tmp/fake"; mkdir -p "$fake"
printf '%s\n' '#!/bin/sh' 'exit "${FAKE_GH_RC:-0}"' >"$fake/gh"
printf '%s\n' '#!/bin/sh' 'echo "${FAKE_CLAUDE_VERSION:-9.0.0} (Claude Code)"' >"$fake/claude"
chmod +x "$fake/gh" "$fake/claude"
export PATH="$fake:$PATH"
inst() { bash "$repo/install.sh" "$@" >"$tmp/out" 2>&1; }

# --- user install --------------------------------------------------------------------------------------------
ok "user install runs" inst --dest "$tmp/user"
ok "skill copied" test -f "$tmp/user/skills/story-pipeline/SKILL.md"
ok "core agent copied" test -f "$tmp/user/agents/sp-developer.md"
ok "tests copied" test -f "$tmp/user/hooks/story-pipeline/tests/run.sh"
ok "config.sh created" test -f "$tmp/user/hooks/story-pipeline/config.sh"
ok "user config keeps the clone path" grep -q '^SP_PRIMARY_CLONE=' "$tmp/user/hooks/story-pipeline/config.sh"
ok "settings.json untouched" test ! -e "$tmp/user/settings.json"
ok "no examples installed" test ! -e "$tmp/user/agents/sp-ts-developer.md"
ok "recall skill copied" test -f "$tmp/user/skills/recall/SKILL.md"
ok "compound skill copied" test -f "$tmp/user/skills/compound/SKILL.md"
m="$tmp/user/hooks/story-pipeline/install-manifest.txt"
eq "manifest records the version" "version $(cat "$repo/VERSION")" "$(grep '^version ' "$m")"
eq "manifest records the skill's blob" "$(git hash-object "$repo/skills/recall/SKILL.md")" "$(awk '$2=="skills/recall/SKILL.md"{print $1}' "$m")"
ok "manifest leaves out config.sh" sh -c "! grep -q ' hooks/story-pipeline/config.sh\$' '$m'"
ok "warns without superpowers" grep -q 'superpowers plugin' "$tmp/out"
echo "# mine" >>"$tmp/user/agents/sp-qa.md"
inst --dest "$tmp/user"
ok "changed file left alone" grep -q '^# mine' "$tmp/user/agents/sp-qa.md"
ok "and listed" grep -q 'sp-qa.md' "$tmp/out"
inst --force --dest "$tmp/user"
ok "--force replaces" sh -c "! grep -q '^# mine' '$tmp/user/agents/sp-qa.md'"
ok "--force keeps a .bak" grep -q '^# mine' "$tmp/user/agents/sp-qa.md.bak"

# --- upgrades: a newer template over an older install ---------------------------------------------------------
u="$tmp/up-dest"; inst --dest "$u"
echo "# mine" >>"$u/agents/sp-qa.md"
echo "# mine" >>"$u/skills/compound/SKILL.md"
up="$tmp/up"; cp -r "$repo" "$up"
echo 9.9.9 >"$up/VERSION"
echo "# new upstream line" >>"$up/agents/sp-reviewer.md"
echo "# upstream change" >>"$up/agents/sp-qa.md"
rm "$up/agents/sp-developer.md"; rm -r "$up/skills/compound"
echo x >"$up/skills/recall/extra.md"
up_inst() { bash "$up/install.sh" "$@" >"$tmp/out" 2>&1; }
# listed <heading regex> <path>: the path is in the list under that heading in the last output.
listed() { awk -v h="$1" -v p="  $2" '$0 ~ h {on=1; next} on && !/^  / {on=0} on && $0 == p {f=1} END {exit !f}' "$tmp/out"; }
ok "upgrade runs" up_inst --dest "$u"
ok "says which versions" grep -q "$(cat "$repo/VERSION") -> 9.9.9" "$tmp/out"
ok "unchanged file updated without --force" grep -q 'new upstream line' "$u/agents/sp-reviewer.md"
ok "and listed as updated" listed '^Updated' agents/sp-reviewer.md
ok "new file added" test -f "$u/skills/recall/extra.md"
ok "dropped file removed" test ! -e "$u/agents/sp-developer.md"
ok "your change kept" grep -q '^# mine' "$u/agents/sp-qa.md"
ok "upstream change not forced in" sh -c "! grep -q 'upstream change' '$u/agents/sp-qa.md'"
ok "kept file listed" listed '^Kept your version' agents/sp-qa.md
ok "dropped but changed file left in place" grep -q '^# mine' "$u/skills/compound/SKILL.md"
ok "and listed" listed '^No longer in the template' skills/compound/SKILL.md
um="$u/hooks/story-pipeline/install-manifest.txt"
eq "manifest has the new version" "version 9.9.9" "$(grep '^version ' "$um")"
ok "manifest drops the removed file" sh -c "! grep -q ' agents/sp-developer.md\$' '$um'"
eq "kept file still compared with the old install" "$(git hash-object "$repo/agents/sp-qa.md")" "$(awk '$2=="agents/sp-qa.md"{print $1}' "$um")"
up_inst --dest "$u"
ok "rerun: nothing updated" grep -q '0 added, 0 updated, 0 replaced, 0 removed, 1 kept' "$tmp/out"
up_inst --force --dest "$u"
ok "--force takes the upstream version" grep -q 'upstream change' "$u/agents/sp-qa.md"
ok "and backs yours up" grep -q '^# mine' "$u/agents/sp-qa.md.bak"
eq "manifest now has the upstream blob" "$(git hash-object "$up/agents/sp-qa.md")" "$(awk '$2=="agents/sp-qa.md"{print $1}' "$um")"

# --- requirements ------------------------------------------------------------------------------------------------
FAKE_GH_RC=1 inst --dest "$tmp/r"
ok "gh logged out: warns" grep -q "gh isn't logged in" "$tmp/out"
FAKE_CLAUDE_VERSION=2.1.100 inst --dest "$tmp/r"
ok "old Claude Code: warns" grep -q 'Claude Code 2.1.100 is older than' "$tmp/out"
mkdir -p "$HOME/.claude/plugins"; echo '{"plugins":{"superpowers@claude-plugins-official":[]}}' >"$HOME/.claude/plugins/installed_plugins.json"
inst --dest "$tmp/r"
ok "superpowers installed: no warning" sh -c "! grep -q 'superpowers plugin' '$tmp/out'"
# A PATH with everything except gh, a package manager that logs, and no sudo.
rb="$tmp/rbin"; mkdir -p "$rb"
IFS=: read -ra pdirs <<<"$PATH"
for d in "${pdirs[@]}"; do
	[ "$d" = "$fake" ] && continue
	for f in "$d"/*; do
		n=${f##*/}
		# Never link a name this test writes a fake for: writing to a link would overwrite the real tool.
		case $n in gh|claude|apt-get|dnf|brew|sudo) continue ;; esac
		[ -x "$f" ] && [ ! -d "$f" ] && [ ! -e "$rb/$n" ] && ln -s "$f" "$rb/$n"
	done
done
for n in claude apt-get; do [ ! -L "$rb/$n" ] || { echo "  FAIL $rb/$n is a link"; exit 1; }; done
cp "$fake/claude" "$rb/claude"
printf '%s\n' '#!/bin/sh' "echo \"\$*\" >>'$tmp/apt.log'" >"$rb/apt-get"; chmod +x "$rb/apt-get"
env PATH="$rb" bash "$repo/install.sh" --dest "$tmp/r" >"$tmp/out" 2>&1
ok "missing gh named" grep -q '^Missing: gh\.' "$tmp/out"
ok "and the command to install it" grep -q 'apt-get install -y gh' "$tmp/out"
ok "nothing installed without asking" test ! -e "$tmp/apt.log"
env PATH="$rb" bash "$repo/install.sh" --install-deps --dest "$tmp/r" >"$tmp/out" 2>&1
ok "--install-deps runs the package manager" grep -qx 'install -y gh' "$tmp/apt.log"
ok "and says what's still missing" grep -q 'still missing: gh' "$tmp/out"

# --- project install -----------------------------------------------------------------------------------------
p="$tmp/app"; git init -q "$p"
printf '%s\n' '{"permissions":{"allow":["Bash(ls)"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine.sh"}]}]}}' >"$tmp/s.json"
mkdir -p "$p/.claude"; cp "$tmp/s.json" "$p/.claude/settings.json"
ok "project install runs" inst --project "$p"
c="$p/.claude"
ok "skill in the repo" test -f "$c/skills/story-pipeline/SKILL.md"
ok "agents in the repo" test -f "$c/agents/sp-qa.md"
ok "hooks in the repo" test -x "$c/hooks/story-pipeline/verify.sh"
ok "presets in the repo" test -f "$c/hooks/story-pipeline/presets/typescript.sh"
ok "no hook tests in the repo" test ! -e "$c/hooks/story-pipeline/tests"
ok "knowledge skills in the repo" test -f "$c/skills/recall/SKILL.md"
ok "manifest in the repo" test -f "$c/hooks/story-pipeline/install-manifest.txt"
ok "manifest has no test files" sh -c "! grep -q ' hooks/story-pipeline/tests/' '$c/hooks/story-pipeline/install-manifest.txt'"
ok "config.sh created" test -f "$c/hooks/story-pipeline/config.sh"
ok "clone paths commented out" sh -c "! grep -qE '^(SP_PRIMARY_CLONE|SP_WORKTREES_ROOT)=' '$c/hooks/story-pipeline/config.sh'"
ok "local files gitignored" grep -qx 'config.local.sh' "$c/hooks/story-pipeline/.gitignore"
ok "names file gitignored" grep -qx 'mirrored-names.txt' "$c/hooks/story-pipeline/.gitignore"
s="$c/settings.json"
eq "existing keys kept" 'Bash(ls)' "$(jq -r '.permissions.allow[0]' "$s")"
eq "existing hook kept first" mine.sh "$(jq -r '.hooks.Stop[0].hooks[0].command' "$s")"
eq "verify hook added" '"$CLAUDE_PROJECT_DIR/.claude/hooks/story-pipeline/verify.sh"' "$(jq -r '.hooks.Stop[1].hooks[0].command' "$s")"
eq "all four events" "PreToolUse SessionStart Stop SubagentStop" "$(jq -r '.hooks|keys|join(" ")' "$s")"
eq "guard keeps its matcher" Bash "$(jq -r '.hooks.PreToolUse[0].matcher' "$s")"
eq "single-command hook registered" 'python3 "$CLAUDE_PROJECT_DIR/.claude/hooks/story-pipeline/single-command.py"' \
	"$(jq -r '.hooks.PreToolUse[0].hooks[1].command' "$s")"
ok "no \$HOME paths" sh -c "! grep -q 'HOME/.claude' '$s'"
inst --project "$p"
ok "rerun says to review and commit" grep -q 'diff -- .claude' "$tmp/out"
eq "rerun adds nothing" 2 "$(jq '.hooks.Stop|length' "$s")"
eq "rerun: one SessionStart" 1 "$(jq '.hooks.SessionStart|length' "$s")"
printf '%s\n' config.local.sh >"$c/hooks/story-pipeline/.gitignore"
inst --project "$p"
eq "rerun keeps an edited .gitignore" config.local.sh "$(cat "$c/hooks/story-pipeline/.gitignore")"
inst --dest "$tmp/x" --project "$p"; eq "--dest with --project: usage" 64 $?
ok "no user-install warning without one" sh -c "! grep -q 'also have a user install' '$tmp/out'"
mkdir -p "$HOME/.claude/hooks/story-pipeline"
inst --project "$p"
ok "warns about a user install" grep -q 'also have a user install' "$tmp/out"
# The installed hooks find the committed config and the local overrides.
git -C "$p" remote add origin https://github.com/example/app.git
printf '%s\n' "SP_REPO_PATTERN='example/app'" 'sp_project app . typescript' >"$c/hooks/story-pipeline/config.sh"
echo 'SP_HEAVY_SLOTS=7' >"$c/hooks/story-pipeline/config.local.sh"
out=$(env -u SP_CONFIG "$c/hooks/story-pipeline/run.sh" -C "$p" show)
ok "show: local override read" grep -q 'SP_HEAVY_SLOTS=7' <<<"$out"
ok "show: clone derived" grep -q "SP_PRIMARY_CLONE=$p\$" <<<"$out"
ok "show: worktrees root derived" grep -q "SP_WORKTREES_ROOT=$p.worktrees\$" <<<"$out"

inst --project --force "$p"; eq "--project needs a path, not a flag" 64 $?

# Personal files left in the template clone (gitignored there) are never copied.
tpl="$tmp/tpl"; cp -r "$repo" "$tpl"
echo 'SP_PRIMARY_CLONE=/home/alice/src/x' >"$tpl/hooks/story-pipeline/config.sh"
echo 'Alice Example' >"$tpl/hooks/story-pipeline/mirrored-names.txt"
q="$tmp/q"; git init -q "$q"
bash "$tpl/install.sh" --project "$q" >/dev/null 2>&1
ok "template's own config.sh not copied" sh -c "! grep -q alice '$q/.claude/hooks/story-pipeline/config.sh'"
ok "template's names file not copied" test ! -e "$q/.claude/hooks/story-pipeline/mirrored-names.txt"
printf '  \n' >"$q/.claude/settings.json"
bash "$tpl/install.sh" --project "$q" >/dev/null 2>&1
eq "whitespace-only settings.json gets the hooks" 4 "$(jq '.hooks|length' "$q/.claude/settings.json")"
ok "not a checkout: exit 2" sh -c "! bash '$repo/install.sh' --project '$tmp/home' >/dev/null 2>&1"
summary
