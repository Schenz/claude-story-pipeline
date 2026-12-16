# Challenge step (Phase 1.5)

Agents settle the story's open questions so the user doesn't have to answer them one by one. A proposer answers with
evidence; a fresh challenger tries to break the answer. The outcome is a `Ruling:` or an `Escalation:` in
`PLAN.draft.md`. Agreement without cited evidence is not consensus.

## 1. Open items

List what the brief and the reconciled facts leave open. Skip anything the Facts table already settles. Name each
item `C<k>` and state it as one question. Cover this ground (borrowed from brainstorming and writing-plans):

| Ground | Ask |
|---|---|
| Goals | What must be true when the story is done? Which criterion proves each one? |
| Non-goals | What looks in scope but isn't? |
| Anti-goals | What would count as failure even if it "works"? (more stops, a leaked name, a red test in CI) |
| Constraints | What is measured or read, not assumed? (memory, environment guards, CI, how a dependency outage surfaces) |
| Approaches | 2-3 ways to do it, with the trade-off of each |
| Edge cases | Empty input, a second user, a missing permission, dev vs prod, a concurrent change |
| Files | Exactly which files each change touches, and which are new |
| Interfaces | The signatures and types the stubs and tests target |
| Tests | Which test file and case proves each criterion, at the cheapest level that proves it |
| Task sizing | Is each T one change with one criterion? What depends on what (`after:`)? |
| Global Constraints | The rules every T obeys |
| Review Focus | The 2-4 places a reviewer should look hardest |

Mark an item **product, scope or owner** when the answer is a choice the product owner, the reviewer team or another
team owns. Those always escalate, whatever the agents find.

## 2. Run the items

- At most **4 items at once**. Dispatch their proposers in one message.
- Each item runs **at most 2 rounds**:
  - **Round 1:** a `general-purpose` proposer (`model: "sonnet"`), then a fresh `general-purpose` challenger
    (`model: "opus"`). The challenger is the check, so it gets the stronger model.
  - **Round 2** (only if the challenger countered): SendMessage the counter to the proposer, which revises or rebuts
    with new evidence. Then SendMessage the revision to the same challenger, which concedes or counters.
- Agents here are read-only and carry no `SP_WORKTREE` marker (an `SP_HOME` line alone is fine), so the SubagentStop hook never verifies them. That's
  intended: they don't queue behind heavy checks.

### Proposer prompt

```
You are the proposer for one open item on <gh repo> story #<N>. Read-only: don't edit files, commit, or write
to GitHub.

Story worktree: <abs path>. Use absolute paths and `git -C <path>`. Run checks only through
`<sp home>/hooks/story-pipeline/run.sh -C <path> <check>` (Bash `timeout` 600000; `run.sh` alone lists the checks).
Issue and linked items: <#N, #M, PR #P>.
Brief:
<the Brief bullets>
Facts already reconciled:
<the Facts rows that bear on this item>

Item C<k>: <the question>
What depends on it: <which tasks or criteria change with the answer>

Answer with exactly these parts:
- Proposal: one decision, concrete enough to put in the plan (files, names, signatures, test paths where relevant).
- Evidence: every claim with a `file:line`, an issue or PR number with its date, or a command and its trimmed output.
  Mark any claim without one "unverified".
- Alternatives rejected: each with why, with evidence.
- Cost if wrong: what breaks, and how we would notice.
- Product, scope or owner: yes | no, and why.
```

### Challenger prompt

Give it the item and the proposal only: the Proposal, Evidence and Cost if wrong, verbatim. Leave out the proposer's
alternatives and your own view.

```
You are the challenger for one open item on <gh repo> story #<N>. Your job is to break the proposal below, not
to agree with it. Read-only: don't edit files, commit, or write to GitHub.

Story worktree: <abs path>. Use absolute paths and `git -C <path>`. Run checks only through
`<sp home>/hooks/story-pipeline/run.sh -C <path> <check>` (Bash `timeout` 600000; `run.sh` alone lists the checks).

Item C<k>: <the question>
Proposal:
<the proposer's Proposal, Evidence and Cost if wrong, verbatim>

1. Check every piece of evidence yourself: open each file:line, re-read each issue or PR, re-run each command.
2. Look for counter-evidence in the code, issues and PRs.
3. Look for a case where the proposal fails: empty input, a second user, a missing permission, dev vs prod, a dependency
   outage, a concurrent change.
4. Look for a cheaper path that meets the same criterion.

Answer with exactly these parts:
- Verdict: concede | counter
- Checked: each piece of the proposer's evidence, holds | fails, with what you read or ran.
- Counter-evidence: `file:line`, issue or PR, or command output (for counter).
- Failing case or cheaper path: with evidence, if you found one.
Concede only if every piece of evidence held and you found no failing case. A concession without Checked lines does
not count.
```

## 3. Rule or escalate

- **Converged:** the challenger conceded with Checked lines, or the proposer's round-2 revision answered the counter
  and the challenger conceded. Record:
  `- C<k> Ruling: <decision> — <evidence> — <cost if wrong>`
- **Not converged after round 2:** if the split is factual and one file read or command settles it, settle it
  yourself and record a Ruling that cites what you ran. Otherwise record:
  `- C<k> Escalation: <question> — <positions A/B with evidence> — <what it changes>`
- **Product, scope or owner items** always become an Escalation, even when the agents converged. Position A is the
  proposal; position B is the strongest alternative.

The evidence field holds the citations themselves (`file:line`, `#N`, `command → output`), not "see above". A ruling
with an empty evidence field is invalid. Rerun the item once, as a fresh round 1 (new proposer, new challenger). If
the evidence is still empty, it becomes an Escalation before G1, or follows "Not converged" under After G1 below.

## 4. Plan red-team

After you draft the tasks, dispatch one fresh `general-purpose` agent (`model: "opus"`). It reads the plan cold, like a builder who
has nothing else. Then fix each defect it finds, or record a ruling for why it isn't one. Do this once, before G1.

```
You are about to build this plan from its text alone. Read it cold and list its defects before anyone starts.
Read-only: don't edit files, commit, or write to GitHub.

Plan: <abs story worktree>/PLAN.draft.md. Story: <gh repo> #<N>. Worktree: <abs path> (absolute paths,
`git -C`).

For each T, try to start it and find:
- a criterion with no test in `tests:` that proves it, or a listed test that would already pass today;
- a file in `files:` that doesn't exist and isn't marked new, or a needed file that isn't listed;
- an `interface:` too vague to stub (missing types, return value, or error behavior);
- a missing `after:` (one T uses another's interface or file), or two Ts in one wave touching the same file;
- a T that does two things, or a `role:` that doesn't match its files (each file's project is
  `<sp home>/hooks/story-pipeline/run.sh -C <worktree> owner <files>`; a T's code files should all belong to its
  `role:` project, or it's `doc`; a `-` for a non-code file under the role's project dir is fine);
- a Verify step that can't be run, or a Rollback that doesn't undo the change;
- a Global Constraint a T breaks, a Review Focus item nothing tests, or a Ruling the tasks don't follow.

Answer with a numbered list: T, defect, evidence (`file:line` or the plan line), proposed fix. End with
"No defects in: <Ts>". Don't rewrite the plan.
```

## After G1

The step runs only on **factual** items: a question a Phase 3 reply raises, or a failure-policy re-plan (waves.md).
Same prompts, same caps, same `Ruling:` format, logged with the date. A re-plan's proposer also gets the T, its result
blocks, and the debugging agent's report. A product or scope question goes into the next G2 batch as a spinout
proposal, never into a ruling.

**Not converged after G1** (and no single read or command settles it): it never becomes a separate user question.
- A failed re-plan goes straight to the failure policy's drop step (waves.md).
- An unconverged Phase 3 item goes into the next G2 batch, with both positions and their evidence.
