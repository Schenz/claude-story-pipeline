# Agents

The pipeline's work is done by subagents. Some are fixed roles every repo uses; one per project is the developer you
choose.

| Agent | Installed | Role | Verified by the hook |
|---|---|---|---|
| `sp-qa` | yes | coverage audits and test gaps outside the pipeline's build waves | no |
| `sp-developer` | yes | the default developer for every project: red, then green + refactor (two stops), or build mode | yes |
| `sp-reviewer` | yes | read-only independent review before the PR leaves draft | no |
| `sp-ts-developer` | `examples/agents/` | TypeScript developer (extends `sp-developer`) | yes |
| `sp-cs-developer` | `examples/agents/` | C# / .NET developer (extends `sp-developer`) | yes |
| `sp-infra-aws` | `examples/agents/` | AWS infra: CDK, CloudFormation, Terraform (extends `sp-developer`) | yes |
| `sp-infra-azure` | `examples/agents/` | Azure infra: Bicep, Terraform (extends `sp-developer`) | yes |

The lead also dispatches built-in `Explore` and `general-purpose` agents (researcher, verifier, proposer, challenger,
red-team, finding verifier, security reviewer, debugger). Those need no files: their prompts are in the skill.

## Which agent gets a task

The plan gives every task a `role:`, which is a project name (or `doc`). The project's `SP_<NAME>_AGENT` (default
`sp-developer`) is the developer; `SP_<NAME>_RED` decides whether it starts with a red stop. `run.sh -C <clone> projects`
shows both. So pointing a project at a different agent is one line:

```bash
sp_project api src/Api csharp
SP_API_AGENT=sp-cs-developer
```

and the agent file goes in `~/.claude/agents/sp-cs-developer.md` (`<repo>/.claude/agents/` for a project install,
[team-install.md](team-install.md)). The lead refuses a plan whose project names an agent that doesn't exist.

## The build-agent contract

A build agent is any agent the lead dispatches with marker lines (each project's developer). The hooks
and the lead depend on these rules, so a new agent must keep them:

1. **Markers.** Its prompt starts with `SP_HOME=`, `SP_WORKTREE=`, `SP_BASE=`, and optionally `SP_MODE=` and
   `SP_CRITERION_TESTS=`. The agent works only in `SP_WORKTREE`, with absolute paths and `git -C`. The SubagentStop
   hook reads the same lines to verify it. `SP_HOME` is the `.claude` directory the pipeline is installed in
   (`~/.claude`, or `<repo>/.claude` for a project install); every pipeline path an agent uses starts from it, with
   `~/.claude` as the fallback when the line is missing.
2. **Modes.** `SP_MODE=red`: write stubs and failing tests, commit and hand back; the hook proves red at that stop.
   The lead then resumes the same agent with a message whose first line is `SP_MODE=green`: make the criterion
   tests pass without touching them, then refactor, and hand back again; report `status: test-wrong` instead of
   changing a test. A first prompt with `SP_MODE=green` is a reopen: green only. No `SP_MODE`: build mode, a
   test-first loop inside one dispatch. (One agent for both phases keeps the task's context: in measured runs,
   splitting them between a QA agent and a developer made 28% of build dispatches rework.)
3. **Checks through `run.sh`.** `<SP_HOME>/hooks/story-pipeline/run.sh -C <worktree> <check>` (`test-related`,
   `typecheck <project>`, `format`, `lint`, `format-fix`), with a Bash `timeout` of 600000 ms. Never the raw tools:
   `run.sh` runs the configured command from the right directory and holds a heavy-check slot.
4. **No dependency changes, no outward actions.** No installs (the guard refuses them in task worktrees), no deploys
   (the guard refuses those everywhere, with a cloud preset), no pushes, PRs, comments or merges. Missing something:
   `status: blocked` and say what.
5. **Commits.** Commit its own work with full-SHA reporting; never stage `*.draft.md`.
6. **The result block.** End the final message with exactly one `sp-result` block
   ([result-block.md](../skills/story-pipeline/result-block.md)).

`sp-developer` spells all of this out. That's why the example agents are thin: they start with "First read
`<SP_HOME>/agents/sp-developer.md` and follow it", then add only the stack's rules.

## Writing a developer agent for a new stack

1. Copy the closest example from `examples/agents/` (or start from the frontmatter below) to
   `sp-<stack>-developer.md` in the agents directory beside the pipeline (`~/.claude/agents/`, or
   `<repo>/.claude/agents/` for a project install).
2. Write the stack's rules: the things a reviewer would otherwise have to say in every PR. Good candidates:
   - type and null discipline (strict mode, no casts to silence the compiler);
   - architecture boundaries (which layer may call which);
   - the project's idioms for config, logging, errors, DI, async;
   - migrations, generated code, and other files never to edit by hand;
   - where tests go and which fixtures to use;
   - which dependency or tool changes to hand back as `status: blocked`.
3. Keep repo-specific rules in the repo's `CLAUDE.md` instead (the agent reads it first), so the agent stays reusable
   across repos with the same stack.
4. Point the project at it: `SP_<NAME>_AGENT=sp-<stack>-developer`.

```markdown
---
name: sp-go-developer
description: Go developer for a story-pipeline project. Use to implement one well-scoped task test-first, in its worktree. Set SP_<PROJECT>_AGENT=sp-go-developer for the Go project. In a project with a red phase it writes the task's failing tests (red) and then the code (green, refactor). Not for a coverage audit of existing behavior (use sp-qa).
tools: Read, Edit, Write, Bash, Glob, Grep, LSP
model: sonnet
---

First read `<SP_HOME>/agents/sp-developer.md` (`<SP_HOME>` is the `SP_HOME=` line at the top of your prompt,
`~/.claude` if there is none) and follow it: its modes, general rules, checks, commit rules and result block all
apply. This file adds the Go rules. `CLAUDE.md` in the checkout overrides both.

## Go rules
- Errors are values: wrap with `%w`, never discard; no `panic` outside `main` and test helpers.
- ...
```

`description` matters: the lead and Claude Code use it to pick the agent. `model: sonnet` is the default for build
agents (they run many times per story); `sp-reviewer` uses `opus` because it runs once and judges.

**Self-contained instead of thin.** If you see an agent skip the "first read sp-developer.md" step (a result block
missing, a test edited in green mode), paste `sp-developer.md`'s body into the agent instead of referencing it. It
costs duplication, not behavior.

## Red-phase rules for a stack

`sp-developer`'s red mode already lists the "not implemented" stub for TypeScript, C#, Python and Go. If your
stack's test conventions need saying (test project layout, a fixture library), put them in the repo's `CLAUDE.md`,
or in the stack's developer agent, which already owns that project's red and green stops.

## Adding a new kind of role

Roles beyond "developer for a project" (a data-migration specialist, a docs writer with its own checks) need skill
changes: a new `role:` value in the plan template (`SKILL.md`), a dispatch row in `waves.md` §4, and its marker line in
`waves.md` §3. If the role should be verified by the hook, it must follow the contract above and own files in some
project, or the verifier has nothing to check.
