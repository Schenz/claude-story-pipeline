# Contributing

Fixes and improvements are welcome: a hook bug, a false guard denial, a preset for another stack, a clearer doc. Open
an issue first for anything that changes how the pipeline works (a new gate, phase or role), so we can agree on it
before you build it.

## Setup

```bash
git clone https://github.com/Schenz/claude-story-pipeline
cd claude-story-pipeline
bash hooks/story-pipeline/tests/run.sh
```

The tests need what the pipeline needs (README, "Requirements"), but no GitHub login and no Claude Code: they build
throwaway repos, fake tools and their own config. To try an install change, install somewhere disposable:
`./install.sh --dest "$(mktemp -d)"`, or `--project` on a scratch repo.

## What goes where

- **The core stays stack-neutral.** No language, test runner or cloud in `skills/`, `agents/` or the hooks
  themselves. Stack specifics go in a preset (`hooks/story-pipeline/presets/`), an example agent
  (`examples/agents/`), or a doc.
- **The `SP` prefix** on everything added to a shared space: `SP_*` settings and markers, `sp-*` agents and hook
  messages (README, "Naming").
- **No personal or company data.** No real names, emails, internal hostnames, account IDs or repo names from your
  own work. Use `example/app`, `your-org/your-repo`, `Alice Example`.
- **One command per Bash call** in every recipe in a skill, agent or doc: no `&&`, `;`, multi-line commands or
  heredocs. The `single-command.py` hook refuses them, so a recipe that uses them breaks the pipeline.

## Changes to the hooks

- **Add a test with every change**, in `hooks/story-pipeline/tests/<script>.test.sh`, using the helpers in
  `assert.sh`. A bug fix comes with the test that failed before it.
- Tests never touch the real machine: no network, no real `~/.claude`, no real config (`SP_CONFIG` is set for you).
  Point `HOME` at a temp dir if the code reads it. Write a fake tool into a fresh directory on `PATH`, never through a
  symlink to a real one.
- Keep the hooks fast and quiet: a hook that has nothing to do exits 0 with no output.
- Bash 4.4+, `set -euo pipefail` where the script already uses it, and GNU tools as the README lists them.

## Versioning and the changelog

Installed files are everything under `skills/`, `agents/` and `hooks/` (the hook tests don't count). When a PR
changes any of them:
1. Bump `VERSION` ([semver](https://semver.org)): patch for fixes, minor for new features or settings, major when an
   existing config or install needs changes to keep working.
2. Add an entry at the top of `CHANGELOG.md`: what changed for someone upgrading, not how. Mark anything they must do
   by hand with **Manual:** (a hook added to or removed from `settings.hooks.json`, a renamed setting, a file to
   delete).

`install.sh` updates every installed file a user hasn't changed and lists the ones they have. So keep changes to
files people are told to edit (the agents, `config.example.sh`) small and clearly described, since those are the
ones they'll merge by hand.

## Pull requests

1. Branch from `main`, and keep each PR to one change.
2. Run `bash hooks/story-pipeline/tests/run.sh` before you push. CI (`.github/workflows/test.yml`) runs it again on
   every PR, and checks the version rule above with `.github/scripts/check-version.sh` (run it yourself with
   `bash .github/scripts/check-version.sh origin/main`). Both must pass to merge.
3. Say what you tried for real, beyond the tests (a story run, an install into a scratch repo), and what you didn't.
4. A maintainer reviews it and squash-merges it. A release is whatever `VERSION` says on `main`.
