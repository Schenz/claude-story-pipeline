# Preset: Python with uv, ruff, pyright and pytest. A starting point, not a tested recipe.
# Use: sp_project <name> <dir> python, then override any SP_<NAME>_<KEY> after it (docs/projects.md).
sp_set CODE_REGEX '\.pyi?$'
sp_set TOOL uv
sp_set DEPS_DIR .venv
sp_set INSTALL_CMD "uv sync --frozen"
sp_set FORMAT_CMD "uv run ruff format --check"
sp_set FORMAT_FIX_CMD "uv run ruff format"
sp_set LINT_CMD "uv run ruff check"
sp_set TYPECHECK_CMD "uv run pyright"
# pytest has no built-in "related tests": pytest-testmon picks the tests affected by the change. Without it, run the
# suite: 'f() { uv run pytest -q; }; f'
sp_set TEST_RELATED_CMD 'f() { uv run pytest -q --testmon; }; f'
sp_set TEST_FILE_CMD "uv run pytest -q"
sp_set FULL_CMD "uv run ruff check . && uv run pyright && uv run pytest -q"
# Red phase is off until you add a pytest-to-contract adapter (docs/red-phase.md, "pytest").
sp_set RED 0
sp_set RED_REASON_REGEX 'AssertionError|assert |NotImplementedError|not implemented'
sp_guard_deny_task '(^|[[:space:]/])(pip|pip3)([[:space:]]+[^[:space:]]+)*[[:space:]]+(install|uninstall)([[:space:]]|$)'
sp_guard_deny_task '(^|[[:space:]/])(uv|poetry|pdm)([[:space:]]+[^[:space:]]+)*[[:space:]]+(add|remove|sync|lock|install|update)([[:space:]]|$)'
