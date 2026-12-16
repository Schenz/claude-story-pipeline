# claude-story-pipeline

A starting template for running GitHub issues through [Claude Code](https://docs.claude.com/en/docs/claude-code) as a
pipeline: one **lead** session plans and integrates, role agents build in parallel git worktrees test-first,
deterministic hooks check every stop, and you're asked only at three gates.

**Every story starts from a GitHub issue** (`run 123`), and the pipeline talks to GitHub through the `gh` CLI: it
reads the issue and its links, comments on it, and opens and merges the PR. Repositories must be on GitHub; Jira or
Azure DevOps work items aren't supported.

The core works with any repository and any stack: it has no language, test runner or cloud built in. You tailor it
once per repository, declaring its projects, picking their checks and agents, and choosing AWS, Azure or neither.
[docs/tailoring.md](docs/tailoring.md) walks through it.

## Core concepts

- **Three gates.** You approve the plan once (**G1**), each batch of outward GitHub writes (**G2**), and the merge
  (**G3**). Between gates the lead decides and logs each decision as a ruling. It stops early only for a destructive
  or security-sensitive action, an unapproved outward action, a broken plan, or nothing left to merge.
- **Research twice, independently.** A researcher and a verifier get the same questions; the verifier never sees the
  researcher's answers. Disagreements are where the record is incomplete.
- **Agent consensus instead of user Q&A.** Each open question gets a proposer (with `file:line` evidence) and a fresh
  challenger who tries to break the answer. Converged questions become rulings; product, scope and owner questions
  become escalations inside G1. A cold-reading red-team checks the plan before you see it.
- **Parallel TDD waves.** Independent tasks run in waves of up to 3, each in its own worktree. In a project with a red
  phase, the developer agent writes failing tests and stops, the hook proves they fail, and the same agent then
  makes them pass without touching them.
- **The hooks are the verifier.** After every build agent stops, a hook runs that project's format, lint, typecheck
  and related tests, and in red mode checks that the new tests fail *for the right reason*. The lead's own stops get
  the same check on the story branch. A block is fixed in the work, never in the gate.
- **Reviewed at two levels.** Each task is reviewed before it merges: against its own spec first, then for quality.
  The finished story gets a review trio. A verifier scores every finding from 0 to 100, and only findings at 80 or
  more are fixed; the rest are listed in the PR. At merge, CI failures get up to two repair rounds (re-run a flake,
  fix a real failure).
- **Large stories become sub-issues.** A plan that spans several projects and waves is proposed as GitHub sub-issues
  at G1, so others can follow or pick up one part.
- **Evidence over claims.** Every build agent ends with an `sp-result` block (status, commits, files, tests, commands
  and exit codes). The lead accepts a phase only when that block, `git log` and the hook's verdict all agree.
- **Failures don't stop the pipeline.** Two fix rounds, then a fresh debugging agent, then one re-plan. After that the
  task and its dependents are dropped and listed at G3.
- **It learns, per repository.** At intake the `recall` skill pulls what earlier stories learned (traps, decisions,
  measured behavior, beliefs that turned out wrong) from the repo's knowledge base into the plan, and the reviewer
  gets the known traps in the changed paths. Before merge, `compound` writes what this story learned back, as short
  articles with evidence, committed in the story's PR. Run `/compound` again when production evidence comes in.
- **The plan stays local.** `PLAN.draft.md` in the story worktree holds the whole story. It's never committed (the
  guard refuses), the build starts in a fresh session after G1, and `resume <N>` picks up anywhere.

## What's in the repo

```
skills/story-pipeline/      the lead's procedure (installed)
  SKILL.md                  phases, gates, plan template, resume
  challenge.md              open-item checklist; proposer / challenger / red-team prompts
  waves.md                  waves, markers, dispatch, acceptance, integration, cleanup, failure policy
  result-block.md           the sp-result block
skills/recall/              finds prior knowledge for a topic, issue or set of paths (installed)
skills/compound/            writes what a story learned to the knowledge base (installed)
agents/                     core agents (installed)
  sp-qa.md                  coverage audits and test gaps, outside the build waves
  sp-developer.md           default developer for every project: red, then green + refactor, or build mode
  sp-reviewer.md            read-only independent review
hooks/story-pipeline/       hooks and helpers (installed)
  config.example.sh         every repository setting, documented (copied to config.sh; config.local.sh overrides it)
  presets/                  typescript, csharp, python, go, aws-cdk, azure-bicep, terraform
  run.sh                    runs a configured check; routes files to their project
  verify.sh, verify-subagent.sh, session-start.sh, guard.sh, single-command.py    the hooks
  heavy.sh, await-verdict.sh, task-status.py, redcheck.py, linkcheck.py  helpers
  tests/                    bash tests for all of it
examples/agents/            stack and cloud agents to copy in while tailoring (not installed)
  sp-ts-developer.md  sp-cs-developer.md  sp-infra-aws.md  sp-infra-azure.md
docs/                       tailoring guides
settings.hooks.json         the hooks block for ~/.claude/settings.json
install.sh                  user install (~/.claude) or --project <repo> (the repo's .claude/); also upgrades
VERSION, CHANGELOG.md       the release, and what changed in each (with any step to do by hand)
CONTRIBUTING.md             how to change the template
```

## Requirements

- **Claude Code** 2.1.336 or later (an agent's report reaches the lead before its SubagentStop hook runs;
  `await-verdict.sh` handles that order, and the older one).
- The **[superpowers](https://github.com/obra/superpowers) plugin**: the pipeline uses its test-driven-development,
  systematic-debugging, receiving-code-review and dispatching-parallel-agents skills.
- **`gh`**, logged in (`gh auth login`) with access to the repo's issues and PRs, plus `git` 2.31+, `jq`, `python3`,
  `flock` and bash 4.4+.
- **Linux or WSL** is what it has been run on. macOS needs `brew install bash flock coreutils` (GNU `date -d` and
  `stat -c` are used); expect some porting.

`install.sh` checks all of these. It installs missing packages with `apt-get`, `dnf` or `brew` when you pass
`--install-deps`, or answer yes at its prompt (when run from a terminal); otherwise it prints the command. It
only warns about Claude Code, the superpowers plugin and `gh auth`: those you set up yourself.

## Install

```bash
git clone https://github.com/Schenz/claude-story-pipeline
cd claude-story-pipeline
./install.sh                      # user install: into ~/.claude, for you, in any repo you configure
./install.sh --project ~/src/shop # or a project install: into the repo's .claude/, committed for the whole team
```

Add `--install-deps` to install missing packages without being asked. Neither mode overwrites a file that's already
there and differs, unless `--force` (which keeps a `.bak`). That includes your own `recall` or `compound` skill, if
you already have one: it's kept and listed.
- **User install:** merge `settings.hooks.json` into `~/.claude/settings.json`, then follow
  [docs/tailoring.md](docs/tailoring.md).
- **Project install:** the hooks are merged into the repo's `.claude/settings.json` for you. Follow
  [docs/team-install.md](docs/team-install.md), then tailoring.md, then commit `.claude/` in a PR.

Until `SP_REPO_PATTERN` in `config.sh` matches your repo, only `single-command.py` acts; with no project declared, the
verifier checks only links to `.md` files (plus `SP_EXTRA_CHECK_CMD`). The docs write paths as `~/.claude/...`;
in a project install, read them as `<repo>/.claude/...`.

### Updating

```bash
git -C ~/src/claude-story-pipeline pull
~/src/claude-story-pipeline/install.sh            # with the same flags as the first time (--project <repo>, --dest)
```

`install.sh` keeps a manifest of what it wrote (`hooks/story-pipeline/install-manifest.txt`), so a rerun knows
which files you changed:
- files you didn't change are updated, and new ones are added;
- files the template dropped are removed, unless you changed them;
- files you changed are kept and listed. Merge the new version by hand, or rerun with `--force` to take it (keeping
  yours as `.bak`).

It prints the old and new version. [CHANGELOG.md](CHANGELOG.md) says what changed, and lists any step it can't do for
you, such as a new hook to merge into `~/.claude/settings.json`. In a project install, review
`git diff -- .claude` and commit it in a PR.

### Recommended: a 1-hour prompt cache for the lead

```json
{ "promptCacheTtl": "1h" }
```

Add that to `~/.claude/settings.json` (or the repo's `.claude/settings.json` for a whole team). The lead spends most
of a story waiting: on research and challenge agents, on each wave of build agents, and on heavy checks that can
queue for a slot for up to 9 minutes. The default cache lives 5 minutes, so after most of those waits the lead's
whole context (the issue, research, rulings and plan) is written to the cache again at full write price.

| | 5-minute TTL | 1-hour TTL |
|---|---|---|
| cache write | 1.25× base input | 2× base input |
| cache read | 0.1× base input (less on newer models) | same |

One wait longer than 5 minutes in the hour already makes `1h` the cheaper choice (2× once, against 1.25× twice), and
a story has many. Who needs to set it:
- **API key, or a cloud provider (Bedrock, Vertex):** the default is 5 minutes; set it.
- **Claude subscription:** the main conversation already gets 1 hour while within plan usage; setting it keeps that
  when you're over.

`subagentPromptCacheTtl` is the same switch for subagents. Leave it unset unless your heavy checks routinely run longer
than 5 minutes: a build agent works in an unbroken tool loop, so its cache rarely expires mid-task. The env var
`CLAUDE_CODE_PROMPT_CACHE_TTL=1h` sets the lead's TTL for one session, and `FORCE_PROMPT_CACHING_5M=1` overrides
everything. Needs Claude Code 2.1.242+ (below the 2.1.336 this template already requires). Details:
[prompt caching in Claude Code](https://code.claude.com/docs/en/prompt-caching.md).

### Recommended: the build lead on Sonnet

At the G1 hand-off the lead asks you to type `/clear`, then `/model sonnet`, then `resume <N>`. The build is mostly
dispatching and checking deterministic results, and a Sonnet turn costs about half an Opus one. The roles that find
defects or check facts (verifier, challengers, red-team, security review, `/code-review`) stay on Opus because each
dispatch names its model. Skip the switch and the pipeline still works, at the higher price.

## Tailoring guides

| Guide | Covers |
|---|---|
| [docs/team-install.md](docs/team-install.md) | the project install: committing the pipeline to one repo for a team, `config.local.sh`, where the lead starts |
| [docs/tailoring.md](docs/tailoring.md) | the step-by-step: repository settings → projects → agents → red phase → cloud → CLAUDE.md → try it |
| [docs/projects.md](docs/projects.md) | the project model: every key, file routing, presets, multi-project repos (TS + C# + infra), writing a preset |
| [docs/agents.md](docs/agents.md) | which agent gets a task, the build-agent contract, writing a developer agent for a new stack, new roles |
| [docs/red-phase.md](docs/red-phase.md) | the test-report contract, turning red on for .NET, pytest or Go, trying it by hand |
| [docs/cloud.md](docs/cloud.md) | AWS vs Azure vs neither: presets, infra agents, deploy guard patterns, credentials |

## Use

```bash
cd ~/src/<repo>.worktrees     # user install: the worktrees root, not inside a checkout
cd ~/src/<repo>               # project install: the primary clone, clean, on the base branch
claude
> run 123                     # or "pick up #123 with the pipeline"; later "resume 123"
```

Turn the verifier off for a session with `SP_VERIFY_OFF=1`, or any hook with `/hooks`.

## How the hooks fit together

| Hook | Event | Does |
|---|---|---|
| `session-start.sh` | SessionStart | records HEAD, so the Stop check covers commits made during the session |
| `guard.sh` | PreToolUse (Bash) | refuses `git clean -x`, committing `*.draft.md`, pushes to protected branches, preset deny patterns (deploys anywhere, dependency changes in task worktrees) |
| `single-command.py` | PreToolUse (Bash) | refuses compound commands (`&&`, `;`, newlines), heredocs and `#` comment lines in quoted multi-line arguments, so every Bash call is one command that a permission rule can auto-approve. Applies in every repo, not just configured ones |
| `verify.sh` | Stop | checks the lead's story worktree (from the `SP_STORY_WORKTREE` / `SP_STORY_BASE` lines it echoes) or cwd |
| `verify-subagent.sh` | SubagentStop | reads the `SP_*` marker lines at the top of a build agent's prompt and runs `verify.sh` on its worktree; other agents are skipped |

Each run writes a one-line verdict (`passed`, `skipped:<checks>`, `blocked`, `gave-up`) to
`$TMPDIR/sp-verify/<key>.verdict`; the lead reads it before accepting a phase. After 3 blocked stops in a row,
the verifier gives up and says so rather than looping; the next fresh stop (a new turn, a resumed agent) checks
again. Heavy checks share `SP_HEAVY_SLOTS` memory slots
across every session and agent (`heavy.sh`).

## Naming: the `SP` prefix

`SP` stands for **story-pipeline**. Everything this project adds to a shared space carries it, so it can't collide
with your own settings, agents or hooks, and you can tell at a glance where something came from:

| Where | Form | Examples |
|---|---|---|
| config variables and hook env overrides | `SP_*` | `SP_REPO_PATTERN`, `SP_API_AGENT`, `SP_VERIFY_OFF` |
| prompt markers the hooks read from transcripts | `SP_*` | `SP_WORKTREE=`, `SP_STORY_BASE=` |
| agents (`~/.claude/agents/` is shared with every other agent you have) | `sp-*` | `sp-qa`, `sp-cs-developer` |
| the result block every build agent ends with | `sp-result` | the fenced block's language tag |
| hook messages and state | `sp-*` | `sp-verify:`, `sp-guard:`, `$TMPDIR/sp-verify/` |

The skill and the hooks directory keep the full name (`story-pipeline`). Use the same prefix for agents you add
(`sp-go-developer`) so they stay grouped with the rest.

## Gotchas

- **Worktrees inside the clone break tests.** Under `.claude/worktrees/`, compilers and test runners read the outer
  clone's config. The verifier refuses to run tests there and says how to move it.
- **Exit 75** from a heavy check means no slot came free in time. Run it again; it's not a failure.
- **The verdict can lag the report.** The lead uses `await-verdict.sh` in the background (`waves.md` §4).
- **One command per Bash call, everywhere.** `single-command.py` isn't scoped to configured repos: with a user
  install it applies to every session you run. That's the point (each call can auto-approve), but if you don't want
  it somewhere, drop its entry from `settings.json`. A denied call says what to split.
- **Guard patterns match text.** `echo pnpm install` in a task worktree is refused too. The deny message names the
  command; tighten the pattern in `config.sh` if a false denial gets in the way.

## Developing

```bash
bash hooks/story-pipeline/tests/run.sh
```

Each test builds throwaway git repos, fake tools on `PATH` and its own config; none reads yours. Add a test with
every hook change. CI runs the suite on every PR and push to `main`. [CONTRIBUTING.md](CONTRIBUTING.md) has the rest: what belongs in the core, the versioning, and
the PR flow.

## License

Public domain ([The Unlicense](LICENSE)).
