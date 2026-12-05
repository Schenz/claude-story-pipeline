# Build waves (Phase 2)

Independent tasks run at the same time, each in its own task worktree. Inside a task in a project with a red phase,
TDD is a handoff between roles: `sp-qa` writes failing tests (red), then the project's developer agent makes them pass
and refactors (green, refactor). The SubagentStop hook verifies every build agent's stop. You integrate, run one full
check, push, and clean up.

Placeholders: `<story>` is the story worktree's absolute path, `<story-slug>` its directory name, `<story-branch>` its
branch, `<n>` the T number. `<worktrees root>`, `<base branch>` and `<gh repo>` are `SP_WORKTREES_ROOT`,
`SP_BASE_BRANCH` and `SP_GH_REPO` from the config (`RUN -C <story> show`). A T's `role:` is a project name or `doc`;
`RUN -C <story> projects` gives each project's `agent=` (its developer agent) and `red=` (1: red phase; 0: none).
`RUN` is `<sp home>/hooks/story-pipeline/run.sh`. Timestamps are always `date -Iminutes`.

**Attempts.** A T's first attempt uses the task worktree `<worktrees root>/<story-slug>--t<n>` on branch
`<story-branch>--t<n>`. Attempt k (k ≥ 2) appends `-r<k>` to both. `<wt>` and "the T's branch" always mean the
current attempt's, which the T records on its `branch:` line in the plan. Every new attempt has its own name, so an
old branch never has to be renamed or deleted to make room. The guard hook recognizes task worktrees by this
`--t<n>` naming; keep it.

## 1. Compute the waves

Do this while drafting the plan, so `wave:` is in the plan at G1.
1. Wave 1 is every local T whose `after:` is empty (`-`).
2. Wave k+1 is every T whose `after:` tasks are all in waves 1..k.
3. **At most 3 tasks per wave** (the heavy-check slots, `SP_HEAVY_SLOTS`, plus token cost). A task still in its
   failure policy when the next wave starts, and a reopened T (section 9), each take one of that wave's 3 slots.
   Extra ready tasks roll to the next wave, in plan order.
4. Two Ts in one wave must not share a path in `files:`. If they do, add `after:` to the later one.

Outward Ts, H and W items are not in waves. Recompute when a task is re-planned, reopened (section 9) or dropped. A
T starts only after every task in its `after:` is merged into the story branch.

## 2. Start a wave

1. Log `wave <k> start <date -Iminutes>` on the `phases:` line in `## Log`.
2. Check that `git -C <story> status --porcelain` shows nothing but the `*.draft.md` files.
3. Record the base: `git -C <story> rev-parse HEAD`, the full 40-char SHA. Write it into each of the wave's Ts as
   `base:`, with the attempt's `branch:`. Every phase of that attempt uses this same base, so each check covers the
   whole task diff.
4. Create one task worktree per T, from that base:
   `git -C <story> worktree add -b <the T's branch> <wt> <base>`
5. Install them all in parallel: in **one** message, one Bash call per T with `run_in_background`, each a single
   command (a doc T needs no install):

   ```bash
   <sp home>/hooks/story-pipeline/run.sh -C <wt> install <project> > "${TMPDIR:-/tmp}/sp-install-<story-slug>--t<n>.log" 2>&1
   ```

   Each completion notice carries that install's exit code; dispatch the wave once all of them are in.
   - The first time a wave touches a project, also run `RUN -C <story> install <project>`, so the integration check
     can run there.
   - A non-zero exit is a setup failure: read the log and fix it before dispatching.

## 3. The marker header

The first lines of every build agent's prompt, one per line, nothing before them (no heading, no blank line):

```
SP_HOME=<sp home>
SP_WORKTREE=<wt>
SP_BASE=<full base sha>
SP_MODE=red
SP_CRITERION_TESTS=<repo-relative test path>,<repo-relative test path>
```

| Dispatch | Lines |
|---|---|
| red (`sp-qa`) | all five; `SP_CRITERION_TESTS` is the T's `tests:` list |
| green and refactor (the project's agent, `red=1`) | `SP_HOME`, `SP_WORKTREE`, `SP_BASE`, `SP_MODE=green` |
| build (the project's agent, `red=0`), doc agent | `SP_HOME`, `SP_WORKTREE`, `SP_BASE` |

- `SP_HOME` tells the agent where `run.sh` and the base agent files are (SKILL.md, Repository settings). The hook
  ignores it; agents without the other markers (the reviewer) get it too.
- The hook reads the first occurrence of each marker in the agent's first message. Never quote another task's markers
  in a prompt body.
- Agents without an `SP_WORKTREE` marker (researchers, challengers, reviewers, the finding verifier) are never
  verified by the hook.
  That's intended.
- The hook's notes (`skipped …`, `gave up after 3 blocked stops`) reach the user, not you. You read its verdict file
  instead, before accepting a phase (section 4, which also covers a verdict that isn't written yet).

## 4. Dispatch

After the markers, each prompt carries a `Project: <role>` line, then the T verbatim from the plan (change, AC,
`files:`, `interface:`, `tests:`), the plan's Global Constraints, the interfaces earlier tasks settled, and the
relevant rulings.

| T's role | Dispatches, in order |
|---|---|
| a project with `red=1` | **red:** `sp-qa` creates stubs for the new symbols in `interface:` and the failing tests, then commits. **green and refactor:** one dispatch of the project's `agent=`, told the given tests and the red commit SHA; it commits after green and again after refactor |
| a project with `red=0` | one dispatch of the project's `agent=` in build mode: its own test-first loop, no red (infra, where a stub in a stack breaks every synth test, or a stack with no red adapter yet) |
| `doc` | a `general-purpose` agent with the doc conventions, asked for the `sp-result` block with `phase: build`: name `<sp home>/skills/story-pipeline/result-block.md` as its format and paste that file's template inline in the dispatch (unlike the role agents, it has no copy); or you. No red |

A project's `agent=` must be an agent Claude Code loaded for this session: `<agent>.md` in `~/.claude/agents/`, or in
the repo's `.claude/agents/` in a project install (a user install starts outside the repo, so the repo's agents
are not loaded). If it isn't, stop at G1 and say so: the plan can't be built.

- **Parallel:** dispatch the wave's reds, builds and doc Ts in **one** message (several Agent calls). Then each task
  advances on its own: when a red is accepted, dispatch its green. Greens that become ready together go in one
  message.
- **Paste every block** the task returns under its T, accepted or not, as returned. Don't rewrite or trim it.
- **New base, old blocks.** When a T gets a new `base:` (a conflict re-run, a re-plan, a reopen), add the new
  `base:` and `branch:` lines below its blocks, and mark every earlier block `(old)`. Only blocks after the current
  `base:` line count.
- **Accept a phase** only when all of these hold:
  - the result block says `status: done`;
  - the union of `commits:` over the T's blocks after its current `base:` line (this one included, `(old)` ones
    left out) equals `git -C <wt> log --format=%H <base>..HEAD`;
  - for red, every path in `SP_CRITERION_TESTS` is listed in `tests:` as `criterion`;
  - for green and refactor (`red=1` projects only), `git -C <wt> diff --name-only <red sha>..HEAD -- <criterion tests>` prints nothing
    (`<red sha>`: the last commit of the accepted red block; `<base>` for a green-only reopen). Only a red re-run
    after `test-wrong` may change them;
  - the hook's verdict allows it. It's `${TMPDIR:-/tmp}/sp-verify/agent-<agentId>.verdict` (the agentId is in the
    Agent tool's result); the hook rewrites that one line on each of the agent's stops.

    **The report can arrive before the verdict.** The hook runs after the agent's report reaches you, and the later
    "agent finished" notification doesn't start a turn. So, for an agent whose report has arrived, read the verdict
    with `<sp home>/hooks/story-pipeline/await-verdict.sh <agentId> 0` in the same status message as the commit check. It
    prints the verdict only if it's newer than the agent's last report (and the agent hasn't been resumed since), and
    `verdict: timeout` at once otherwise. On `timeout`, run `<sp home>/hooks/story-pipeline/await-verdict.sh <agentId>`
    with `run_in_background` and end the turn; its exit wakes you. One waiter per report, never a poll of your own.
    Don't run it for an agent that hasn't reported yet: its report wakes you. Its output line:
    - `verdict: <value>`: read it against the list below. A `blocked` here doesn't send the agent back: it has already
      finished, so that's a fix round (section 10) now.
    - `verdict: timeout` (900 s, the hook never wrote): run the hook's core yourself with the `skipped:` recipe below.
    - `await-verdict: no hand-back …`: the agent reported the classic way, after its hook ran; read the verdict file
      directly. `await-verdict: no transcript …`: run the hook's core yourself with the `skipped:` recipe below.

    The verdicts:
    - `passed`: accepted.
    - `skipped:<checks>`: no check slot came free for those checks. Run them yourself before accepting. The simplest
      way, and the only one for red (redcheck has to judge the result), is to re-run the hook's core with the agent's
      markers as overrides, in the background (`run_in_background`; it can take 570 s):

      ```bash
      echo '{"cwd":"/tmp","session_id":"lead"}' | SP_VERIFY_ROOT=<wt> SP_VERIFY_BASE=<base> \
        SP_VERIFY_MODE=red SP_VERIFY_CRITERION=<criterion tests> SP_VERIFY_KEY=lead-t<n>-<agentId> \
        <sp home>/hooks/story-pipeline/verify.sh
      ```

      When it exits, read the verdict in a separate call: `cat "${TMPDIR:-/tmp}/sp-verify/lead-t<n>-<agentId>.verdict"`.

      Leave out `SP_VERIFY_MODE` and `SP_VERIFY_CRITERION` for any other phase. `passed` accepts it; `skipped:`
      again means run it again; `blocked` (the failures are in the printed `reason`) is a fix round.
    - `gave-up`, `blocked`, or no file: not accepted. It's a fix round.

    A doc T you do yourself has no verdict file (see below).
- **`status: test-wrong`:** don't argue with the developer and don't edit the test yourself. Don't rewind the
  worktree either; start a new attempt at the red commit:
  1. `git -C <story> worktree add -b <story-branch>--t<n>-r<k> <worktrees root>/<story-slug>--t<n>-r<k> <red sha>`,
     where `<red sha>` is the last commit of the accepted red block. Install it (section 2).
  2. Keep the T's original `base:`, so the red commit stays in range. Update its `branch:` line to the new branch, and
     mark only the green block `(old)`.
  3. Retire the old worktree as unmerged work (section 8).
  4. Re-dispatch red in the new `<wt>` with the developer's `notes:` as the finding, then green again.

  That counts as a fix round.
- **`status: blocked`:** give it what `notes:` says is missing, and re-dispatch the same phase. That counts as a fix
  round. If what's missing is a dependency, you add it in the story worktree first (it's a plan change: log a ruling),
  then start a new attempt from the updated story HEAD (a new `base:`, earlier blocks `(old)`, as in "New base, old
  blocks"), install it, and re-dispatch the phase. Don't merge or rebase into the old attempt: the acceptance union
  would never match its log again.
- **A doc T you do yourself** has no result block and no SubagentStop verification. Commit it, run the docs gate
  (section 5) in `<wt>` with the T's base yourself. Then paste a `lead: <full commit sha>` line plus the gate output
  under the T, in place of a block. The `lead:` SHA counts in the union like a block's `commits:`.

### Task review, in two stages

A code T is ready to merge only after its last phase (refactor, or build) is accepted **and** it passes a task review.
Dispatch `sp-reviewer` in task mode, in the background, with no `SP_*` markers (it's read-only, so the hook skips it).
Give it the task worktree, the T's `base:`, the T verbatim (change, AC, `files:`, `interface:`, `tests:`) and the
Global Constraints. Don't give it the result block's `notes:` or your own view. Send reviews that come due together in
one message. It reviews in two stages:
1. **Spec compliance**, first: each AC is met and proven by a named test; the code matches `interface:`; nothing in
   the T is left undone; nothing beyond it, or outside `files:`, without a stated reason. A gap stops the review there.
2. **Quality**, only when stage 1 passes: correctness and edge cases, repo rules from `CLAUDE.md`, naming,
   duplication, tests that check behavior rather than implementation.

Every finding carries a confidence from 0 to 100, on the scale in SKILL.md Phase 4. Paste the reviewer's verdict line
under the T (as in `review: spec pass · quality pass` or `review: spec gap: <what>`). Then:
- A stage-1 gap, or a MUST-FIX at 80 or more: a fix round (section 10) for the phase it traces to (red for a missing
  or wrong criterion test, otherwise the developer's), with the findings as the evidence. Review again after it,
  scoped to the new commits.
- SHOULD-FIX and NIT findings, and anything under 80, don't hold the merge. List them under the T: Phase 4 sees them.

A doc T gets no task review: the Phase 4 review covers it.

## 5. Integrate

1. **Merge without waiting for a failing task.** When each task in the wave is either ready to merge (accepted and
   reviewed, section 4) or in its failure policy (section 10), merge the ready ones into the story branch **one at a time, in plan order**:
   `git -C <story> merge --no-ff --no-edit <the T's branch>`.
   A task still in its failure policy merges and integrates on its own once it's accepted. Its dependents wait for
   it.
2. **On a conflict:**
   - If it's mechanical (both sides' intent is plain from the diff: adjacent list entries, imports, a table row),
     resolve it, check with `git -C <story> diff --check`, stage the files by name, and commit.
   - Otherwise:
     1. `git -C <story> merge --abort`, and merge the rest.
     2. Retire the old attempt as unmerged work (section 8).
     3. Re-run that task, all phases, as a new attempt from the updated story HEAD, with a new base:
        `git -C <story> worktree add -b <story-branch>--t<n>-r<k> <worktrees root>/<story-slug>--t<n>-r<k> <new base>`,
        then install it (section 2).

     Re-running after a conflict isn't a fix round.
3. If a merged task changed a dependency manifest or lockfile, re-run `RUN -C <story> install`.
4. Right after the wave's merges, run `echo SP_STORY_BASE=$(git -C <story> rev-parse HEAD)` via Bash. The integration
   check verifies the merged content, so your Stop hook needn't re-check it (and compete for its slots) while it runs.
5. **Check what the merges changed**, in the background (`run_in_background`), because a heavy check can wait up to
   540 s for a slot:

   ```bash
   <sp home>/hooks/story-pipeline/run.sh -C <story> integrate <wave base> > "${TMPDIR:-/tmp}/sp-check-<story-slug>.log" 2>&1
   ```

   Its exit code is the one in the completion notice (a later `echo $?` runs in a new shell and always says 0). The
   log ends with `== integrate passed` when it passed.

   It runs each touched project's full check (any changed file under the project's dir counts, so JSON, SQL, YAML
   and config changes do too), and the docs gate on changed `.md` files: relative links, `SP_EXTRA_CHECK_CMD`, and
   names in mirrored files. The gate needs no install, so it also covers doc/ask stories (for those, run
   `RUN -C <story> docs <changed .md files>` directly). Read the log's `== <project>: exit <n>` lines.
   - Exit 0 passes. Exit 75 means no slot came free within 540 s: run it again; it isn't a failure.
   - Files reported as `not in any project` got no check. If that's code, the config is missing a project: log it and
     raise it at the next gate.
   - **A failing test file the wave didn't touch** (not in the changed list above): rerun that file alone, once:
     `RUN -C <story> test-file <file>`.
     - It passes: log `flake: <file>` and go on.
     - It fails again, and neither the file nor any file it imports is in the wave's changed list: log
       `pre-existing: <file>`, go on as if it passed, and list it at G3.
     - Otherwise it's a fix round, as below.
   - Any other failure goes to the task it traces to, as a fix round. If it comes from the combination of tasks, add
     a **fix T** (a plan change: log a ruling): `role:` the failing project, `after:` the merged Ts, the failure
     output as its finding, a task worktree from the story HEAD, and the normal phases and acceptance. It runs as a
     one-task wave, and integration runs again after it merges. Never dispatch an agent on `<story>` itself.
   - When every part passes, run `echo SP_STORY_BASE=$(git -C <story> rev-parse HEAD)` via Bash again. Your own Stop
     hook then checks only what changed after this verified point.
6. Stage files by name, never `git add -A` or `.`. The guard's staged-draft check reads the checkout named in
   `git -C <path> commit`, but misses one reached by `cd <story> && git commit`: always commit with `git -C <path>`.

## 6. Evidence and ticks

- Invoke `superpowers:verification-before-completion` before ticking. The evidence is the integration check output
  and the T's criterion tests passing on the story branch.
- Then tick the merged Ts. Log `wave <k> end <date -Iminutes>` on the `phases:` line once the wave's merged tasks are
  integrated.

## 7. Push and the draft PR

Only after the integration check passes, so red tests never reach the remote:
- `git -C <story> push -u origin <story-branch>`. Never push a task branch.
- **First push:**
  `gh pr create --repo <gh repo> --draft --base <base branch> --head <story-branch> --title "<type>: <title>" --body-file <file>`.
  Write the body file outside the worktree, in `${TMPDIR:-/tmp}`. Role-only text, with `Refs #N`. Record the PR number
  in the plan header.
- **Later waves:** `gh pr edit <n> --repo <gh repo> --body-file <file>`.

Both are pre-approved at G1. CI runs while the next wave builds. Read a CI failure as in SKILL.md's "CI repair" (G3):
a flake gets one re-run of the failed jobs, an environment failure is listed for G3, and a real one traced to a
ticked T reopens it (section 9). The 2-round repair limit applies at G3, on the final head.

## 8. Cleanup

G1 pre-approves exactly two cleanups, so neither is a stop:
- (a) force-removing a **merged and recorded** task worktree and deleting its branch;
- (b) plain `worktree remove` of an **unmerged** attempt after its `wip:` commit, with its branch kept.

Anything else (force-removing unmerged work, deleting an unmerged branch) is not pre-approved. The checks below are
what make (a) and (b) safe.

**(a) Merged task** (ticked). Before removing, confirm all three:
- `git -C <wt> status --porcelain` is empty;
- `git -C <story> merge-base --is-ancestor $(git -C <wt> rev-parse HEAD) HEAD` exits 0, so its commits are merged;
- its head SHA is in the plan: in the `commits:` of the last block after its current `base:` line, or, for a doc T
  you did yourself, its `lead:` line.

Then remove it:

```bash
git -C <story> worktree remove --force <wt>
git -C <story> branch -D <the T's branch>
```

**(b) Unmerged work** (a dropped task, or the old attempt of a conflict re-run or a `test-wrong`): never force-remove it.
1. Commit any uncommitted work on its branch: a `wip:` commit, staging files by name.
2. Log its head SHA.
3. Remove the worktree with plain `git -C <story> worktree remove <wt>`.
4. Keep the branch. A new attempt has its own name (`-r<k>`), so nothing needs renaming.

Phase 5 asks about deleting kept branches.

## 9. Reopen a ticked task

Some fixes are needed after a task was merged and cleaned up: a CI failure traced to it, or a review finding traced
to it. For those:
1. Untick the T.
2. Start a new attempt from the current story HEAD, with a new base (section 4, "New base, old blocks").
3. The reopened T takes one of the next wave's 3 slots.
4. Run the phases its `role:` gets in the section 4 table, with the failure or finding as the new criterion. For a
   `red=1` project that's red → green → refactor; if a failing test already shows the defect, run green only and name
   that test. `red=0` projects and `doc` have no red.

A CI failure counts as a fix round for that T. A review finding doesn't.

## 10. Failure policy

A **fix round** is a fresh dispatch of the failed phase: the same markers, plus the failure evidence (the result
block's `notes:`, the hook's block output, the check output). A fresh agent gets a fresh block counter.

For one task:
1. **Two fix rounds.**
2. **A fresh debugging agent:** a `general-purpose` agent with the same markers. Its prompt says: "Use
   superpowers:systematic-debugging. Follow the role rules in `<path to the role agent's file>`." It gets all the
   evidence so far.
3. **One re-plan** through the challenge step ([challenge.md](challenge.md)): a proposer and a challenger, recorded as
   a ruling. The re-planned task runs again, all phases, as a new attempt from the current story HEAD. If they don't
   converge, go straight to step 4.
4. **Drop it:** drop the task and every task that depends on it (`after:`, transitively).
   - Log each one with its evidence, and the criteria now unmet.
   - Retire its worktree as unmerged work (section 8).
   - **A reopened T whose earlier commits are already merged:** take them out with one new commit, never a reset.
     Run `git -C <story> revert --no-commit -m 1 <merge sha>` for each merge of that T (and of each merged dependent
     you drop), newest first. Then `git -C <story> commit -m "Revert T<n>: <why>"`. Push it with the next wave, after
     that wave's integration check. If no wave is left, run section 5 step 5 first. List it at G3.
   - Finish everything else, and list the cut tasks at G3.

A failed task never stops the pipeline. Stop early only when the cuts leave **nothing mergeable** (no remaining
criterion is met). Report that as soon as you detect it, with the cut list.
