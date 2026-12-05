# Changelog

Each release lists what changed for someone upgrading, and any step `install.sh` can't do for you. Upgrade with
`git pull`, then rerun `./install.sh` with the flags you installed with ([README](README.md#updating)).

Steps to do by hand are marked **Manual:**. The usual ones:
- a hook added to or removed from `settings.hooks.json`: a user install merges it into `~/.claude/settings.json`
  itself (a project install adds new hooks for you, but never removes old ones);
- a new setting in `config.example.sh` that your `config.sh` should get.

## 0.1.0

First release: the story-pipeline skill (with `challenge.md`, `waves.md`, `result-block.md`), the `recall` and
`compound` skills for a per-repo knowledge base, the sp-qa / sp-developer / sp-reviewer agents, the hooks
(`session-start.sh`, `guard.sh`, `single-command.py`, `verify.sh`, `verify-subagent.sh`) and their helpers, the
presets, the example stack and cloud agents, and `install.sh` (user or `--project` install, requirement checks,
manifest-based upgrades). The review model: a two-stage task review (spec, then quality) before each merge,
confidence-scored findings (fix at 80+), a bounded CI repair loop at merge, and sub-issues for large stories.
