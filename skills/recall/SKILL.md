---
name: recall
description: Surface durable knowledge about this repository (decisions, traps, measured behavior, evidence, invalidated beliefs) from its knowledge base, relevant to a topic, an issue, or a set of changed paths. Use before planning a story, when a design question feels previously answered, or to check changed code against known traps.
---

# Recall

Return prior knowledge relevant to `$ARGUMENTS`: a topic, an issue number, or `--paths <path> [<path>...]` for a
diff-driven sweep. Optional flags:
- `--type <type>` narrows the search to one article type;
- `--kb <abs path>` names the knowledge base (the story pipeline always passes it).

This skill is the one definition of how knowledge is selected. Other skills (`compound`, `story-pipeline`) call it
rather than selecting articles their own way. It only reads Markdown and git: it runs no tests or linters.

## Where the knowledge base lives

Use the first of these that applies; call it `$KB`:
1. `--kb <path>`, if given.
2. `<checkout top>/docs/knowledge`, where `<checkout top>` is `git rev-parse --show-toplevel` of the current
   directory. That's the branch you're on, so a worktree reads its own branch's knowledge.

If `$KB` doesn't exist, report `No knowledge base at <path>.`, not "no matches": the two mean different things.

## Instructions

1. Read `$KB/README.md` first. The index is the cheap filter: don't open every article.
2. Select candidates by, in order of strength:
   - **Surface overlap:** the topic or changed paths map to a surface tag in the index.
   - **Path overlap:** for `--paths`, an article's Evidence cites a changed file or its directory.
   - **Issue adjacency:** the requested issue, its parent epic, or an issue cited in an article.
   - **Keyword match** on article titles and summaries.
3. Open only the selected articles, and read them fully.
4. Honor supersession. When an article has `supersedes:`, return it as current. Mention the superseded one only as
   history; never present both as live guidance. Skip index rows marked `superseded by …`.
5. Report each hit as its relative path, type and date, plus one sentence on what it means for the work at hand. Give
   its consequence, not a summary of the article.
6. Flag staleness. When an `evidence` article's measurements are older than 90 days, say so: re-measuring may be
   warranted.
7. If nothing is relevant, output exactly `No relevant prior knowledge.` and stop. Don't pad with loosely related
   articles: a false hit costs more than a miss, because it gets cited in a plan.

## Selection rules

- **Never filter by type unless asked.** All five types are eligible. A `trap` matters to planning as much as a
  `decision`.
- Prefer a few strong hits over many weak ones. Three articles that change the work beat ten that merely touch the
  topic.
- An `invalidation` that overturns a belief the caller relies on is always relevant. Lead with it.

## Output format

```
## Prior knowledge

- `docs/knowledge/2026-07-23-retry-cap-not-needed.md` (invalidation, 2026-07-23)
  The retry cap was shown unnecessary at observed load: don't re-tune it without re-running the load query first.

- `docs/knowledge/2026-07-23-handler-not-registered.md` (trap, 2026-07-23)
  New queue handlers must be added to the registry in src/queue/index.ts or jobs fail at runtime with "unknown
  handler": check registration for any handler this work adds.
```

With `--paths`, group the hits by article and name the changed file that triggered each one.
