---
name: compound
description: Extract durable knowledge from finished story work into this repository's knowledge base (decisions, traps, measured behavior, evidence recipes and invalidated beliefs), so later stories start from it. Use when a story's review is done, and again whenever real-world validation (a staging or production run, a load test, an incident) produces new evidence.
---

# Compound

Extract lasting knowledge from a story's work and write it to the knowledge base, where `recall` finds it the next
time. That's how the pipeline improves in a repository over time: each story leaves behind what it learned.

Run it at the end of a story's review (the story pipeline does this before G3), and **again** whenever real-world
validation produces evidence. That second kind of run matters most: the sharpest lessons often arrive days after a
merge, and a review-time extraction can't see them.

## Arguments

All optional. The story pipeline passes every one.
- `--kb <abs path>`: the knowledge base.
- `--story <N>`: the GitHub issue number.
- `--plan <abs path>`: the story's `PLAN.draft.md`.
- `--base <ref>`: the branch the work is compared against, as in `origin/main`.
- `--checkout <abs path>`: the checkout whose branch holds the work (default: the current directory's).

## Resolution

- **Knowledge base (`$KB`):** `--kb`, or else `<checkout>/docs/knowledge`. Create it if it doesn't exist. When `$KB` is
  inside a checkout, the articles are committed on that checkout's branch, so they reach the base branch with its PR.
  Outside a checkout (an absolute path somewhere else), the knowledge base stays personal.
- **Story number:** `--story`, or else the branch name (`issue-<N>-…`, `<N>-…`, `…/<N>-…`). Ask if neither resolves.
- **Base:** `--base`, or else `origin/HEAD`, if set, or `origin/main`. **State the chosen base in your output**, so a
  wrong guess shows at once.

Run every `git` command as `git -C <checkout> …`, one command per Bash call.

## Inputs

Read all of these before writing anything:

| Source | What to look for |
|---|---|
| `--plan` (`PLAN.draft.md`) | Brief and Facts; Rulings (choices made and what was rejected); the Tasks' `sp-result` blocks (what was planned versus delivered, `test-wrong` reports, fix rounds); the Log (false blocks, cut tasks, re-plans); the review findings, confirmed and rejected |
| `git log <base>..HEAD` and `git diff <base>...HEAD --stat` | how the commits progressed; course corrections |
| The issue (`gh issue view <N> --repo <owner/repo> --comments`) | what was asked, the replies, and what changed in between |
| **This conversation** | pasted logs, query results, measurements, and conclusions stated only out loud |
| `recall --kb <$KB> <story subject>` | prior art: don't re-derive it; supersede it |

The conversation is a first-class input, not a fallback: evidence the user gathered by hand often exists nowhere
else. When there's no plan file, work from the git history, the diff, the issue and the conversation. Say which inputs
you had, so a thin extraction reads as thin evidence rather than a thin story.

## The delta hunt

Knowledge lives in three gaps. Work them in order:
1. **Planned versus shipped:** what changed during the build, and why (fix rounds, re-plans, `test-wrong` reports).
2. **Review versus plan:** what the review found that the plan didn't anticipate.
3. **Predicted versus measured:** what the plan asserted about real behavior versus what a real run showed.

The third gap is worth the most, and it's why `compound` runs again after validation.

## Article types

| Type | Use when |
|---|---|
| `decision` | a choice was made and alternatives were rejected for reasons worth keeping |
| `trap` | a defect was hit whose symptom, cause and guard should outlive the fix |
| `behavior` | the system's real behavior under load or a configuration was established |
| `evidence` | a measurement future work should be able to reproduce |
| `invalidation` | something the team believed turned out to be wrong |

## File format

Write each article to `$KB/YYYY-MM-DD-short-slug.md`:

```
---
type: decision | trap | behavior | evidence | invalidation
story: 123
date: 2026-08-04
surfaces: [queue, auth]
supersedes: 2026-07-15-retry-defaults.md   # omit when it supersedes nothing
---

# <Descriptive title, memorable enough to recall by name>

## What
<The knowledge itself, stated plainly. Two to four sentences.>

## Why it matters
<The consequence for future work. One or two sentences.>

## Evidence
<Provenance: a PR or issue number, file:line, a query, a log path, or a dated measurement. For `evidence` articles,
the full re-runnable recipe.>

## What to do with it
<The instruction for the next person who works in this area.>
```

Name traps and behaviors memorably. "Fail-open admits the whole waiting queue" can be recalled by name; "the
concurrency thing" can't. Cite PRs and issues, not branch commit SHAs: those die on a squash merge.

## The index

`$KB/README.md` is what `recall` reads first, so an unindexed article is invisible. Update it in the same run that
adds an article. Create it if it's missing:

```
# Knowledge base

Durable knowledge about this repository, written by the `compound` skill and read by `recall`.

Surfaces: <comma-separated tags for this repo's areas, as in queue, auth, billing, ci. Add a tag only when no
existing one fits.>

| Article | Type | Story | Date | Surfaces | Status |
|---|---|---|---|---|---|
```

One row per article. Status is `current`, or `superseded by <file>`.

## Evidence articles carry recipes

An `evidence` article that records only a conclusion is half written. Include what someone needs to measure again:
the exact query, the command, the settings, the input set. Record the numbers **and the window they describe**,
because they expire. "p50 3, p95 12, max 47 over the 6 days after the fix shipped" is knowledge; "concurrency is low"
isn't. Never pool a window that straddles a fix: report each side separately, and say which one decisions rest on.

## Supersession

When new knowledge overturns an article, don't quietly write a second one. Set `supersedes:` in the new article and
mark the old row `superseded by <file>` in the index. Two live articles giving opposite guidance are worse than none.

## Spinout stories

When knowledge implies work rather than describing it, draft a GitHub issue in a file **outside the repo**
(`${TMPDIR:-/tmp}/spinout-<slug>.md`) and say where it is. Don't create the issue: in the story pipeline it goes into
the next G2 batch; otherwise the user files it. Keep it to these fields:

```
**Title**
<one line>

**Problem**
<one line: the symptom or the gap, and where>

**Proposed fix**
<what and where, not how>

**Acceptance criteria**
GIVEN <...>
WHEN <...>
THEN <...>

**Knowledge**
<the article it came from, by relative path>
```

Two to four criteria, each checkable by someone who wasn't in the conversation. Keep the evidence in the article, not
in the issue. If the work won't fit in about three days, split it into more than one issue.

## Self-gate

Check every article against all of these before writing it. If it fails any one, don't write it:
- **Provenance:** it cites a PR, an issue, `file:line`, a query, a log path or a dated measurement. Knowledge without
  provenance is opinion.
- **Non-obvious:** a competent engineer new to the repo wouldn't already assume it. "Tests should pass" isn't
  knowledge.
- **Standalone:** it's actionable without reading the story's plan.
- **Not already known:** `recall` didn't return an article that says this. If one refines it, supersede it rather than
  duplicating it.

Writing nothing is a valid and common outcome: say `No durable knowledge extracted from this story.` and stop. A
knowledge base padded with filler is worse than a small one, because `recall` starts returning noise and callers stop
trusting it.

## Hard constraints

- Write only under `$KB` (and spinout drafts outside the repo). Never add issue numbers, task IDs or plan citations to
  source or test files.
- Keep articles short: what, why, evidence, what to do. Not the story of how you found it.
- Facts about one person's machine (a local proxy, a shell setup) belong in that person's notes, not here. This is
  knowledge about the repository.
- Don't commit or push. The caller commits the articles (the story pipeline does, on the story branch); outside the
  pipeline, tell the user which files to commit.

## Extract in a fresh context

Dispatch a fresh `general-purpose` subagent to do the extraction. Give it the input paths, the resolved base, the
`recall` output and any evidence the user supplied in the conversation, but **not** a narrative summary of the work.
Tell it to assume no knowledge of how the work went and to report only what the artifacts and the diff support. Then
apply its articles yourself, after the self-gate.

Extracting inline means summarizing your own account of the work, which keeps your blind spots. Where the subagent's
reading and your memory of the session disagree, the artifacts win, and the disagreement is itself a candidate
article: it usually means the record is incomplete.
