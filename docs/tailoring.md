# Tailoring the template to a repository

The core is stack-neutral. After `install.sh`, the pipeline knows nothing about your repo: the hooks don't act
until `SP_REPO_PATTERN` matches it, then the verifier checks only links to `.md` files until you declare projects,
and every task would go to the generic `sp-developer`. This guide turns it into a pipeline for one
repository. Do the steps in order; each one ends with a check you can run.

Paths below are for a user install (`~/.claude/...`). For a project install, read them as `<repo>/.claude/...`, and
start with [team-install.md](team-install.md): it covers what's different (the shared `config.sh` and the per-machine
`config.local.sh`, the derived clone paths, where the lead starts).

| Step | You decide | You edit | Guide |
|---|---|---|---|
| 1 | which repo, branches and worktree location | `config.sh`, repository section | below |
| 2 | the repo's projects and their checks | `config.sh`, `sp_project` lines | [projects.md](projects.md) |
| 3 | which developer agent each project gets | `~/.claude/agents/`, `SP_<NAME>_AGENT` | [agents.md](agents.md) |
| 4 | whether each project has a red phase | `SP_<NAME>_RED`, an adapter if needed | [red-phase.md](red-phase.md) |
| 5 | infrastructure: AWS, Azure or neither | an infra project, its agent, guard patterns | [cloud.md](cloud.md) |
| 6 | the repo's own rules | the repo's `CLAUDE.md` | below |
| 7 | that it all works | nothing: run the checks | below |

## 1. The repository

In `~/.claude/hooks/story-pipeline/config.sh`, set the repository block:

```bash
SP_REPO_PATTERN='github\.com[:/]acme/shop(\.git)?$'   # the hooks act only in checkouts whose origin matches
SP_GH_REPO=acme/shop
SP_PRIMARY_CLONE="$HOME/src/shop"
SP_WORKTREES_ROOT="$HOME/src/shop.worktrees"         # a sibling of the clone, never inside it
SP_BASE_BRANCH=main                                   # or develop: stories branch from and PR into it
SP_PROTECTED_BRANCHES="main"                          # the guard refuses direct pushes
SP_HEAVY_SLOTS=2                                      # concurrent typecheck/test runs; size to your RAM
```

Then add `*.draft.md` to the clone's `.git/info/exclude` and create the worktrees root.

**Check:** `~/.claude/hooks/story-pipeline/run.sh -C ~/src/shop show` prints your values. If it says "not inside a
checkout matching SP_REPO_PATTERN", the pattern doesn't match `git -C ~/src/shop remote get-url origin`.

## 2. Projects

A project is a directory with its own toolchain: a TypeScript app at the root, a C# API in `src/Api`, Terraform in
`infra/`. Each gets one `sp_project` line, usually with a preset, and overrides for anything the preset gets wrong:

```bash
sp_project web . typescript
sp_project api src/Api csharp
sp_project infra infra terraform
SP_WEB_LINT_CMD="pnpm exec biome lint"     # override a preset value
```

The project name is also the `role:` of that project's tasks in the plan. [projects.md](projects.md) has every key,
every preset, and how a file is routed to its project.

**Check:** `run.sh -C ~/src/shop projects` lists them; `run.sh -C ~/src/shop owner <a few files>` shows where files
go; `run.sh -C ~/src/shop typecheck` and `run.sh -C ~/src/shop full` pass on a clean checkout of the base branch
(run `run.sh -C ~/src/shop install` first). Fix any check that fails on a clean checkout before you use the pipeline:
the verifier would block every agent.

## 3. Agents

Every project uses `sp-developer` unless you name another. For a stack with conventions worth stating (TypeScript
strictness, C# layering, IaC rules), copy an example from `examples/agents/` or write your own, put it in
`~/.claude/agents/`, and point the project at it:

```bash
SP_API_AGENT=sp-cs-developer
```

[agents.md](agents.md) covers the contract every build agent follows, the examples, and how to write a new one.

**Check:** `run.sh -C ~/src/shop projects` shows `agent=` per project, and each named agent exists in
`~/.claude/agents/`.

## 4. Red phase

The red phase (the developer agent writes failing tests and stops, the hook proves they fail for the right reason) needs the project's test
runner to write a JSON report the hook can read. The `typescript` preset has it (vitest, `RED=1`). The other presets
ship with `RED=0`: their tasks run a test-first loop inside one developer dispatch instead. To turn red on for a
stack, add a small adapter: [red-phase.md](red-phase.md).

**Check:** in a scratch branch, write a test that fails with an assertion and run the hook's core by hand (the command
is in red-phase.md, "Try it"). It should pass in red mode; a test with a syntax error should block.

## 5. Infrastructure

If the repo has infrastructure code, it's one more project, with `RED=0`, an infra agent, and guard patterns that
refuse deploys from agent sessions. [cloud.md](cloud.md) covers AWS (CDK, CloudFormation, Terraform) and Azure
(Bicep, Terraform), and repos with no cloud at all.

## 6. The repo's own rules

The skill and agents read the repo's `CLAUDE.md` first and follow it over their own defaults. Put project rules there,
not in the template: architecture boundaries, naming, file headers, where docs and decision records live, the merge
method (squash or merge), whether the team self-merges, anything a reviewer would otherwise have to say twice.
Mirrored docs (a file per ask that matches an issue body) also need `SP_MIRRORED_REGEX` and a local
`mirrored-names.txt`: copy `mirrored-names.example.txt` beside it and add one name pattern per line (see
`config.example.sh`).

## 7. Try it

1. `bash ~/.claude/hooks/story-pipeline/tests/run.sh`: the hook tests pass (they never read your config).
2. In the clone, make a one-line change in each project and stop a Claude session there: the Stop hook names each
   project's checks (`sp-verify passed: web format, web lint, …`).
3. Pick a small, well-specified issue. From the worktrees root, start `claude` and say `run <N>`. Approve G1 only if
   the plan's `role:` values are your project names and each project's agent exists.
4. After the first story, revisit: checks that were too slow (move them to `FULL_CMD`), false guard denials (tighten
   the pattern), agent rules you repeated in review (add them to the agent or `CLAUDE.md`).

## Updating

Pull this repo and re-run `./install.sh` with the same flags. Files you haven't changed are updated, and files the
template dropped are removed. Files you changed are kept and listed: compare them with the new versions and merge by
hand, or re-run with `--force` (it keeps `.bak` copies). `config.sh` and `mirrored-names.txt` are never overwritten.
[CHANGELOG.md](../CHANGELOG.md) lists any step to do by hand, such as a new hook to merge into `settings.json`.
