#!/usr/bin/env bash
# Usage: check-version.sh <base ref>
# Fails when the change since <base ref> touches installed files (skills/, agents/, hooks/, minus the hook tests)
# without raising VERSION and adding a matching "## <version>" entry to CHANGELOG.md. install.sh reports versions on
# upgrade, and CHANGELOG.md is where an upgrader finds the steps to do by hand (CONTRIBUTING.md, "Versioning").
set -euo pipefail
base=$1
changed=$(git diff --name-only "$base"...HEAD)
installed=$(grep -E '^(skills|agents|hooks)/' <<<"$changed" | grep -v '^hooks/story-pipeline/tests/' || true)
if [ -z "$installed" ]; then
	echo "No installed files changed: no version bump needed."
	exit 0
fi
old=$(git show "$base:VERSION" 2>/dev/null | tr -d '[:space:]' || true)
new=$(tr -d '[:space:]' <VERSION)
fail=0
echo "Installed files changed:"
printf '  %s\n' $installed
if [ "$new" = "$old" ] || [ "$(printf '%s\n' "$old" "$new" | sort -V | tail -1)" != "$new" ]; then
	echo "::error file=VERSION::Raise VERSION (now $new, was ${old:-none}): patch for fixes, minor for features or settings, major for breaking changes."
	fail=1
fi
if ! grep -qE "^## $(sed 's/\./\\./g' <<<"$new")([[:space:]]|$)" CHANGELOG.md; then
	echo "::error file=CHANGELOG.md::Add a \"## $new\" entry to CHANGELOG.md: what changed for someone upgrading, with any step to do by hand marked **Manual:**."
	fail=1
fi
[ $fail = 0 ] && echo "VERSION $old -> $new, with a CHANGELOG.md entry."
exit $fail
