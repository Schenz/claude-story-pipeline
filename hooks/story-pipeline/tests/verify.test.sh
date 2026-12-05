#!/usr/bin/env bash
# Tests for verify.sh: env overrides, verdicts, heavy-slot budget, per-project routing and red mode, against throwaway
# repos whose origin matches the test config (example/app). The config declares an `app` project at the root
# (typescript preset) and an `infra` project in infra/ (aws-cdk preset); a fake pnpm on PATH stands in for the tools.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
V="$here/../verify.sh"
dirs=(); trap 'rm -rf "${dirs[@]}"; kill $(jobs -p) 2>/dev/null' EXIT
mk() { local d; d=$(mktemp -d); dirs+=("$d"); echo "$d"; }
cfgd=$(mk)
mkcfg "$cfgd/config.sh" "sp_project app . typescript" "sp_project infra infra aws-cdk" "SP_EXTRA_CHECK_CMD='pnpm -s check:names'"
export SP_CONFIG="$cfgd/config.sh"

repo=$(mk)
git -C "$repo" init -q; git -C "$repo" remote add origin git@github.com:example/app.git
git -C "$repo" config user.email t@t; git -C "$repo" config user.name t
echo base >"$repo/a.txt"; git -C "$repo" add -A; git -C "$repo" commit -qm base
base=$(git -C "$repo" rev-parse HEAD)
printf '[x](missing.md)\n' >"$repo/doc.md"
git -C "$repo" add -A; git -C "$repo" commit -qm doc
withdoc=$(git -C "$repo" rev-parse HEAD)
in='{"cwd":"/tmp","session_id":"s"}'
dec() { jq -r '.decision // empty' <<<"${1:-{\}}"; }

# --- overrides and verdicts (Markdown only: no tools needed) ---
st=$(mk)
out=$(echo "$in" | SP_STATE=$st SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$base SP_VERIFY_KEY=kk "$V")
eq "root override: blocks" block "$(dec "$out")"
ok "root override: link reason" grep -q 'Broken relative Markdown links' <<<"$out"
eq "key override: counter file" 1 "$(cat "$st/kk.blocks" 2>/dev/null)"
eq "verdict: blocked" blocked "$(cat "$st/kk.verdict" 2>/dev/null)"
echo "$in" | SP_STATE=$st SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$withdoc SP_VERIFY_KEY=kk "$V" >/dev/null
eq "verdict: overwritten with passed" passed "$(cat "$st/kk.verdict" 2>/dev/null)"
st=$(mk); echo 3 >"$st/kg.blocks"
cont='{"cwd":"/tmp","session_id":"s","stop_hook_active":true}'
out=$(echo "$cont" | SP_STATE=$st SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$base SP_VERIFY_KEY=kg "$V")
ok "gave up: note" grep -q 'gave up after 3' <<<"$out"
eq "verdict: gave-up" gave-up "$(cat "$st/kg.verdict" 2>/dev/null)"
out=$(echo "$in" | SP_STATE=$st SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$base SP_VERIFY_KEY=kg "$V")
eq "fresh stop after giving up checks again" block "$(dec "$out")"
eq "fresh stop restarts the count" 1 "$(cat "$st/kg.blocks" 2>/dev/null)"
r0=$(mk); cp -r "$repo/." "$r0/"; echo '{}' >"$r0/c.json"; st=$(mk)
echo "$in" | SP_STATE=$st SP_VERIFY_ROOT=$r0 SP_VERIFY_BASE=$withdoc SP_VERIFY_KEY=kn "$V" >/dev/null
eq "verdict: non-code, non-md change is passed" passed "$(cat "$st/kn.verdict" 2>/dev/null)"
st=$(mk)
out=$(echo "$in" | SP_STATE=$st SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$withdoc "$V"); rc=$?
eq "base override: exit 0, no block" "0:" "$rc:$(dec "$out")"
eq "verdict: passed (default key)" passed "$(cat "$st"/*.verdict 2>/dev/null)"
out=$(echo "$in" | SP_CONFIG=/dev/null SP_STATE=$(mk) SP_VERIFY_ROOT=$repo SP_VERIFY_BASE=$base "$V"); rc=$?
eq "unconfigured repo: silent exit 0" "0:" "$rc:$out"

# --- code checks through the fake pnpm ---
r2=$(mk); cp -r "$repo/." "$r2/"; mkdir "$r2/node_modules"; echo 'export const a = 1;' >"$r2/x.ts"
bin=$(mk); log=$(mk)/calls
printf '#!/bin/sh\necho "$(basename "$PWD") $*" >>"%s"\nexit 0\n' "$log" >"$bin/pnpm"; chmod +x "$bin/pnpm"
: >"$log"
out=$(echo "$in" | PATH="$bin:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc "$V")
ok "app: passes, names each check" grep -q 'sp-verify passed: app format, app lint, app typecheck, app related tests, extra' <<<"$out"
ok "app: files passed to format" grep -q 'exec prettier --check x.ts' "$log"
# Tool output with backslashes reaches the reason intact (no escape processing: `\c` used to cut it off).
bs=$(mk); printf '#!/bin/sh\ncase "$*" in *prettier*) printf "%%s\\n" "C:\\\\code\\\\web\\\\b.ts tab\\\\t end"; exit 1;; esac\nexit 0\n' >"$bs/pnpm"
chmod +x "$bs/pnpm"
out=$(echo "$in" | PATH="$bs:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc "$V")
ru=$(mk); cp -r "$r2/." "$ru/"; echo 'export const b = 1;' >"$ru/café.ts"; : >"$log"
echo "$in" | PATH="$bin:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$ru SP_VERIFY_BASE=$withdoc "$V" >/dev/null
ok "non-ASCII file name is checked" grep -q 'prettier --check café.ts' "$log"
eq "backslashes in tool output kept" 'C:\code\web\b.ts tab\t end' "$(jq -r .reason <<<"$out" | grep -o 'C:.*end')"
# heavy slots all held: heavy checks are skipped with a note, light ones still run
st=$(mk); for i in 0 1; do flock "$st/heavy.$i.lock" sleep 20 & done; sleep 0.5
out=$(echo "$in" | PATH="$bin:$PATH" SP_HEAVY_WAIT=1 SP_STATE=$st SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc "$V")
ok "heavy timeout: note" grep -q 'no check slot free' <<<"$out"
eq "heavy timeout: no decision" "" "$(dec "$out")"
eq "verdict: skipped list" "skipped:app typecheck,app related tests" "$(cat "$st"/*.verdict 2>/dev/null)"
# no budget at all, plus a real failure (the broken link): block, and the reason names the skip
out=$(echo "$in" | PATH="$bin:$PATH" SP_VERIFY_DEADLINE=0 SP_STATE=$st SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$base "$V")
eq "no budget + real failure: block" block "$(dec "$out")"
ok "no budget: skip line in reason" grep -q 'Checks skipped: app typecheck, app related tests' <<<"$out"
kill $(jobs -p) 2>/dev/null; wait 2>/dev/null
# budget already spent: light checks are skipped too, rather than running past the hook's timeout
st=$(mk)
echo "$in" | PATH="$bin:$PATH" SP_VERIFY_DEADLINE=-100 SP_STATE=$st SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc SP_VERIFY_KEY=kb "$V" >/dev/null
ok "no budget: light checks skipped too" grep -q '^skipped:app format,app lint,' "$st/kb.verdict"

# missing deps dir: that project's checks are skipped and named
rn=$(mk); cp -r "$repo/." "$rn/"; echo 'export const a = 1;' >"$rn/x.ts"; st=$(mk)
out=$(echo "$in" | PATH="$bin:$PATH" SP_STATE=$st SP_VERIFY_ROOT=$rn SP_VERIFY_BASE=$withdoc SP_VERIFY_KEY=knm "$V")
ok "no deps dir: note names it" grep -q 'no ./node_modules' <<<"$out"
eq "no deps dir: skipped list" "skipped:app format,app lint,app typecheck,app related tests" "$(cat "$st/knm.verdict" 2>/dev/null)"

# a check exceeding its run cap is a failure, not a skip
slow=$(mk); printf '#!/bin/sh\ncase "$*" in *tsc*) exec sleep 5;; esac\nexit 0\n' >"$slow/pnpm"; chmod +x "$slow/pnpm"
out=$(echo "$in" | PATH="$slow:$PATH" SP_VERIFY_CAP=1 SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc "$V")
eq "cap exceeded: block" block "$(dec "$out")"
ok "cap exceeded: says timed out" grep -q 'timed out after 1s' <<<"$out"

# --- routing: infra/ files go to the infra project, run from infra/ with infra-relative paths ---
r3=$(mk); cp -r "$repo/." "$r3/"; mkdir -p "$r3/node_modules" "$r3/infra/node_modules" "$r3/infra/lib"
echo 'export const i = 1;' >"$r3/infra/lib/s.ts"; : >"$log"
out=$(echo "$in" | PATH="$bin:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r3 SP_VERIFY_BASE=$withdoc "$V")
ok "infra: passes as infra checks" grep -q 'infra format, infra lint, infra typecheck, infra related tests' <<<"$out"
ok "infra: run inside infra/ with relative path" grep -q '^infra exec vitest related --run --passWithNoTests lib/s.ts' "$log"
ok "infra: app checks not run" bash -c '! grep -q "app " <<<"$1"' _ "$out"
# a file the deepest project's CODE_REGEX doesn't match falls back to the next one out
echo '{}' >"$r3/infra/cdk.json"; echo 'x' >"$r3/infra/notes.txt"; : >"$log"
out=$(echo "$in" | PATH="$bin:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r3 SP_VERIFY_BASE=$withdoc "$V")
ok "non-code files ignored" bash -c '! grep -q "cdk.json\|notes.txt" "$1"' _ "$log"
# node_modules files never count
r3b=$(mk); cp -r "$repo/." "$r3b/"; mkdir -p "$r3b/node_modules/pkg"; echo 'x' >"$r3b/node_modules/pkg/i.js"; : >"$log"
printf 'node_modules/\n' >"$r3b/.gitignore"
out=$(echo "$in" | PATH="$bin:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r3b SP_VERIFY_BASE=$withdoc "$V")
eq "deps files: nothing run" 0 "$(wc -c <"$log")"

# --- red mode ---
cat >"$bin/pnpm" <<'FP'
#!/bin/sh
# vitest with a JSON report (red) copies $FAKE_JSON and fails; vitest without one (green) passes.
case "$*" in
	*vitest*--outputFile.json=*) for a in "$@"; do case "$a" in --outputFile.json=*) cp "$FAKE_JSON" "${a#--outputFile.json=}";; esac; done; exit 1 ;;
esac
exit 0
FP
mkdir -p "$r2/shared"; echo 'export const t = 1;' >"$r2/shared/c.test.ts"
red_run() { echo "$in" | PATH="$bin:$PATH" FAKE_JSON=$1 SP_STATE=$(mk) SP_VERIFY_ROOT=${3:-$r2} SP_VERIFY_BASE=$withdoc SP_VERIFY_MODE=red SP_VERIFY_CRITERION=${2-shared/c.test.ts} "$V"; }
good=$(mk)/g.json
printf '{"testResults":[{"name":"%s/shared/c.test.ts","status":"failed","message":"","assertionResults":[{"status":"failed","title":"t","failureMessages":["AssertionError: expected 1 to be 2"]}]}]}\n' "$r2" >"$good"
eq "red: assertion failure is proven red" "" "$(dec "$(red_run "$good")")"
badj=$(mk)/b.json
printf '{"testResults":[{"name":"%s/shared/c.test.ts","status":"failed","message":"Failed to load url ./nope","assertionResults":[]}]}\n' "$r2" >"$badj"
out=$(red_run "$badj")
eq "red: load error blocks" block "$(dec "$out")"
ok "red: load error text" grep -q 'suite failed to load' <<<"$out"
out=$(red_run "$good" "")
ok "red: empty criterion is a problem" grep -q 'red mode without criterion' <<<"$out"
out=$(red_run "$good" "shared/c.test.ts,other/none.test.ts")
ok "red: criterion not in the report" grep -q 'criterion test other/none.test.ts not run' <<<"$out"

# red: runner never wrote its JSON -> "tests did not run" plus the tail of its own output
nojs=$(mk)
printf '#!/bin/sh\ncase "$*" in *vitest*) i=1; while [ $i -le 30 ]; do echo "line $i"; i=$((i+1)); done; echo "Error: startup exploded"; exit 1 ;; esac\nexit 0\n' >"$nojs/pnpm"; chmod +x "$nojs/pnpm"
out=$(echo "$in" | PATH="$nojs:$PATH" SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc SP_VERIFY_MODE=red SP_VERIFY_CRITERION=shared/c.test.ts "$V")
r=$(jq -r .reason <<<"$out")
ok "red no JSON: tests did not run" grep -q 'tests did not run' <<<"$r"
ok "red no JSON: runner tail appended" grep -q 'Error: startup exploded' <<<"$r"
ok "red no JSON: tail is last 20 lines" bash -c 'grep -qx "line 12" <<<"$1" && ! grep -qx "line 11" <<<"$1"' _ "$r"

# red: a criterion test in a RED=0 project (infra) is a problem, not silently green
mkdir -p "$r3/infra/lib"; echo 'export const t = 1;' >"$r3/infra/lib/s.test.ts"
out=$(red_run "$good" "infra/lib/s.test.ts" "$r3")
ok "red: criterion in a RED=0 project" grep -q 'no red adapter' <<<"$out"
# red: criterion owned by a project with no changed code
out=$(red_run "$good" "shared/c.test.ts" "$r3")
ok "red: criterion in an unchanged project" grep -q 'no changed code in project app' <<<"$out"
# red: other projects with changes but no criterion tests run green
r4=$(mk); cp -r "$r2/." "$r4/"; mkdir -p "$r4/infra/node_modules"; echo 'export const i = 1;' >"$r4/infra/i.ts"
sed -i "s#$r2#$r4#" "$good"
eq "red: app red + infra green: passes" "" "$(dec "$(red_run "$good" shared/c.test.ts "$r4")")"
# red: RED_REASON_REGEX extends the accepted reasons
odd=$(mk)/o.json
printf '{"testResults":[{"name":"%s/shared/c.test.ts","status":"failed","message":"","assertionResults":[{"status":"failed","failureMessages":["Check failed: wanted 2"]}]}]}\n' "$r2" >"$odd"
ok "red: unknown reason blocks" grep -q 'wrong failure reason' <<<"$(red_run "$odd")"
mkcfg "$cfgd/rr.sh" "sp_project app . typescript" "SP_APP_RED_REASON_REGEX='^Check failed'"
eq "red: RED_REASON_REGEX accepts it" "" "$(dec "$(echo "$in" | PATH="$bin:$PATH" FAKE_JSON=$odd SP_CONFIG="$cfgd/rr.sh" SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc SP_VERIFY_MODE=red SP_VERIFY_CRITERION=shared/c.test.ts "$V")")"

# --- docs ---
r5=$(mk); cp -r "$repo/." "$r5/"; mkdir -p "$r5/docs/asks"
printf 'Asked Jane Doe.\n' >"$r5/docs/asks/001.md"; printf 'Jane Doe wrote this.\n' >"$r5/notes.md"
printf '# test names\nJane Doe\n' >"$cfgd/names.txt"
mkcfg "$cfgd/mir.sh" "SP_MIRRORED_REGEX='^docs/asks/[0-9]+\.md\$'" "SP_NAMES_FILE='$cfgd/names.txt'"
out=$(echo "$in" | SP_CONFIG="$cfgd/mir.sh" SP_STATE=$(mk) SP_VERIFY_ROOT=$r5 SP_VERIFY_BASE=$withdoc "$V")
eq "mirrored name: block" block "$(dec "$out")"
ok "mirrored name: names the mirrored file only" bash -c 'r=$(jq -r .reason <<<"$1"); grep -q "docs/asks/001.md" <<<"$r" && ! grep -q "notes.md" <<<"$r"' _ "$out"
# no projects declared (the blank core): code is ignored, docs still checked
: >"$log"
out=$(echo "$in" | PATH="$bin:$PATH" SP_CONFIG="$cfgd/mir.sh" SP_STATE=$(mk) SP_VERIFY_ROOT=$r2 SP_VERIFY_BASE=$withdoc "$V")
eq "blank core: code alone is not checked" "" "$out"
summary
