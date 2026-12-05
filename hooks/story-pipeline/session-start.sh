#!/usr/bin/env bash
# SessionStart: remember HEAD for this session's configured checkout, so the Stop gate can verify work that was
# committed during the session too, not only what is still uncommitted.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input"); sid=$(jq -r '.session_id // "nosession"' <<<"$input")
sp_use "${cwd:-$PWD}" || exit 0
f="$SP_STATE/$(sp_key "$sid" "$SP_ROOT").head"
# SessionStart also fires on resume and after a compaction, with the same session id: keep the first baseline, or
# work committed before the compaction would never be checked.
case "$(jq -r '.source // "startup"' <<<"$input")" in startup | clear) ;; *) [ -s "$f" ] && exit 0 ;; esac
git -C "$SP_ROOT" rev-parse HEAD >"$f" 2>/dev/null
exit 0
