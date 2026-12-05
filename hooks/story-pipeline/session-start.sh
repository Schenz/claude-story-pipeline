#!/usr/bin/env bash
# SessionStart: remember HEAD for this session's configured checkout, so the Stop gate can verify work that was
# committed during the session too, not only what is still uncommitted.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input"); sid=$(jq -r '.session_id // "nosession"' <<<"$input")
sp_use "${cwd:-$PWD}" || exit 0
git -C "$SP_ROOT" rev-parse HEAD > "$SP_STATE/$(sp_key "$sid" "$SP_ROOT").head" 2>/dev/null
exit 0
