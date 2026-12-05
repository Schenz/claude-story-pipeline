# Installing for a team: the project install

By default `install.sh` puts the pipeline in your own `~/.claude`: one person, any number of repositories, configured
on that machine. A **project install** commits it to one repository instead, so everyone who clones the repo gets the
same skill, agents, hooks and checks, reviewed in PRs like the rest of the code.

| | User install (`./install.sh`) | Project install (`./install.sh --project <repo>`) |
|---|---|---|
| Lives in | `~/.claude/` | `<repo>/.claude/`, committed |
| Serves | you, in every repo `config.sh` matches | everyone, in that repo |
| `config.sh` | yours, untracked | shared, committed; per-machine values in `config.local.sh` (gitignored) |
| Hooks registered in | `~/.claude/settings.json`, merged by you | `<repo>/.claude/settings.json`, merged by `install.sh` |
| Lead session starts in | the worktrees root | the top of the primary clone |
| Hook tests | installed | not installed: run them from your clone of this template |
| Updates | rerun `install.sh` | rerun `install.sh --project`, commit, PR |

Pick one per repository. Using both in the same repo runs every hook twice (see
[Switching from a user install](#switching-from-a-user-install)).

## Install

From a clone of this template, with the target repo's primary clone at `~/src/shop`:

```bash
./install.sh --project ~/src/shop
```

It writes:

```
.claude/
  settings.json                     the hooks, merged in (existing keys and hooks are kept; a rerun adds nothing)
  skills/story-pipeline/            the lead's procedure
  skills/recall/ skills/compound/   read and grow the repo's knowledge base (docs/knowledge/ by default)
  agents/sp-qa.md sp-developer.md sp-reviewer.md
  hooks/story-pipeline/
    config.sh                       from the example, with the clone paths commented out; edit and commit it
    .gitignore                      config.local.sh, mirrored-names.txt (created once; your edits stay)
    install-manifest.txt            what install.sh wrote, for upgrades; commit it
    run.sh verify.sh guard.sh ...   the hooks, helpers and presets
```

With the default `SP_KNOWLEDGE_DIR=docs/knowledge`, each story's PR can add articles there: the traps, decisions and
measurements that story hit. They're reviewed with the code, and every later story, whoever runs it, starts from them.

Then:
1. Tailor `config.sh` ([tailoring.md](tailoring.md)). Everything in it is shared, so it holds the team's choices: the
   projects, their checks and agents, the guard patterns. Read `~/.claude/...` in that guide as `<repo>/.claude/...`.
2. Copy the stack and cloud agents you chose from `examples/agents/` into `<repo>/.claude/agents/`.
3. Add `*.draft.md` to the repo's `.gitignore`. The lead keeps each story's plan in its story worktree, and the guard
   refuses to commit it, but an ignore rule keeps it out of everyone's `git status`.
4. Commit `.claude/` in a PR.

Each teammate gets it on their next pull. Claude Code asks each of them to trust the folder the first time they
start a session there; project settings apply once they accept.

## Per-machine settings: `config.local.sh`

`config.sh` is sourced first, then `config.local.sh` beside it, if it exists. Put anything that differs between
people there:

```bash
# <repo>/.claude/hooks/story-pipeline/config.local.sh (gitignored)
SP_HEAVY_SLOTS=4                                  # size to your RAM
SP_PRIMARY_CLONE="$HOME/work/shop"                # only if the defaults below are wrong for you
SP_WORKTREES_ROOT="$HOME/work/shop.worktrees"
```

The clone paths usually need no setting. Unset, `SP_PRIMARY_CLONE` is the main worktree of the checkout in use (so
the same answer from the clone or any of its worktrees), and `SP_WORKTREES_ROOT` is `<primary clone>.worktrees`, a
sibling directory.

`mirrored-names.txt` (the names that must not appear in mirrored docs) stays per machine too. If the team wants one
shared list, take it out of the `.gitignore`, but only in a private repository: the file is a list of real people.

## Running a story

Start the lead at the top of the primary clone:

```bash
cd ~/src/shop      # the primary clone, clean and on the base branch
claude
> run 123
```

A user install starts in the worktrees root instead. The difference comes from Claude Code: it loads a repo's
`.claude/` (settings, hooks, skills, agents) only from the directory a session starts in, and the worktrees root is
outside the repo. So:
- **Keep the primary clone clean and on the base branch.** Until the lead names its story worktree, the Stop hook
  checks the directory the session started in. The skill refuses to start on a dirty clone.
- **Start at the top of the clone**, not in a subdirectory.
- **The clone's copy is the one that runs.** The hooks, `run.sh` and the agents all come from the primary clone's
  `.claude/`, whichever branch it has checked out. A story that changes the pipeline itself takes effect after it's
  merged and the clone is pulled.

The skill finds its own install (`<sp home>`, the `.claude` directory it was loaded from) and passes it to every
agent on an `SP_HOME=` line, so the agents call the same `run.sh` the hooks use.

## What every session in the repo gets

The hooks apply to **every** Claude Code session started in the repo, not only pipeline runs:
- the guard refuses `git clean -x`, committing `*.draft.md`, pushes to `SP_PROTECTED_BRANCHES`, and the deny
  patterns in `config.sh` (deploys, from the cloud presets);
- every Bash call must be one command: no `&&`, `;`, newlines between commands or heredocs (`single-command.py`), so
  each can be auto-approved by a permission rule;
- the Stop hook checks what the session changed (format, lint, typecheck, related tests, docs links) before it ends.

That's usually what a team wants. A teammate can turn the verifier off for one session with `SP_VERIFY_OFF=1 claude`,
or any hook with `/hooks`.

## Team-wide Claude Code settings

The same committed `settings.json` can carry other settings the pipeline benefits from. The useful one is the
[1-hour prompt cache](../README.md#recommended-a-1-hour-prompt-cache-for-the-lead):

```json
{ "promptCacheTtl": "1h" }
```

Keep personal settings (model, output style, permissions only you want) in each person's `~/.claude/settings.json`
or the repo's `.claude/settings.local.json` (personal, not committed).

## Updating

From an updated clone of this template:

```bash
git -C ~/src/claude-story-pipeline pull
./install.sh --project ~/src/shop           # updates what nobody changed; keeps and lists what the team changed
./install.sh --force --project ~/src/shop   # also replaces those, keeping each as <file>.bak
```

`.claude/hooks/story-pipeline/install-manifest.txt` records what the last install wrote, so a rerun can tell the
team's edits from upgrades. Commit it with the rest of `.claude/`, so whoever runs the next update gets the same
answer. Read the template's `CHANGELOG.md` for any step to do by hand, review `git diff -- .claude`, delete the
`.bak` files, and open a PR. `config.sh` and the agents you added are never overwritten.
Run the hook tests in the template clone (`bash hooks/story-pipeline/tests/run.sh`) before you update: the project
install doesn't carry them.

## Switching from a user install

Claude Code would load both: your user hooks and the project's hooks both fire (each check runs twice), and for the
skill, a personal `~/.claude/skills/story-pipeline` wins over the project's. `install.sh --project` warns when it sees
a user install. To switch:
1. Remove the story-pipeline entries from `~/.claude/settings.json` `hooks`.
2. Delete `~/.claude/skills/story-pipeline` and `~/.claude/agents/sp-{qa,developer,reviewer}.md` (and any `sp-*`
   agents you copied in, once they're in the repo).
3. Keep `~/.claude/hooks/story-pipeline` only if other repositories still use it; otherwise delete it. If they do,
   keep its hooks registered and make its `SP_REPO_PATTERN` stop matching this repo, so only the project's hooks act
   here.

## Why not a plugin?

A Claude Code plugin can package skills, agents and hooks too, and a repo can enable it for the team. It's a
reasonable next step, but it changes more: plugin skills and agents get a namespace prefix (every dispatch name in the
skill changes), the plugin's directory isn't available to the Bash commands agents run, and each repo still needs its
own `config.sh`. The project install keeps the same files and names as the user install.
