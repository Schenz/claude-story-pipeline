# Changelog

Each release lists what changed for someone upgrading, and any step `install.sh` can't do for you. Upgrade with
`git pull`, then rerun `./install.sh` with the flags you installed with ([README](README.md#updating)).

Steps to do by hand are marked **Manual:**. The usual ones:
- a hook added to or removed from `settings.hooks.json`: a user install merges it into `~/.claude/settings.json`
  itself (a project install adds new hooks for you, but never removes old ones);
- a new setting in `config.example.sh` that your `config.sh` should get.

## 0.3.1

- **Close asks about the remote story branch only if it still exists** (`git ls-remote --heads origin <branch>`).
  Repos that delete head branches on merge no longer get a question about a branch that's already gone.

## 0.3.0

Changes from measuring the first full 0.2.0 run (the lead was still about half of all spend, at about 200K tokens of
context per turn):
- **Sonnet lead for the build.** At the G1 hand-off the lead now says "Type `/clear`, then `/model sonnet`, then
  `resume <N>`." A resumed build session that isn't on Sonnet says so once and carries on.
- **Models pinned per role.** Every `general-purpose` and `Explore` dispatch names its `model`, so it no longer
  follows the session's: researchers, proposers and doc agents on `sonnet`; the verifier, challengers, plan red-team,
  security review, finding verifier and fresh debugging agent on `opus`. Role agents keep their frontmatter model.
- **`/code-review` stays on Opus** by running through a small `opus` runner agent, since the skill forks on the
  caller's model.
- **`task-status.py` writes the plan.** `--plan <PLAN.draft.md>` pastes each result block under its T as returned
  (a block already there, even hand-pasted or marked `(old)`, isn't added twice), adds the `ACCEPT`/`FIX` line and
  fills the T's `agents:` line. `--note`, `--tick`, `--untick`, `--phase` and `--log` write the rest in the same
  call, so the lead's bookkeeping no longer costs turns of its own.
- **Doc Ts go to a Sonnet doc agent** instead of the lead.

Expected, not yet measured: about a third less per story than 0.2.0. Still to confirm on a real run: that the
`/code-review` runner's fork runs on Opus (its subagent `.meta.json` shows the model).

## 0.2.0

Changes from measuring 12 real pipeline runs against Anthropic's "unhobbling agent harnesses" guidance:
- **One build agent per red task, two stops.** The project's developer agent now writes a task's stubs and failing
  tests and stops (red), and the lead resumes the same agent with `SP_MODE=green`. `sp-qa` no longer runs in the
  build waves. `verify-subagent.sh` reads the latest `SP_MODE` from the agent's messages (never from tool output).
- **`task-status.py`** (new, in the hooks dir): the lead's accept-phase check for a whole wave in one call (result
  block, commit union, clean tree, criterion tagging and freeze, the hook's verdict). Plans record each T's `agents:`.
- **Story-mode review:** `sp-reviewer` looks across tasks at failure paths, trust and timing boundaries, and whether
  the tests pin the Review Focus branches (a mutation probe where it can run tests in a scratch copy).
- **Time and waits:** plans carry a `Budget:` and `Pace:`, and the lead reports long waits without being asked.
- **Removed:** the `superpowers:verification-before-completion` calls before ticks and merges; the evidence was
  already deterministic.

**Manual:** a self-contained developer agent (one that doesn't start by reading `sp-developer.md`) for a `RED=1`
project needs `sp-developer.md`'s red mode copied in, or its red stops will fail the hook. A forked `sp-qa-<stack>` with
stack-specific red rules: move those rules into that stack's developer agent.

## 0.1.0

First release: the story-pipeline skill (with `challenge.md`, `waves.md`, `result-block.md`), the `recall` and
`compound` skills for a per-repo knowledge base, the sp-qa / sp-developer / sp-reviewer agents, the hooks
(`session-start.sh`, `guard.sh`, `single-command.py`, `verify.sh`, `verify-subagent.sh`) and their helpers, the
presets, the example stack and cloud agents, and `install.sh` (user or `--project` install, requirement checks,
manifest-based upgrades). The review model: a two-stage task review (spec, then quality) before each merge,
confidence-scored findings (fix at 80+), a bounded CI repair loop at merge, and sub-issues for large stories.
