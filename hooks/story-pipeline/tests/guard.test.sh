#!/usr/bin/env bash
# Tests for guard.sh: staged drafts (including `git -C <path> commit` from a cwd outside the repo), git clean -x,
# protected-branch pushes, preset deny patterns anywhere (deploys) and in task worktrees (dependency changes).
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
G="$here/../guard.sh"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }
mkrepo() { # <origin>
	local r; r=$(mk)
	git -C "$r" init -q; git -C "$r" remote add origin "$1"
	git -C "$r" config user.email t@t; git -C "$r" config user.name t
	echo a >"$r/a.txt"; git -C "$r" add -A; git -C "$r" commit -qm base; echo "$r"
}
wroot=$(mk); cfgd=$(mk)
mkcfg "$cfgd/config.sh" "SP_WORKTREES_ROOT='$wroot'" "SP_PROTECTED_BRANCHES='main develop'" \
	"sp_project app . typescript" "sp_project api api csharp" "sp_project infra infra terraform" \
	"sp_guard_deny '(^|[[:space:]])kubectl[[:space:]]+apply([[:space:]]|\$)'"
export SP_CONFIG="$cfgd/config.sh"
run() { jq -nc --arg c "$1" --arg d "$2" '{tool_input:{command:$c},cwd:$d}' | SP_STATE=$(mk) "$G"; }
dec() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$1"; }
draft=notes.draft.md

# --- drafts ---
app=$(mkrepo git@github.com:example/app.git)
echo d >"$app/$draft"; git -C "$app" add -f "$draft"
eq "-C commit with staged draft is denied" deny "$(dec "$(run "git -C $app commit -m x" /tmp)")"
eq "-C double-quoted path denied" deny "$(dec "$(run "git -C \"$app\" commit -m x" /tmp)")"
eq "-C single-quoted path denied" deny "$(dec "$(run "git -C '$app' commit -m x" /tmp)")"
eq "-C with -c option before commit denied" deny "$(dec "$(run "git -C $app -c user.name=a commit -m x" /tmp)")"
eq "cwd commit unchanged" deny "$(dec "$(run "git commit -m x" "$app")")"
git -C "$app" restore --staged "$draft"
eq "-C commit without draft allowed" "" "$(run "git -C $app commit -m x" /tmp)"
eq "git add draft denied" deny "$(dec "$(run "git -C $app add notes.draft.md" /tmp)")"
other=$(mkrepo git@github.com:someone/else.git)
echo d >"$other/$draft"; git -C "$other" add -f "$draft"
eq "unconfigured repo ignored" "" "$(run "git -C $other commit -m x" /tmp)"
eq "unconfigured repo: push main ignored" "" "$(run "git push origin main" "$other")"
eq "unconfigured repo: deploy ignored" "" "$(run "terraform apply" "$other")"
eq "no config at all: nothing denied" "" "$(jq -nc --arg c "git -C $app clean -fdx" '{tool_input:{command:$c},cwd:"/tmp"}' | SP_CONFIG=/dev/null SP_STATE=$(mk) "$G")"

# --- git clean -x and protected pushes ---
eq "git clean -fdx denied" deny "$(dec "$(run "git clean -fdx" "$app")")"
eq "git clean -n allowed" "" "$(run "git clean -n" "$app")"
eq "push main denied" deny "$(dec "$(run "git push origin main" "$app")")"
eq "push second protected branch denied" deny "$(dec "$(run "git -C $app push origin HEAD:develop" /tmp)")"
eq "push feature branch allowed" "" "$(run "git push -u origin feat/1-x" "$app")"
eq "push main-like name allowed" "" "$(run "git push origin main-fix" "$app")"
pp=$(mkrepo git@github.com:example/app.git); git -C "$pp" branch -qM main
eq "bare push on main denied" deny "$(dec "$(run "git push" "$pp")")"
eq "push origin on main denied" deny "$(dec "$(run "git push origin" "$pp")")"
eq "push -u origin HEAD on main denied" deny "$(dec "$(run "git push -u origin HEAD" "$pp")")"
eq "bare -C push on main denied" deny "$(dec "$(run "git -C $pp push" /tmp)")"
eq "git -c x=y clean -fdx denied" deny "$(dec "$(run "git -c core.x=y clean -fdx" "$app")")"
eq "commit message mentioning git clean -x allowed" "" "$(run 'git commit -m "docs: avoid git clean -x"' "$app")"
eq "force push +main denied" deny "$(dec "$(run "git push -f origin +main" "$app")")"
eq "force push +refs/heads/main denied" deny "$(dec "$(run "git push origin +refs/heads/main" "$app")")"
eq "tags-only push on main allowed" "" "$(run "git push origin --tags" "$pp")"
eq "--follow-tags on main denied" deny "$(dec "$(run "git push --follow-tags" "$pp")")"
git -C "$pp" switch -qc feat/2-y
eq "bare push on a feature branch allowed" "" "$(run "git push" "$pp")"
eq "HEAD:feature from a feature branch allowed" "" "$(run "git push origin HEAD:feat/2-y" "$pp")"

# --- SP_GUARD_DENY: anywhere in a configured checkout ---
eq "terraform apply denied" deny "$(dec "$(run "terraform apply" "$app")")"
eq "terraform -chdir apply denied" deny "$(dec "$(run "terraform -chdir=infra apply -auto-approve" "$app")")"
eq "tofu destroy denied" deny "$(dec "$(run "cd infra && tofu destroy" "$app")")"
eq "terraform plan allowed" "" "$(run "terraform plan" "$app")"
eq "config's own pattern denied" deny "$(dec "$(run "kubectl apply -f x.yaml" "$app")")"
ok "deny message quotes the command" grep -q 'terraform apply' <<<"$(run "terraform apply" "$app")"
eq "deploy via -C path from outside denied" deny "$(dec "$(run "git -C $app status; terraform apply" /tmp)")"
eq "git commit message mentioning apply allowed" "" "$(run "git commit -m \"docs

never run terraform apply here\"" "$app")"

# --- SP_GUARD_DENY_TASK: dependency changes in task worktrees ---
tw="$wroot/story-1--t2"; tr="$wroot/story-1--t2-r1"; sw="$wroot/story-1"
mkdir -p "$tw/sub" "$tr" "$sw"
for c in "pnpm install" "pnpm i" "pnpm add x" "pnpm -C web install" "pnpm update" "pnpm rm x" "npm ci" "npm i x" \
	"npm --prefix web install" "yarn add x" "yarn" "bun install" "timeout 60 pnpm install" "env CI=1 pnpm add x" \
	"$here/../heavy.sh pnpm install" "dotnet add package Foo" "dotnet add src/a.csproj package Foo" "dotnet restore"; do
	eq "$c denied" deny "$(dec "$(run "$c" "$tw")")"
done
eq "install in task worktree subdir denied" deny "$(dec "$(run "pnpm install" "$tw/sub")")"
eq "install in -r<n> worktree denied" deny "$(dec "$(run "pnpm install" "$tr")")"
eq "cd taskwt && install denied from elsewhere" deny "$(dec "$(run "cd $tw && pnpm install" /tmp)")"
eq "install after ; denied" deny "$(dec "$(run "echo a; npm install" "$tw")")"
ok "task message says blocked and names run.sh" bash -c 'grep -q "status: blocked" <<<"$1" && grep -q "run.sh -C" <<<"$1"' _ "$(run "pnpm install" "$tw")"
for c in "pnpm exec eslint x" "pnpm -s typecheck" "yarn test" "pnpm exec prettier --check install.ts" "dotnet build" "dotnet test" 'pnpm exec vitest run src/cart.test.ts -t "can add items"' "command -v yarn"; do
	eq "$c allowed" "" "$(run "$c" "$tw")"
done
eq "run.sh install allowed (the lead)" "" "$(run "$here/../run.sh -C $tw install" /tmp)"
eq "install in story worktree (no --t) allowed" "" "$(run "pnpm install" "$sw")"
eq "install in the primary clone allowed" "" "$(run "pnpm install" "$app")"
eq "git commit body mentioning pnpm install allowed" "" "$(run "git commit -m \"fix

pnpm install is denied now\"" "$tw")"
eq "non-git multi-line: install on line 2 denied" deny "$(dec "$(run "echo a
pnpm install" "$tw")")"
alt=$(mk)/other.worktrees/s--t1; mkdir -p "$alt"
eq "any *.worktrees/<name>--t<n> counts in a configured repo" deny "$(dec "$(run "cd $alt && pnpm install" "$app")")"
# a config with no projects has no task patterns
mkcfg "$cfgd/blank.sh" "SP_WORKTREES_ROOT='$wroot'"
eq "blank core: installs allowed" "" "$(jq -nc --arg c "pnpm install" --arg d "$tw" '{tool_input:{command:$c},cwd:$d}' | SP_CONFIG="$cfgd/blank.sh" SP_STATE=$(mk) "$G")"
summary
