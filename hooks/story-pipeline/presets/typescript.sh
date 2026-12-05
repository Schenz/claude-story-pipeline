# Preset: TypeScript / JavaScript with pnpm, vitest, prettier, eslint and tsc.
# Use: sp_project <name> <dir> typescript, then override any SP_<NAME>_<KEY> after it (docs/projects.md).
# Commands run inside the project dir; files are appended relative to it.
# npm/yarn/bun, Jest, Biome or oxc: see the "TypeScript variants" table in docs/projects.md.
sp_set CODE_REGEX '\.(ts|tsx|mts|cts|vue|svelte|js|jsx|mjs|cjs)$'
sp_set RED 1
sp_set TOOL pnpm
sp_set DEPS_DIR node_modules
sp_set INSTALL_CMD "pnpm install --frozen-lockfile"
sp_set FORMAT_CMD "pnpm exec prettier --check"
sp_set FORMAT_FIX_CMD "pnpm exec prettier --write"
sp_set LINT_CMD "pnpm exec eslint"
sp_set TYPECHECK_CMD "pnpm exec tsc --noEmit"
sp_set TEST_RELATED_CMD "pnpm exec vitest related --run --passWithNoTests"
# Red phase: vitest writes the contract JSON itself (docs/red-phase.md).
sp_set TEST_JSON_ARGS "--reporter=default --reporter=json --outputFile.json={json}"
sp_set TEST_FILE_CMD "pnpm exec vitest run"
sp_set FULL_CMD "pnpm exec tsc --noEmit && pnpm exec vitest run"
# Only the lead changes dependencies: refuse installs and dependency edits inside task worktrees. Only options may
# come between the tool and the subcommand, so `pnpm exec vitest -t "can add items"` is not an `add`.
sp_guard_deny_task '(^|[[:space:]/])(pnpm|npm|yarn|bun)([[:space:]]+(-[^[:space:]]*|(-C|--dir|--prefix|--filter|-F|--cwd)[[:space:]]+[^[:space:]]+))*[[:space:]]+(install|i|ci|add|update|up|upgrade|remove|rm|uninstall|un)([[:space:]]|$)'
sp_guard_deny_task '^[[:space:]]*([^[:space:]]*/)?(yarn|bun)[[:space:]]*$'
