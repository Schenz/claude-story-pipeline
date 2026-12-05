#!/usr/bin/env bash
# Tests for run.sh: files routed to their project and run from its dir, per-project and all-project checks, exit
# codes, `integrate`, the docs gate, and the blank core. Commands are fakes that log what they were given.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
R="$here/../run.sh"
dirs=(); trap 'rm -rf "${dirs[@]}"' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }
repo=$(mk)
git -C "$repo" init -q; git -C "$repo" remote add origin git@github.com:example/app.git
git -C "$repo" config user.email t@t; git -C "$repo" config user.name t
mkdir -p "$repo/api/src" "$repo/src" "$repo/docs/asks"; : >"$repo/README.md"
git -C "$repo" add -A; git -C "$repo" commit -qm base --allow-empty; base=$(git -C "$repo" rev-parse HEAD)
log=$(mk)/log; cfgd=$(mk)
# L <tag>: a command that logs "<tag> <cwd basename> <args...>"
L() { printf "f() { echo \"%s \$(basename \"\$PWD\") \$*\" >>%s; }; f" "$1" "$log"; }
mkcfg "$cfgd/config.sh" \
	"sp_project web ." "SP_WEB_CODE_REGEX='\.ts\$'" "SP_WEB_FORMAT_CMD='$(L fmt)'" "SP_WEB_TYPECHECK_CMD='$(L tc)'" \
	"SP_WEB_TEST_RELATED_CMD='f() { echo \"rel \$*\" >>$log; return 3; }; f'" "SP_WEB_FULL_CMD='$(L full)'" \
	"sp_project api api" "SP_API_CODE_REGEX='\.cs\$'" "SP_API_FORMAT_CMD='$(L fmt)'" "SP_API_TYPECHECK_CMD='$(L tc)'" \
	"SP_API_TEST_RELATED_CMD='$(L rel)'" "SP_API_TEST_FILE_CMD='$(L one)'" "SP_API_AGENT=sp-cs-developer" "SP_API_RED=0" \
	"SP_MIRRORED_REGEX='^docs/asks/'" "SP_NAMES_FILE='$cfgd/names.txt'"
printf 'Jane Doe\n' >"$cfgd/names.txt"
export SP_CONFIG="$cfgd/config.sh" SP_STATE; SP_STATE=$(mk)
lines() { sort "$log" | tr '\n' ';'; }

: >"$log"; "$R" -C "$repo" format src/a.ts api/src/B.cs "src/c d.ts" README.md 2>/dev/null
eq "format: grouped by project, run in its dir, relative paths" "fmt api src/B.cs;fmt $(basename "$repo") src/a.ts src/c d.ts;" "$(lines)"
err=$("$R" -C "$repo" format README.md 2>&1 >/dev/null)
ok "format: non-code file reported, skipped" grep -q 'README.md is not code in any project' <<<"$err"
: >"$log"; err=$("$R" -C "$repo" lint src/a.ts 2>&1); rc=$?
eq "unconfigured check: exit 0" 0 $rc
ok "unconfigured check: says so" grep -q 'web: lint not configured (SP_WEB_LINT_CMD is empty)' <<<"$err"
: >"$log"; "$R" -C "$repo" typecheck
eq "typecheck: every project" "tc api ;tc $(basename "$repo") ;" "$(lines)"
: >"$log"; "$R" -C "$repo/api/src" typecheck api
eq "typecheck <project>: just that one, from any subdir" "tc api ;" "$(lines)"
"$R" -C "$repo" typecheck nope 2>/dev/null; eq "unknown project: exit 64" 64 $?
: >"$log"; "$R" -C "$repo" test-related src/a.ts api/src/B.cs; rc=$?
eq "test-related: failure status wins" 3 $rc
eq "test-related: both projects ran" "rel api src/B.cs;rel src/a.ts;" "$(lines)"
: >"$log"; "$R" -C "$repo" test-file api/src/BTests.cs
eq "test-file: owner's command, relative path" "one api src/BTests.cs;" "$(lines)"
out=$("$R" -C "$repo" projects)
ok "projects: lists agent and red" grep -q '^api dir=api agent=sp-cs-developer red=0$' <<<"$out"
ok "projects: defaults" grep -q '^web dir=. agent=sp-developer red=0$' <<<"$out"
eq "owner" "api api/src/B.cs;- README.md;" "$("$R" -C "$repo" owner api/src/B.cs README.md | tr '\n' ';')"
"$R" -C "$(mk)" typecheck 2>/dev/null; eq "not a checkout: exit 2" 2 $?
ok "show prints project keys" grep -q "^SP_API_AGENT=sp-cs-developer$" <<<"$("$R" -C "$repo" show)"

# integrate: full where FULL_CMD is set, typecheck + related tests where it isn't, docs for changed .md
echo 'x' >"$repo/src/a.ts"; echo 'x' >"$repo/api/src/B.cs"; echo 'x' >"$repo/api/app.json"
printf '[ok](../../README.md)\n' >"$repo/docs/asks/1.md"
git -C "$repo" add -A; git -C "$repo" commit -qm change
: >"$log"; out=$("$R" -C "$repo" integrate "$base"); rc=$?
eq "integrate: exit 0" 0 $rc
eq "integrate: commands" "full $(basename "$repo") ;rel api src/B.cs;tc api ;" "$(lines)"
ok "integrate: docs gate ran" grep -q 'docs gate passed (1 md file(s), 1 mirrored)' <<<"$out"
ok "integrate: says passed" grep -q '== integrate passed' <<<"$out"
"$R" -C "$repo" integrate 2>/dev/null; eq "integrate without base: 64" 64 $?

# docs gate
out=$("$R" -C "$repo" docs docs/asks/1.md); eq "docs: clean passes" 0 $?
printf '[bad](missing.md)\nJane Doe\n' >"$repo/docs/asks/2.md"
out=$("$R" -C "$repo" docs docs/asks/2.md); rc=$?
eq "docs: failures exit 1" 1 $rc
ok "docs: broken link reported" grep -q 'missing.md' <<<"$out"
ok "docs: mirrored name reported" grep -q 'docs/asks/2.md:2:Jane Doe' <<<"$out"

# blank core: no projects
mkcfg "$cfgd/blank.sh"
err=$(SP_CONFIG="$cfgd/blank.sh" "$R" -C "$repo" typecheck 2>&1); rc=$?
eq "blank core: exit 0" 0 $rc
ok "blank core: says no projects" grep -q 'no projects declared' <<<"$err"

# A command that reads stdin must not eat the list of projects still to run.
cp "$cfgd/config.sh" "$cfgd/stdin.sh"
printf '%s\n' "SP_WEB_INSTALL_CMD='cat >/dev/null'" "SP_API_INSTALL_CMD='$(L inst)'" >>"$cfgd/stdin.sh"
: >"$log"; SP_CONFIG="$cfgd/stdin.sh" "$R" -C "$repo" install
eq "install: a stdin-reading command doesn't skip the next project" "inst api ;" "$(lines)"
summary
