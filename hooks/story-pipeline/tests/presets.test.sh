#!/usr/bin/env bash
# Tests for sp_project and the presets: each preset loads, sets a CODE_REGEX, adds only valid guard EREs, and later
# SP_<NAME>_<KEY> lines override it. Bad project names are refused.
here=$(cd "$(dirname "$0")" && pwd); . "$here/assert.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
. "$here/../lib.sh"

for f in "$here"/../presets/*.sh; do
	p=$(basename "$f" .sh)
	mkcfg "$tmp/c.sh" "sp_project x . $p"
	err=$(SP_CONFIG="$tmp/c.sh" bash -c '. "$1"; [ -n "$SP_X_CODE_REGEX" ] || exit 3
		for pat in "${SP_GUARD_DENY[@]}" "${SP_GUARD_DENY_TASK[@]}"; do echo | grep -E -- "$pat" >/dev/null; [ $? -eq 2 ] && { echo "bad ERE: $pat"; exit 4; }; done; exit 0' _ "$here/../lib.sh" 2>&1)
	eq "preset $p loads, regexes valid" "0:" "$?:$err"
done

mkcfg "$tmp/o.sh" "sp_project web . typescript" "SP_WEB_LINT_CMD=" "sp_project api src/Api csharp" "SP_API_AGENT=sp-cs-developer"
SP_CONFIG="$tmp/o.sh" sp_load_config
eq "projects in declaration order" "web api" "$SP_PROJECTS"
eq "override after preset" "" "$(sp_get web LINT_CMD)"
eq "preset value kept" "pnpm exec prettier --check" "$(sp_get web FORMAT_CMD)"
eq "dir stored without trailing slash" "src/Api" "$(sp_get api DIR)"
eq "agent override" sp-cs-developer "$(sp_get api AGENT)"
eq "owner: deepest dir" api "$(sp_owner src/Api/Foo.cs code)"
eq "owner: falls back when regex doesn't match" web "$(sp_owner src/Api/tool.ts code)"
eq "owner without code: deepest dir" api "$(sp_owner src/Api/app.json)"
SP_CONFIG=/dev/null sp_load_config
eq "reload clears projects" "" "$SP_PROJECTS$(sp_get web FORMAT_CMD)"
err=$(sp_project Web . 2>&1); eq "uppercase name refused" 1 $?
err=$(sp_project verify . 2>&1); eq "reserved name refused" 1 $?
err=$(sp_project x . nope 2>&1); ok "unknown preset refused" grep -q "no preset 'nope'" <<<"$err"
summary
