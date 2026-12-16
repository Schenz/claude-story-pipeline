---
name: story-pipeline
description: "Use when the user says to pick up, run or work a GitHub issue or story with the pipeline (\"run 675\", \"pick up #95 with the pipeline\"), or to resume one (\"resume 675\", \"here's the reply on 368\"), as the lead session, in a repository configured for it (the hooks' config.sh). Covers code, documentation/ask and mixed stories, with open questions settled by agent consensus instead of user Q&A, code built in parallel TDD waves, and the user asked only at three gates."
---

> Repo rules in the checkout's `CLAUDE.md` always win over this file.

# Story pipeline

You are the **lead**. Delegate the work to the role agents. Let agents settle open questions by challenging each
other, with evidence. Let the hooks be the verifier. Keep the user to three gates. Each phase below says what you do,
who you hand it to, and what has to exist before you move on. Dig into each step: the research is the point, not
paperwork.

## Repository settings

**The input is a GitHub issue** in `<gh repo>`, read and written with the `gh` CLI. If `gh auth status` fails at
intake, stop and tell the user to run `gh auth login`.

**Where the pipeline is installed.** `<sp home>` is the `.claude` directory this skill was loaded from: two levels up
from the skill's base directory. It's `~/.claude` for a **user install**, or `<primary clone>/.claude` for a
**project install** (the pipeline committed in the repo for the whole team). Every pipeline path below starts from it.
Give it to every agent you dispatch as an `SP_HOME=<sp home>` line (absolute path, `~` expanded), so the agents use the
same copy as the hooks.

Everything project-specific comes from the hooks' config, `<sp home>/hooks/story-pipeline/config.sh` (plus
`config.local.sh` beside it, if present). Read it once at intake with `RUN -C <primary clone> show` and use the values
throughout. Find the primary clone first:
- **project install:** the directory you started in;
- **user install:** the directory you started in (the worktrees root) without its `.worktrees` suffix. If that isn't a
  checkout, ask the user for the path.

Confirm `git -C <primary clone> remote get-url origin` is the issue's repository, then run `RUN -C <primary clone>
show`. Only that exit 2 means the repo isn't configured. In a user install, `RUN` without `-C` exits 2 because cwd
isn't a checkout, and that exit means nothing.

| Placeholder | Config value | Meaning |
|---|---|---|
| `<gh repo>` | `SP_GH_REPO` | `owner/repo` for `gh --repo` |
| `<primary clone>` | `SP_PRIMARY_CLONE` | the main checkout; never build in it |
| `<worktrees root>` | `SP_WORKTREES_ROOT` | where story and task worktrees live, a sibling of the clone |
| `<base branch>` | `SP_BASE_BRANCH` | stories branch from and PR into `origin/<base branch>` |
| `<knowledge dir>` | `SP_KNOWLEDGE_DIR` | the knowledge base `recall` reads and `compound` writes. Relative (the default, `docs/knowledge`): in the repo, committed with each story's PR. Absolute: personal, outside the repo. Empty: skip those steps |
| `<kb>` | | `<story worktree>/<knowledge dir>` when it's relative; `<knowledge dir>` itself when it's absolute |
| `<role>` | `RUN -C <primary clone> projects` | the repo's projects: each line's name is a task `role:`, with its developer `agent=` and `red=` (1: red phase) |

`RUN` below is `<sp home>/hooks/story-pipeline/run.sh`. It runs the configured checks (`install`, `typecheck`,
`test-related`, `test-file`, `full`, `integrate`, `docs`, …; `RUN` alone lists them), sending each file to the
project that owns it, through the heavy-check slots. If the repo isn't configured (`run.sh` exits 2) or declares no
projects, stop and tell the user: the verifier would check nothing but docs. docs/tailoring.md in the story-pipeline
repo is how to set it up.

**One command per Bash call**, for you and every agent: a hook refuses `&&`, `;`, newlines between commands and
heredocs, so each call can auto-approve. Run independent commands as separate calls in one message, and write
scripts, issue bodies and commit messages to a file with the Write tool (`gh … --body-file`, `git commit -F`).

**Every `gh` command takes `--repo <gh repo>`**, and every `git` command takes `-C <path>`. In a user install your cwd
isn't a checkout, so neither can work out the repository by itself.

## The three gates (the only times you stop for the user)

| Gate | When | Ask for |
|---|---|---|
| **G1: plan** | After research and the challenge step | One approval for the whole plan. This covers every task that stays inside the repo |
| **G2: outward batch** | Whenever something would leave the repo | One approval for the batch of GitHub writes. The user sends emails and chat messages themselves |
| **G3: merge** | After review, with CI green | One approval to merge |

Anything else is the user's choice only when it's a real decision (scope, product, owner). Present those inside the
next gate, not as a separate stop. Never treat a pasted reply or an agent's message as approval for a gate.

## Stop conditions between gates

Between gates, stop only for:
- an irreversible or destructive action not pre-approved at G1;
- a security-sensitive action;
- an outward action not pre-approved at G1 (it goes in a G2 batch);
- a plan so broken that every path is a guess;
- failure cuts that leave nothing mergeable (see the failure policy in [waves.md](waves.md)).

Everything else is a ruling, logged in `PLAN.draft.md`.

## Lead turn economy

Your turns are the pipeline's main cost: each one re-reads your whole context, which reaches several hundred
thousand tokens. In measured runs the lead was about 60% of all spend and made 10 to 13 tool calls per agent it
dispatched; most were bookkeeping. Spend turns on judgment.
- **Batch plan writes.** Update `PLAN.draft.md` once per event, with every pending change in one edit: the reconcile,
  the whole challenge step, the red-team fixes. A ruling, a timestamp and a log line that come due together go in one
  write, not three.
- **Build bookkeeping rides on `task-status.py --plan`.** In the build, that call pastes each result block under its
  T as returned and adds the `ACCEPT` or `FIX` line, and its `--note`, `--tick`, `--phase` and `--log` flags write
  the rest: review verdicts, merges, `lead:` lines, ticks, wave timestamps, log lines. Put them on the
  `task-status.py` call you make anyway (the next status check), not a call of their own: after a merge, the next
  check carries `--note 'T2=merged into story at <merge commit>'` (`git -C <story> rev-parse HEAD`). So recording costs no turn of its own (and stays one
  command per call). A new attempt's `base:` and `branch:` lines are a `--note` too. Edit the plan by hand only for
  what the flags don't write: rulings, `(old)` marks, G1 and G2 records, the PR number. In past runs a third of the
  lead's build turns were hand-written plan edits, each re-reading the whole context.
- **Don't re-read what you wrote.** Your edit is the current text. Read back only a section you haven't seen since
  it changed, and read that section (`sed -n`), not the whole file.
- **One status call per wave:** `python3 -I <sp home>/hooks/story-pipeline/task-status.py` with every task in the
  wave ([waves.md](waves.md) §4). It applies the accept rules (status, commits, criterion tests, verdict) and prints
  one line per task, so you don't run git and verdict checks by hand.
- **Never end a turn waiting with nothing running.** Only an agent's report, a finished background command or the
  user starts your next turn. A notification for an agent whose report already arrived doesn't. When you wait on a
  verdict, a waiter must be running (`await-verdict.sh`, [waves.md](waves.md) §4); otherwise the pipeline stalls
  until the user types `resume`.

## Models

Every `general-purpose` and `Explore` call names its `model`, as in this table: those agents otherwise inherit
yours, and the build session is meant to run on Sonnet. The role agents in the table's last row take theirs from
their frontmatter.

| Who | `model` |
|---|---|
| You (lead), intake through G1 | the session's (Opus) |
| You (lead), the resumed build session | Sonnet, set by `/model sonnet` at the G1 hand-off |
| Researcher, proposer, doc-T agent | `sonnet` |
| Verifier, challenger, plan red-team, security review, finding verifier, fresh debugging agent, `/code-review` runner | `opus` |
| Each project's developer agent (`agent=` in `projects`), `sp-qa`, `sp-reviewer` | leave `model` out: their frontmatter sets it |

The lead is about half of all spend, at about 200K tokens of context per turn, and a Sonnet turn costs half an Opus
turn. The `opus` roles are the ones that find defects or check another agent's facts; a Sonnet researcher beside an
Opus verifier also makes the two independent in model, not just in prompt.

If your system prompt names a model other than Sonnet in a resumed build session, tell the user once: "This build session runs
on Opus; `/model sonnet` halves the lead's cost." Then carry on.

## Superpowers usage

- **Used:** `superpowers:test-driven-development` (the build agent's two stops: red, then green and refactor),
  `superpowers:systematic-debugging` (the failure policy's fresh agent), `superpowers:receiving-code-review` (the
  finding verifier), `superpowers:dispatching-parallel-agents` (research, challenge items, waves, the review trio).
- **Not used:** `superpowers:verification-before-completion`. The evidence for a tick or a merge is already
  deterministic (the hook's verdict, `task-status.py`, the integration check, CI), and in measured runs the lead
  invoked it once in 12 sessions.
- **Not installed?** If a skill named here isn't available, apply its rule inline (test first and watch it fail;
  find the root cause before fixing; verify each review finding before acting on it) and say so once at G1.
- **Borrowed, not invoked:** `superpowers:brainstorming` and `superpowers:writing-plans`. Their hard gates ask the
  user, and their default files go into the repo. Their substance is inlined instead: the open-item checklist in
  [challenge.md](challenge.md) and the plan template below.

## Phase timestamps

Each one goes on the `phases:` line in `## Log`, as `<name> <date -Iminutes>`, so cycle time can be measured. Each
phase below names its own logging step.

| Name | When |
|---|---|
| `intake` | you start Phase 0 |
| `research` | Phase 1's reconcile ends |
| `G1` | the user approves the plan |
| `wave <k> start`, `wave <k> end` | waves.md sections 2 and 6 |
| `review` | Phase 4's confirmed findings are fixed (or there were none) |
| `G3` | the user approves the merge |

## Time and waits

You can't see a clock unless you look, and in measured runs the user had to ask what was still running, and whether
a long command was the run the plan needed. So:
- **Budget.** At G1, put a `Budget:` and a `Pace:` in the plan header: the wall-clock time the build should take (from
  the plan's size: about 30 to 45 minutes a wave) and `fast` (the target date is close: take the cheapest path that
  meets every criterion) or `thorough` (no date pressure: spend it on review depth). The user can change either at G1.
- **Clock.** Every `task-status.py` call prints `now:`. Compare it with the plan's `phases:` line and the budget.
- **Say so, without stopping.** Nothing wakes you at 15 minutes by itself, so when you start a wait you expect to
  run longer (a long agent run, a full suite), also start `sleep 900` with `run_in_background`: its exit is your turn
  to check. When a wait passes 15 minutes, or the build passes its budget, tell the user
  in one or two lines: what's running, since when, what it's waiting on, and the new estimate. Before you start a long
  command (a load run, a full suite), say how long it should take and why it's the run the plan needs.

## Phase 0: Intake (you)

Where the lead session starts depends on the install. Until you echo `SP_STORY_WORKTREE`, the Stop hook and the guard
act on whatever checkout cwd is in.
- **User install:** in `<worktrees root>`, not inside any checkout.
- **Project install:** at the top of the primary clone, the only place Claude Code loads the repo's `.claude/` from.
  The clone must be clean and on `<base branch>`: never edit in it, and if `git -C <primary clone> status --porcelain`
  shows changes at intake, stop and tell the user, since the Stop hook would hold your stops on their work.

Log `intake`.

0. Read `<primary clone>/CLAUDE.md` (and `AGENTS.md`, if there is one). In a user install Claude Code didn't load
   it, since you started outside the checkout. Its rules beat this file's defaults (merge method, commit format, doc
   conventions), and every agent you dispatch reads it from its worktree.
1. Read the issue, its comments and timeline, the parent feature or epic, linked issues and PRs, and its sub-issues
   (`gh api repos/<gh repo>/issues/<N>/sub_issues --jq '.[] | [.number, .state, .title] | @tsv'`). Sub-issues someone
   already filed are the story's breakdown: plan to them, with each T naming the one it serves (`issue: #<m>`).
   - Find the target date, if the tracker has one (a project field on the issue, then on its parent).
   - Find who's waiting on what.
2. **Duplicates and ownership:** search open and closed issues and open PRs. If someone else is assigned or has a PR
   open, stop and tell the user. This is an owner decision before G1, not a sixth stop condition.
3. **Classify** the story. This decides the roles:
   - **code**: changes app or infra behavior;
   - **doc/ask**: docs, a request to another team (security, platform, legal), a decision record; waits on people;
   - **mixed**: both.
4. **Story worktree:** branch from `origin/<base branch>`.
   - Branch: `<type>/issue-<N>-<slug>`, where `<type>` is `feat`, `fix`, `docs` or `chore` (or the repo's own
     convention from `CLAUDE.md`) and `<slug>` is a few words of the title in kebab case. Keep `issue-<N>` in it:
     resume finds the story by it.
   - Location: `<worktrees root>/<story-slug>`, where `<story-slug>` is the branch with `/` replaced by `-`. Never
     under `.claude/worktrees/`, where test runners and the compiler read the primary clone's config.
   - `git -C <primary clone> fetch origin`, then
     `git -C <primary clone> worktree add -b <branch> <path> origin/<base branch>`.
   - For code and mixed stories, start `RUN -C <path> install` there **in the background** (`run_in_background`). It's
     ready long before research ends. Confirm from its completion notice that it exited 0 before the G1 handoff, and
     log it in the plan; if it didn't, read its output and fix it then.
   - **Don't `EnterWorktree`.** Drive everything with absolute paths and `git -C <path>`. One code path for the story
     and its task worktrees.
   - Run `echo SP_STORY_WORKTREE=<abs story worktree>` via Bash. Your own Stop hook finds the story worktree from it.
   - Then run `echo SP_STORY_BASE=$(git -C <story worktree> rev-parse HEAD)`. The Stop hook checks only what changed
     since the last such line. Waves re-echo it after each wave's merges and after each passing integration check.
5. **Recall** (unless `<knowledge dir>` is empty): invoke the `recall` skill with `--kb <kb>`, the issue's subject and
   the paths it likely touches. This is what earlier stories learned in this repo. The hits go under
   `## Prior knowledge` in the plan (next step); turn any that bind the work into Global Constraints or Review Focus, and give
   them to the research and challenge agents as known facts to build on (or to overturn, with evidence). A missing
   knowledge base just means none yet.
6. Write the brief into `PLAN.draft.md` in the story worktree root (template below). It stays local and
   uncommitted; the guard hook refuses to commit `*.draft.md` files. Add `*.draft.md` to the clone's
   `.git/info/exclude` so it never shows as untracked.

Intake's GitHub writes (assign plus the "picked up by" comment) go in the G1 batch.

## Phase 1: Research (parallel)

Dispatch both in **one** message:
- **Researcher**: `Explore` or `general-purpose`, `model: "sonnet"`. Gets the questions and the paths. Returns facts with `file:line`,
  issue or PR numbers and dates.
- **Verifier**: `general-purpose`, `model: "opus"`. Gets the **same questions, not the researcher's answers, and not your account of
  the work**. Returns its own evidence.

Then reconcile:
- When they agree, the fact goes in the plan.
- When they disagree, investigate it yourself before planning. The disagreement is usually where the record is
  incomplete.
- For doc/ask stories, check every claim about code or deploy state against the code yourself, as in "production
  only enables feature X" (read both the base branch and whatever branch production deploys from).

Log `research`.

## Phase 1.5: Challenge (agents settle the open questions; procedure in [challenge.md](challenge.md))

This replaces asking the user questions one by one.
1. **Open items:** list what research left open, using the checklist in challenge.md (goals, edge cases,
   approaches, files, interfaces, the tests that prove each criterion).
2. **Proposer and challenger** per item, at most 2 rounds, at most 4 items at once. Every claim cites `file:line`,
   an issue or PR, or command output. Agreement without evidence doesn't count.
3. Record each outcome in `## Rulings` as a `Ruling:` or an `Escalation:` line. Product, scope and owner items always
   escalate: they're the user's, at G1.
4. Draft the tasks (G1 below), then one **plan red-team**: a fresh agent (`model: "opus"`) reads `PLAN.draft.md` cold and lists defects.
   Fix each, or record a ruling. Once.

**Scope:** before G1 for every story type. After G1, only for factual items (a Phase 3 reply, a failure-policy
re-plan). A product or scope question raised after G1 goes into the next G2 batch as a spinout proposal.

## G1: Plan

Fill `PLAN.draft.md` with numbered tasks:
- **T#**: yours or an agent's. Each has a change, an acceptance criterion, a verification step and a rollback. Code
  Ts also carry `after:`, `wave:`, `role:`, `files:`, `interface:` and `tests:` (template below).
- **H#**: the user's (send a message, ask someone).
- **W#**: an outside event you wait for.

Mark each T as **local** or **outward**. Present as **one** approval request:
- the brief and the plan;
- the rulings, one line each;
- the escalations, each as a question with its positions and what it changes;
- the pre-approvals: the intake GitHub writes, **pushing the story branch, opening and updating a draft PR into
  `<base branch>`, and marking it ready for review once the build and review are done**; **re-running failed CI jobs
  on the story branch** (within the CI repair limit at G3); any **sub-issues** the plan proposes (below), with their
  exact text; and **task-worktree cleanup per [waves.md](waves.md) §8**: (a) force-removing merged and recorded
  task worktrees and their branches, and (b) plain `worktree remove` of an unmerged attempt after its `wip:` commit,
  branch kept.

### Large stories: sub-issues

When the plan has more than 6 Ts, or spans 3 or more waves across more than one project, and the issue has no
sub-issues yet, propose them in the G1 batch. Make one per group of Ts a reviewer could check on its own (one
project's share, or one deliverable), each with a title, a role-only body with its criteria, and `Part of #<N>`. They
show progress on GitHub and let others follow or pick up one part. After approval, with the rest of the G1 batch:
1. `gh issue create --repo <gh repo> --title "<title>" --body-file <file>`, and note the new number `<m>`.
2. `gh api repos/<gh repo>/issues/<m> --jq .id`: the sub-issue API takes this numeric id, not the number.
3. `gh api --method POST repos/<gh repo>/issues/<N>/sub_issues -F sub_issue_id=<id>`.

Record `issue: #<m>` on each of its Ts. The PR closes each one (`Closes #<m>`, or `Refs #<m>` when `<base branch>`
isn't the default branch). Post nothing on sub-issues during the build.

Record each escalation answer as a `Ruling:` that cites the user and the date. Log `G1`. After G1, run every local T
without asking.

### Hand off to a fresh session at G1

The build runs in a fresh session, so research and challenge transcripts don't ride along on every build turn. Once
the user approves:
1. In **one** write, make `PLAN.draft.md` self-sufficient: tick `G1 plan approved <date>`; add the escalation
   answers as `Ruling:` lines; list the pre-approved G1 batch under `## Gates`, with the exact text of each GitHub
   write and `pending` after each; log `G1`. Anything the build needs from this session goes in the plan now.
2. Check that nothing is still running: no background agents, and the story worktree's install has exited 0 (from its
   completion notice; if it hasn't finished, wait for it). Log `install: exit 0` in the plan.
3. Tell the user, and stop: "Plan approved and saved. Type `/clear`, then `/model sonnet`, then `resume <N>`. The
   build starts from the plan, with the lead on Sonnet (see Models)." Don't start the G1 batch or a wave in this
   session.

The G1 approval is in the plan, so the resumed session doesn't ask again.

## Phase 2: Build waves (procedure in [waves.md](waves.md))

- **Waves:** computed from `after:`, at most 3 tasks per wave. Each task gets its own task worktree, branched from the
  story branch, installed in parallel.
- **Per code T in a `red=1` project, one agent, two stops:** the project's `agent=` writes the stubs and failing
  criterion tests and stops (red); the hook proves they fail for the right reason, you accept it, and you resume the
  same agent with `SP_MODE=green` to make them pass and refactor. One agent keeps the task's context across both
  phases: in measured runs, splitting red and green between two agents made 28% of build dispatches rework. The
  criterion tests are fixed from the red commit on; a wrong one comes back as `status: test-wrong`, and red runs again
  with that finding.
- **Ts in a `red=0` project** (infra, or a stack without a red adapter) have no red phase: the project's agent keeps
  its own test-first loop (`phase: build`). **Doc Ts** have no red phase.
- **Markers:** every build agent's prompt starts with the `SP_*` marker lines in waves.md, and the green resume
  starts with `SP_MODE=green`. The SubagentStop hook reads them and verifies each stop deterministically: format,
  lint, the extra check, typecheck, related tests, and in red mode, that the criterion tests fail for the right
  reason. Its verdict can land after the agent's report; `task-status.py` says when to wait for it (waves.md §4). A block is the agent's work to fix. Fix the work, never
  the gate. If the gate itself is wrong (a false block), don't edit or bypass it: log it with the evidence, verify
  that task by hand, and raise it at the next gate.
- **Task review, two stages:** once a code T's last phase is accepted, `sp-reviewer` checks it against its own spec
  first (every criterion met and proven, the interface as planned, nothing extra), then, only if that passes, for
  quality. A spec gap, or a MUST-FIX at confidence 80 or more, is a fix round before the merge (waves.md §4).
- **Integrate:** merge the reviewed task branches into the story branch one at a time, in plan order, without
  waiting for a task still in its failure policy (its dependents wait). Then check what the merges changed with
  `RUN -C <story> integrate <wave base>`: each touched project's full check (it takes every heavy slot), plus the
  docs gate for any `.md` change.
- **Push** the story branch after each green wave and open or update the draft PR (pre-approved at G1). CI runs while
  the next wave builds. Red tests never reach the pushed branch.
- **Evidence:** each agent's `sp-result` block goes under its T as returned (format in
  [result-block.md](result-block.md)); `task-status.py --plan` writes it. A T is ticked on its evidence ([waves.md](waves.md) §6): its `ACCEPT` line (or a logged hand verification), its
  task review for a code T, and the wave's integration check. Doc Ts go to a Sonnet doc agent ([waves.md](waves.md) §4), so they have blocks too.
- **Failures** don't stop the pipeline: 2 fix rounds, a fresh debugging agent, one re-plan through the challenge
  step, then drop the task and its dependents and list them at G3.

## Phase 3: Outreach (doc/ask and mixed stories)

1. **Drafter:** write every outward message into the story worktree's `<issue>-message-drafts.draft.md` and open it
   in the user's editor (for example `code <file>`). Rules:
   - plain language;
   - say who it's to and on which thread;
   - name only real contacts the user confirmed;
   - in GitHub text, roles only.
2. **G2:** list the GitHub writes in one batch (comments, issue-body syncs, labels, new issues) and ask once. The user
   sends emails and chat messages, then says which were sent.
3. **Scribe:** when the user pastes a reply, do all of this in **one turn**:
   - record it, answer by answer, in the ask's doc file and the issue body, if the project mirrors asks that way;
   - tick the H and W items;
   - settle any factual question the reply raises through the challenge step;
   - update the plan;
   - draft any follow-up;
   - post one role-only status comment, inside the next G2 batch.

   If the reply changes scope (for example, it would need app changes), propose a **spinout story** instead of growing
   this one.

## Phase 4: Review

1. **Review trio, in parallel:**
   - `sp-reviewer` in **story mode** (Agent tool, in the background) with the story worktree path, base
     `origin/<base branch>`, the acceptance criteria and the plan's Review Focus. Don't give it your conclusions.
     Story mode looks across tasks at what per-task checks missed in measured stories (failure paths of new code,
     values crossing a trust or timing boundary) and probes whether the tests pin the Review Focus branches. In those
     stories, every one that also had an outside review had at least one real bug the pipeline's own reviews missed. Do give it the known traps in the changed paths: first run
     `recall --kb <kb> --paths <changed files>` (unless `<knowledge dir>` is empty) and pass its hits as is.
   - `/code-review` through a `general-purpose` runner (Agent tool, `model: "opus"`, in the background), since the
     skill forks on the caller's model and you run on Sonnet. Its prompt: "Invoke the Skill tool with skill
     `code-review` and args `medium <story worktree path>`, then return its findings verbatim." Use the worktree as
     a path target: a path works from any cwd; a PR number or branch name resolves against cwd, which in a user
     install isn't the repo.
   - **Security review:** a `general-purpose` agent (Agent tool, `model: "opus"`, in the background, no `SP_WORKTREE` marker, so the
     hook skips it). Give it the story worktree path and the base as a full SHA
     (`git -C <story worktree> merge-base origin/<base branch> HEAD`), and have it read the change with
     `git -C <story worktree> diff <base>..HEAD`. Ask for security findings only, as MUST-FIX / SHOULD-FIX with
     `file:line`. Not `/security-review`: it reviews the session cwd's branch, which isn't the story, and it may
     prompt.
2. **Finding verifier:** a fresh `general-purpose` agent (`model: "opus"`) gets every finding, the story worktree and the criteria, and
   applies `superpowers:receiving-code-review`. For each finding it returns confirmed or rejected, the evidence
   (`file:line`, command output), and a **confidence** from 0 to 100 that the finding is real and worth fixing in this
   story:
   - 0: false, or a pre-existing issue the story didn't touch;
   - 25: might be real, not verified;
   - 50: real, but minor or rare in practice;
   - 75: verified real, and it will be hit in practice;
   - 100: certain; the evidence shows it directly.

   Anything a formatter, linter, typechecker or the hooks would catch scores 0: the hooks already ran them.
3. Confirmed MUST-FIX and SHOULD-FIX findings at **80 or more** become Ts in a **review wave** (same red → green → refactor, same
   waves.md). A finding traced to one ticked T reopens it (waves.md, "Reopen a ticked task"); any other finding
   becomes a new T. Then re-review, scoped to the review wave's changes. Confirmed findings under 80 don't become
   Ts: they go in the PR's Review section with their score, and the user can promote any at G3. Log `review`.
4. **Compound** (unless `<knowledge dir>` is empty): invoke the `compound` skill with `--kb <kb> --story <N>
   --plan <story worktree>/PLAN.draft.md --base origin/<base branch> --checkout <story worktree>`. This is how the
   next story in this repo starts smarter: the traps, decisions and invalidations this one hit. When `<kb>` is in the
   story worktree, commit the new and changed articles on the story branch (`git -C <story worktree> add <files>`,
   then `git -C <story worktree> commit -F <message file>`, message `docs(knowledge): <what>`), so they merge with
   the PR. A spinout draft it writes goes into the next G2 batch. Writing nothing is a fine outcome.
5. Write the PR description with a **Checks** section (deterministic gate results, CI), a **Review** section
   (findings and their fixes, confirmed findings under 80 with their score, and rejected findings with the reason)
   and, if `compound` wrote any, a **Knowledge** line listing
   the articles.

## G3: Merge

- Push the branch, then open or update the PR into `<base branch>`. Reference the issue with `Closes #N` when
  `<base branch>` is the repository's default branch (GitHub closes it on merge); otherwise use `Refs #N` and close it
  by hand in Phase 5. A story with no wave push has no draft PR yet. Mark it ready (`gh pr ready <n> --repo <gh repo>`,
  pre-approved at G1).
- Watch CI with a background wait, not a poll: `gh pr checks <n> --repo <gh repo> --watch --fail-fast` with
  `run_in_background`. Most of it is already green from the per-wave pushes.
- **CI repair, at most 2 rounds.** When a check fails on the head you pushed:
  1. Find the run, and save its failed log to a file: `gh run list --repo <gh repo> --branch <story-branch> --limit 5
     --json databaseId,headSha,conclusion,workflowName`, then `gh run view <run id> --repo <gh repo> --log-failed >
     "${TMPDIR:-/tmp}/sp-ci-<story-slug>.log"`. Read the file with `grep` or `sed -n`, not the raw output.
  2. Classify it, and log the evidence:
     - **flake:** the failing test passes alone on the story branch (`RUN -C <story> test-file <file>`), and neither it
       nor anything it imports changed in the story. Re-run the failed jobs once:
       `gh run rerun <run id> --repo <gh repo> --failed`.
     - **environment:** the runner, the network, a secret or a quota; nothing the diff touches. Don't fix it in the
       story: list it at G3.
     - **real:** trace it to a T and reopen it ([waves.md](waves.md) §9), or add a fix T if it comes from the
       combination (§5). Run it as a one-task wave, integrate, push.
  3. Each re-run or repair push is one round. After 2 rounds with CI still failing, stop repairing, and present G3
     with the failure, the evidence and what you tried.
- List any cut tasks: the evidence, and the criteria now unmet.
- On green CI for the head you pushed, plus the user's OK, merge with the repo's merge
  method (squash unless `CLAUDE.md` says otherwise), pinned to the head you verified:
  `gh pr merge <n> --repo <gh repo> --squash --match-head-commit <full SHA of the verified HEAD>`. If the
  team doesn't self-merge, hand the PR to its reviewers instead and say so. Log `G3`.

## Phase 5: Close

1. A final role-only comment summarizing the outcome and the follow-ups. Close the issue, and any sub-issues, by hand
   if the merge didn't.
2. Tell the user that the sharpest lessons often come after release: when a staging or production run, a load test or
   an incident produces evidence, run `/compound` again with it, from a branch (relative `<knowledge dir>`, so the
   articles go in their own PR) or anywhere (absolute).
3. Ask whether to delete the story worktree and any kept task branches (unmerged attempts; they keep their `--t<n>`
   or `--t<n>-r<k>` names). Task worktrees are already gone (waves.md cleanup). Add the remote story branch to the
   question only if it still exists: `git -C <story worktree> ls-remote --heads origin <story branch>` prints a line
   for it. Repos that delete head branches on merge print nothing, and there's nothing to ask.

## Pause and resume

- The plan, with its ticks, result blocks and rulings, lives in `PLAN.draft.md`. To resume ("resume <N>", or a
  pasted reply):
  1. Find the primary clone as at intake (Repository settings), then the story worktree:
     `git -C <primary clone> worktree list` and pick the one whose branch contains `issue-<N>-` and has no `--t`
     suffix. Then `echo SP_STORY_WORKTREE=<abs story worktree>` via Bash, and
     `echo SP_STORY_BASE=$(git -C <story worktree> rev-parse HEAD)`.
  2. Read the plan's header, `## Gates` and `## Log` (step 4 says which other sections the build needs), the issue's
     new comments, and `git -C <story worktree> log origin/<base branch>..HEAD`.
  3. Re-list the live task worktrees with `git -C <story worktree> worktree list`, and run `task-status.py` for them
     with each T's `base:` and `agents:` lines (transcripts from the earlier session still count). `ACCEPT` and `FIX` say where each phase stands. Agents from the earlier session can't wake you or
     be resumed: a `RUNNING` line, or a `FIX` naming commits no block reports, means the agent stopped before
     reporting, so start a fix round for that phase. An `ACCEPT red` whose green never started gets a fresh build
     agent with the "green only" markers ([waves.md](waves.md) §3), naming the criterion tests and the `red=` commit.
     A doc T done by hand in an earlier run has `lead:` SHAs instead: match those to `git log <the T's base:>..HEAD` by hand.
  4. **Right after the G1 handoff** (G1 ticked, no `wave 1 start` logged): for each G1 batch write still marked
     `pending`, check the issue for it first (it may have been posted; for a sub-issue, list the issue's
     sub-issues), post it if it's missing, and mark it done in the plan. Then start Phase 2. Read only the parts of the plan the build needs (header, Global Constraints,
     Review Focus, Rulings, Tasks), not the research tables again.
  5. Continue at the first unticked item.

## Story-type differences

| | code | doc/ask | mixed |
|---|---|---|---|
| Roles | proposer, challenger, developer, doc agent, reviewer | researcher, verifier, proposer, challenger, drafter, scribe, reviewer | all |
| Deterministic gate | code gate, per build agent and at your stop | docs gate (links, the extra check, names in mirrored files) | both |
| Judgment check | reviewer trio plus finding verifier | **verifier** for every claim; reviewer for consistency | both |
| Where time goes | build waves | waits (W): the plan must survive days | — |

## Doc conventions to enforce

These defaults hold unless `CLAUDE.md` says otherwise; add the project's own (headers, banners, where decisions live)
to its `CLAUDE.md`, not here.
- **Mirrored files:** if the project keeps a file per ask that mirrors an issue body (`SP_MIRRORED_REGEX`), keep the
  two in sync. Working files (status pages, task lists, drafts) don't get committed.
- **Names:** role-only in issue-mirrored files and in GitHub text. The docs gate checks mirrored files against
  `SP_NAMES_FILE`.
- **Headers:** if sibling files carry a header (an AI-generated notice, a classification banner), new docs get it too.
- **No branch commit SHAs** in docs: they die on squash. Cite the PR or the issue.
- A new doc gets linked from wherever the repo indexes its docs (a README table, a docs index).
- **Decisions** become decision records (ADRs) or amendments where the repo keeps them, with the decider by role.
- **Knowledge** (traps, behavior, evidence, invalidations) goes in `<kb>` through `compound`, not in code comments or
  other docs.

## PLAN.draft.md template

```
# <issue> <title>: plan (local, uncommitted)
Type: code | doc/ask | mixed · Target: <date> · Branch: <name> · Worktree: <path> · PR: <n or none>
Budget: <wall-clock hours for the build, set at G1> · Pace: fast | thorough

## Brief
<what the story needs, in 3-6 bullets, with sources>

## Prior knowledge
<recall's hits, as returned; or "No relevant prior knowledge.">

## Facts (researcher ∥ verifier)
| Fact | Source | Verified independently |

## Rulings
- C1 Ruling: <decision> — <evidence> — <cost if wrong>
- C2 Escalation: <question> — <positions A/B with evidence> — <what it changes>

## Global Constraints
<rules every T obeys: environment guards, no spec IDs in code, file headers, ...>

## Review Focus
<the 2-4 places a reviewer should look hardest, and why>

## Tasks
- [ ] T1 (local|outward) <change> · AC: <...> · Verify: <...> · Rollback: <...>
  after: <T#, T# or -> · wave: <n> · role: <project name from RUN projects> | doc · issue: <#m, on a story with sub-issues>
  files: <repo-relative paths; mark new ones (new)>
  interface: <new signatures and types the developer stubs and tests target; or "changes <fn> in <file>">
  tests: <repo-relative test paths that prove the AC, including existing tests this T changes>
  base: <full sha, filled at wave start> · branch: <story-branch>--t1 · agents: [<old agentId>/red+]<agentId>[+<agentId>…], as dispatched
  <every sp-result block, pasted as returned; or `lead: <sha>` plus the docs-gate output for a doc T you did>
  <on a new base: mark every block above (old), then add new base: and branch: lines (…--t1-r2) here>
- [ ] H1 <user action>
- [ ] W1 <outside event>

## Gates
- [ ] G1 plan approved <date>
- [ ] G2 batches: <date: what was approved>
- [ ] G3 merge approved <date>

## Log
phases: intake <date -Iminutes> · research <…> · G1 <…> · wave 1 start <…> · wave 1 end <…> · ... · review <…> · G3 <…>
<date: what happened, with links; rulings made between gates; cut tasks>
```
