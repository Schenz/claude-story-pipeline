#!/usr/bin/env bash
# Tests for install.sh: the user install into --dest, and the project install into a repo's .claude/.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
repo=$(cd "$here/../../.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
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
echo "# mine" >>"$tmp/user/agents/sp-qa.md"
inst --dest "$tmp/user"
ok "changed file left alone" grep -q '^# mine' "$tmp/user/agents/sp-qa.md"
ok "and listed" grep -q 'sp-qa.md' "$tmp/out"
inst --force --dest "$tmp/user"
ok "--force replaces" sh -c "! grep -q '^# mine' '$tmp/user/agents/sp-qa.md'"
ok "--force keeps a .bak" grep -q '^# mine' "$tmp/user/agents/sp-qa.md.bak"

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
eq "rerun adds nothing" 2 "$(jq '.hooks.Stop|length' "$s")"
eq "rerun: one SessionStart" 1 "$(jq '.hooks.SessionStart|length' "$s")"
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
ok "not a checkout: exit 2" sh -c "! bash '$repo/install.sh' --project '$tmp/home' >/dev/null 2>&1"
summary
