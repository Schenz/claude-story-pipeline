# story-pipeline configuration. (SP_ = story-pipeline; the README's "Naming" section explains the prefix.)
# Copy to config.sh in this directory and edit (install.sh does the copy). It is sourced as bash by every hook and by
# run.sh, after the defaults in lib.sh, each time a checkout is resolved. Then config.local.sh in this directory is
# sourced too, if it exists: per-machine overrides (SP_HEAVY_SLOTS, paths). In a project install, config.sh is
# committed and shared by the team; config.local.sh is gitignored.
#
# As shipped, no project is declared, so the verifier checks only Markdown links. Tailoring it to your repository is
# docs/tailoring.md; the project reference (every key, the presets, multi-project repos) is docs/projects.md.
#
# Command strings run through bash: quotes, `&&` and `VAR=value` prefixes work. Where a command takes files, they are
# appended after it, each one quoted, relative to the project dir. While this file runs, SP_ROOT is the checkout's top
# level and SP_ORIGIN its `origin` URL (both empty when no checkout is known yet).

# --- Which repository ------------------------------------------------------------------------------------------
# ERE matched against `git remote get-url origin`. The hooks act only in matching checkouts; empty = they do nothing.
SP_REPO_PATTERN='github\.com[:/]your-org/your-repo(\.git)?$'
# owner/repo, for `gh --repo`.
SP_GH_REPO=your-org/your-repo
# The primary clone. Story and task worktrees live in SP_WORKTREES_ROOT, a sibling directory, never inside the clone
# (compilers and test runners in a nested worktree read the outer clone's config). Unset, they default to the main
# worktree of the checkout in use and "<that>.worktrees". A user install should set both: the lead runs outside any
# checkout, and the guard needs the worktrees root to recognize commands there. A project install leaves them unset
# here (each person's paths differ) and sets them in config.local.sh only if they live elsewhere.
SP_PRIMARY_CLONE="$HOME/src/your-repo"
SP_WORKTREES_ROOT="$SP_PRIMARY_CLONE.worktrees"
# Story branches start from origin/$SP_BASE_BRANCH and PR back into it.
SP_BASE_BRANCH=main
# Space-separated. The guard refuses direct pushes to these.
SP_PROTECTED_BRANCHES="main"
# The knowledge base: `recall` reads it at intake and review, `compound` adds what each story learned before merge.
# Relative (to the repo root): committed with each story's PR, so the whole team's stories learn from each other.
# Absolute: a personal one outside the repo, never committed. Empty: no recall or compound steps.
SP_KNOWLEDGE_DIR=docs/knowledge
# How many heavy checks (typecheck, test runs) may run at once, across every session and agent. Size it to your RAM:
# a big TypeScript or .NET build can take several GB.
SP_HEAVY_SLOTS=2

# --- Projects --------------------------------------------------------------------------------------------------
# sp_project <name> <dir> [preset]. <name> is lowercase; it's also the `role:` of the plan's tasks for that project.
# <dir> is repo-relative (. = the repo root). Each changed file belongs to the deepest project dir that contains it
# and whose CODE_REGEX matches. Presets: typescript, csharp, python, go, aws-cdk, azure-bicep, terraform
# (presets/*.sh). Override any key after the line: SP_<NAME>_<KEY>=... (docs/projects.md lists them all).
#
# One TypeScript app at the root:
# sp_project app . typescript
#
# A TypeScript front end, a C# API, and Azure infra:
# sp_project web . typescript
# sp_project api src/Api csharp
# sp_project infra infra azure-bicep
# SP_API_AGENT=sp-cs-developer          # after copying examples/agents/sp-cs-developer.md into agents/
# SP_INFRA_AGENT=sp-infra-azure         # after copying examples/agents/sp-infra-azure.md

# --- Repo-wide checks ------------------------------------------------------------------------------------------
# A light whole-repo check with no file arguments, run by the verifier and the docs gate (a naming or license-header
# script, say). Empty = none.
SP_EXTRA_CHECK_CMD=""
# Changed .md files always get a relative-link check. Files matching this ERE (repo-relative) are mirrored into
# GitHub issue bodies and must name roles, not people: they're also checked against SP_NAMES_FILE (one ERE per line,
# # comments allowed). Empty = no mirrored files.
SP_MIRRORED_REGEX=""
SP_NAMES_FILE="$SP_HOOKS_DIR/mirrored-names.txt"   # this directory; untracked in a project install

# --- Guard -----------------------------------------------------------------------------------------------------
# Presets add their own patterns (dependency changes in task worktrees; deploy/apply commands everywhere). Add yours:
# sp_guard_deny '(^|[[:space:]])kubectl[[:space:]]+(apply|delete)([[:space:]]|$)'   # anywhere in a configured checkout
# sp_guard_deny_task '(^|[[:space:]])make[[:space:]]+deps([[:space:]]|$)'           # only inside task worktrees

# --- Several repositories --------------------------------------------------------------------------------------
# Match them all in SP_REPO_PATTERN, then branch on SP_ORIGIN. SP_ORIGIN is empty when the lead runs outside any
# checkout (in a worktrees root), so keep SP_WORKTREES_ROOT for your main repo in the defaults above.
#
# SP_REPO_PATTERN='github\.com[:/]your-org/(web-app|api)(\.git)?$'
# case "$SP_ORIGIN" in
# 	*your-org/api*)
# 		SP_GH_REPO=your-org/api
# 		SP_PRIMARY_CLONE="$HOME/src/api"; SP_WORKTREES_ROOT="$SP_PRIMARY_CLONE.worktrees"
# 		SP_BASE_BRANCH=develop; SP_PROTECTED_BRANCHES="develop main"
# 		sp_project api . csharp
# 		;;
# 	*)
# 		sp_project web . typescript
# 		;;
# esac
