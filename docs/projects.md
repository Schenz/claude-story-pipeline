# Projects

A repository is a list of **projects**. A project is a directory with one toolchain: its own format, lint, typecheck
and test commands, its own developer agent, and whether it has a red phase. A single-language repo has one project at
`.`; a TypeScript front end with a C# API and Terraform has three.

## Declaring one

In `~/.claude/hooks/story-pipeline/config.sh`:

```bash
sp_project <name> <dir> [preset]
SP_<NAME>_<KEY>=<value>        # any number of overrides, after the sp_project line
```

- `<name>`: lowercase letters, digits and `_`, starting with a letter. It's the `role:` of the project's tasks in the
  plan, and it becomes part of variable names (`api` → `SP_API_*`). A few names are reserved because they'd collide
  with the hooks' own variables (`verify`, `heavy`, `story`, `base`, …); `sp_project` says so if you pick one.
- `<dir>`: repo-relative, `.` for the root. Commands run from this directory, and files are passed relative to it.
- `[preset]`: a file in `hooks/story-pipeline/presets/` that fills in the keys. Anything after the line overrides it.

## How a file finds its project

For each changed file, the hooks and `run.sh` pick the project with the **deepest `DIR` that contains the file and
whose `CODE_REGEX` matches it**. So with `web` at `.` and `api` at `src/Api`:

| File | Project | Why |
|---|---|---|
| `src/Api/Orders/Order.cs` | `api` | deepest dir, `.cs` matches the csharp regex |
| `src/Api/tools/gen.ts` | `web` | `api`'s regex doesn't match `.ts`, so it falls back to `web` |
| `src/app/page.tsx` | `web` | only `web` contains it |
| `src/Api/appsettings.json` | none (for code checks) | no regex matches; `integrate` still runs `api`'s full check because the file is under its dir |
| `README.md` | none | Markdown goes to the docs gate instead |

`run.sh -C <clone> owner <files>` prints the owner of each file. The verifier ignores files under a project's `DEPS_DIR`
(`run.sh` doesn't filter them).

## Keys

Every key is optional. Empty means "this check is off" for that project.

| Key | Used by | Meaning |
|---|---|---|
| `DIR` | all | set by `sp_project` |
| `CODE_REGEX` | routing | ERE on the project-relative path. Without it, the project owns no code files |
| `AGENT` | the lead | developer agent for the project's tasks; default `sp-developer` |
| `RED` | the lead, verifier | `1`: tasks get a red phase (the developer's first stop) and the verifier judges it; `0` (default): build mode |
| `TOOL` | verifier | a binary that must be on `PATH`; without it, the project's checks are skipped and named |
| `DEPS_DIR` | verifier | a directory (relative to `DIR`) that must exist (installed deps); files under it are ignored |
| `INSTALL_CMD` | `run.sh install` | how the lead installs a fresh worktree |
| `FORMAT_CMD` | verifier, `run.sh format` | light; changed files appended. Must fail when a file needs formatting |
| `FORMAT_FIX_CMD` | `run.sh format-fix` | light; named in the verifier's failure message |
| `LINT_CMD` | verifier, `run.sh lint` | light; changed files appended |
| `TYPECHECK_CMD` | verifier, `run.sh typecheck` | heavy; compile or type-check the project, no file arguments |
| `PRE_TEST_CMD` | before tests | runs before every test command (keep it cheap or guard it, e.g. generate types if missing). Its output and exit status are discarded, so check it by hand once |
| `TEST_RELATED_CMD` | verifier, `run.sh test-related` | heavy; tests related to the changed files (appended) |
| `TEST_JSON_ARGS` | verifier (red) | inserted before the files in red mode; `{json}` becomes the report path ([red-phase.md](red-phase.md)) |
| `RED_REASON_REGEX` | verifier (red) | extra failure messages that count as the right reason (your assertion library's) |
| `TEST_FILE_CMD` | `run.sh test-file` | heavy; re-run one test file (the lead's flake check) |
| `FULL_CMD` | `run.sh full`, `integrate` | heavy, takes every slot; the integration check after each wave. Empty: `integrate` runs typecheck + related tests instead |

**Light** checks run directly on the changed files and should take seconds. **Heavy** checks hold one of the
`SP_HEAVY_SLOTS` memory slots (`FULL_CMD` takes all of them) and may wait for one.

**Limits in the verifier.** A light check is killed after 120 s and counts as a failure. A heavy check is capped at
`SP_VERIFY_CAP` (300 s) and blocks with "timed out" when it hits it. Everything in one stop shares the budget
`SP_VERIFY_DEADLINE` (570 s, under the hook's 600 s timeout): heavy checks wait for a slot only while the budget
allows, and a light check that would start too late is skipped. A check skipped for want of time or a slot, or because
the project's `TOOL` or `DEPS_DIR` is missing, doesn't block: the stop passes with a note naming it, and the verdict is
`skipped:<checks>`, which the lead must run itself before accepting.

### Writing commands

- They run with `bash -c` from the project's directory. Quotes, `&&`, pipes and `VAR=value` prefixes work.
- Where a check takes files, they're appended after the command, each one quoted, relative to the project dir.
- A tool that doesn't take files, or takes packages instead, gets a shell function that reshapes the arguments:

  ```bash
  # run the whole suite, ignoring the file list
  SP_API_TEST_RELATED_CMD='f() { dotnet test --no-restore; }; f'
  # Go: test the packages the changed files are in
  SP_SVC_TEST_RELATED_CMD='f() { go test $(printf "./%s\n" "$@" | xargs -n1 dirname | sort -u); }; f'
  # a formatter that exits 0 even when files need formatting
  SP_SVC_FORMAT_CMD='f() { out=$(gofmt -l "$@"); [ -z "$out" ] || { echo "$out"; return 1; }; }; f'
  ```

- Every command must exit non-zero on failure. The verifier shows the last 40 lines of its output.
- Exclude tests that fail locally but pass in CI in the command itself (`vitest --exclude`, `dotnet test --filter`,
  `pytest --deselect`), not by ignoring failures.

## Presets

| Preset | Stack | Red | Notes |
|---|---|---|---|
| `typescript` | pnpm, vitest, prettier, eslint, tsc | 1 | vitest writes the red report natively |
| `csharp` | dotnet CLI | 0 | build doubles as lint (analyzers); related tests = the whole suite until you write a mapper |
| `python` | uv, ruff, pyright, pytest | 0 | related tests via `pytest-testmon` |
| `go` | gofmt, golangci-lint, go vet, go test | 0 | related tests = the changed packages |
| `aws-cdk` | the typescript preset + `cdk synth` | 0 | adds guard patterns for `cdk deploy` and CloudFormation writes |
| `azure-bicep` | `az bicep` format/lint/build | 0 | adds guard patterns for `az deployment … create` and `azd up` |
| `terraform` | fmt, validate, `terraform test` | 0 | adds guard patterns for `apply`, `destroy`, `state rm` |

The hook tests exercise the presets with fake tools only. `typescript` is closest to what has run in practice
(its vitest red phase has; its prettier/eslint/tsc defaults are the common choice, not the tested one). Treat every
preset as a starting point and check each command by hand (`run.sh -C <clone> <check>`) on a clean checkout before
trusting it. A preset is a few `sp_set KEY value` lines plus guard patterns;
read it before you use it.

### TypeScript variants

| You use | Override |
|---|---|
| npm | `TOOL=npm`, `INSTALL_CMD="npm ci"`, `npx` in place of `pnpm exec` |
| yarn / bun | `TOOL`, `INSTALL_CMD="yarn install --immutable"` / `"bun install --frozen-lockfile"`, and `yarn` / `bunx` in the commands |
| Jest | `TEST_RELATED_CMD="npx jest --findRelatedTests --passWithNoTests"`, `TEST_JSON_ARGS="--json --outputFile={json}"`, `TEST_FILE_CMD="npx jest"` |
| Biome | `FORMAT_CMD="pnpm exec biome format"`, `FORMAT_FIX_CMD="pnpm exec biome format --write"`, `LINT_CMD="pnpm exec biome lint"` |
| oxc | `FORMAT_CMD="pnpm exec oxfmt --check"`, `LINT_CMD="pnpm exec oxlint"` |
| a monorepo `check` script | `TYPECHECK_CMD="pnpm -s typecheck"`, `FULL_CMD="pnpm -s check"` |
| Nuxt / SvelteKit generated types | `PRE_TEST_CMD='[ -f .nuxt/tsconfig.json ] \|\| pnpm exec nuxt prepare'` |

### C#

The `csharp` preset runs `dotnet test` on everything for "related tests". For a large solution, put a small script in
the repo (say `scripts/related-tests.sh`) that takes the changed files, finds the `.csproj` above each one, finds the
test projects that reference those, and runs `dotnet test` on just them. Then point the key at it:
`SP_API_TEST_RELATED_CMD="bash ../../scripts/related-tests.sh"` (relative to the project dir). Keep the script in the
repo, so CI and people can use it too.

## Writing a preset

Copy the closest file in `hooks/story-pipeline/presets/` to `presets/<name>.sh` (in `~/.claude/hooks/...`, and in your
fork of this repo if you share it). Use `sp_set KEY value` for each key and `sp_guard_deny_task` / `sp_guard_deny` for
guard patterns. `tests/presets.test.sh` loads every preset and checks its guard patterns compile; run it after
adding one.

## Several repositories, one config

`config.sh` is bash and runs once per checkout with `SP_ORIGIN` set, so branch on it. Outside any checkout (a user
install's lead in a worktrees root) `SP_ORIGIN` is empty and the default branch applies, so set the main repo's
paths before the `case`:

```bash
SP_REPO_PATTERN='github\.com[:/]acme/(shop|billing)(\.git)?$'
SP_PRIMARY_CLONE=~/src/shop; SP_WORKTREES_ROOT=~/src/shop.worktrees
case "$SP_ORIGIN" in
  *acme/billing*) SP_GH_REPO=acme/billing; SP_PRIMARY_CLONE=~/src/billing; SP_WORKTREES_ROOT=~/src/billing.worktrees
                  sp_project api . csharp ;;
  *)              SP_GH_REPO=acme/shop; sp_project web . typescript ;;
esac
```

## Adding a key

If a project needs a check that no key covers (a contract test, a schema diff), the quickest way is to add it to
`FULL_CMD` (runs once per wave) or to a function in `LINT_CMD` (runs on every stop):
`SP_WEB_LINT_CMD='f() { pnpm exec eslint "$@" && pnpm -s check:schema; }; f'`. A real new key means adding it to `SP_PROJECT_KEYS` in `lib.sh`, running it in `verify.sh` and `run.sh`,
and a test in `tests/`.
