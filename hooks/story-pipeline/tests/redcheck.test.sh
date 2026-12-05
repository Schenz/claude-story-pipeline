#!/usr/bin/env bash
# Tests for redcheck.py using real vitest JSON fixtures with names rewritten by jq into a temp dir.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
R="$here/../redcheck.py"; F="$here/fixtures"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
rn() { jq --arg n "/repo/$2" '.testResults[].name=$n' "$F/vitest-$1.json" > "$T/$1.json"; }   # rn <fixture> <name>
run() { out=$(python3 -I "$R" "$@"); rc=$?; }

rn assertion a.test.ts; run "$T/assertion.json" --criterion a.test.ts; eq "assertion counts as red" 0 $rc
rn notimpl a.test.ts; run "$T/notimpl.json" --criterion a.test.ts; eq "not implemented counts as red" 0 $rc
rn loaderror a.test.ts; run "$T/loaderror.json" --criterion a.test.ts
eq "load error rejected (exit)" 1 $rc; ok "load error message" grep -q 'suite failed to load' <<<"$out"
rn typeerror a.test.ts; run "$T/typeerror.json" --criterion a.test.ts
eq "type error rejected (exit)" 1 $rc; ok "type error message" grep -q 'wrong failure reason' <<<"$out"
rn pass a.test.ts; run "$T/pass.json" --criterion a.test.ts
eq "passing criterion rejected (exit)" 1 $rc; ok "passing message" grep -q 'did not fail' <<<"$out"
run "$T/nonexistent.json" --criterion a.test.ts
eq "missing json (exit)" 1 $rc; ok "missing json message" grep -q 'tests did not run' <<<"$out"
: > "$T/empty.json"; run "$T/empty.json" --criterion a.test.ts; ok "empty json" grep -q 'tests did not run' <<<"$out"

rn assertion a.test.ts; rn notimpl b.test.ts
jq -s '.[0].testResults += .[1].testResults | .[0]' "$T/assertion.json" "$T/notimpl.json" > "$T/merged.json"
run "$T/merged.json" --criterion a.test.ts
eq "existing must stay green (exit)" 1 $rc; ok "existing message" grep -q 'b.test.ts: existing tests must stay green' <<<"$out"
run "$T/merged.json" --criterion a.test.ts --allow b.test.ts; eq "allow list" 0 $rc

rn assertion ba.test.ts; run "$T/assertion.json" --criterion a.test.ts
ok "suffix needs path boundary" grep -q 'a.test.ts not run' <<<"$out"

# Jest's --json shape: `message` repeats the failures of a file that loaded fine, and messages may be colored.
jest() { jq -n --arg msg "$1" --arg fm "$2" '{testResults:[{name:"/repo/a.test.ts",status:"failed",message:$msg,
	assertionResults:(if $fm == "" then [] else [{status:"failed",failureMessages:[$fm]}] end)}]}' >"$T/jest.json"; }
jest $'  \xe2\x97\x8f adds\n\n    expect(received).toBe(expected)' $'Error: \e[2mexpect(\e[22mreceived\e[2m).toBe(\e[22mexpected\e[2m)\n\nExpected: 3'
run "$T/jest.json" --criterion a.test.ts; eq "jest assertion (colored, with message) counts as red" 0 $rc
jest "" "Error: not implemented"; run "$T/jest.json" --criterion a.test.ts; eq "jest not implemented counts as red" 0 $rc
jest $'  \xe2\x97\x8f Test suite failed to run\n\n    Cannot find module' ""
run "$T/jest.json" --criterion a.test.ts; ok "jest load error rejected" grep -q 'suite failed to load' <<<"$out"

summary
