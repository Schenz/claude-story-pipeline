# Preset: Azure Bicep templates (e.g. infra/). docs/cloud.md covers AWS vs Azure. A starting point, not a tested
# recipe. Use: sp_project infra infra azure-bicep, then override any SP_INFRA_<KEY> after it (docs/projects.md).
# Needs the Azure CLI with Bicep (`az bicep install`). No red phase: infra tasks run their own test-first loop.
sp_set CODE_REGEX '\.(bicep|bicepparam)$'
sp_set RED 0
sp_set TOOL az
sp_set DEPS_DIR ""
sp_set INSTALL_CMD ""
sp_set FORMAT_CMD 'f() { for x in "$@"; do az bicep format --file "$x" --stdout | diff -q - "$x" >/dev/null || { echo "needs az bicep format: $x"; return 1; }; done; }; f'
sp_set FORMAT_FIX_CMD 'f() { for x in "$@"; do az bicep format --file "$x"; done; }; f'
sp_set LINT_CMD 'f() { for x in "$@"; do az bicep lint --file "$x" || return 1; done; }; f'
# Build every template: the compile is the type check.
sp_set TYPECHECK_CMD 'f() { find . -name "*.bicep" -not -path "*/node_modules/*" -print0 | xargs -0 -r -n1 az bicep build --stdout --file >/dev/null; }; f'
# Template tests, if you have them (PSRule for Azure, or what-if snapshots): set TEST_RELATED_CMD to run them.
sp_set TEST_RELATED_CMD ""
sp_set TEST_FILE_CMD ""
sp_set FULL_CMD 'f() { find . -name "*.bicep" -not -path "*/node_modules/*" -print0 | xargs -0 -r -n1 az bicep build --stdout --file >/dev/null; }; f'
# Nothing deploys from an agent session: the pipeline merges; your CD system deploys. `what-if` stays allowed.
sp_guard_deny '(^|[[:space:]/])az[[:space:]]+deployment[[:space:]]+(group|sub|mg|tenant)[[:space:]]+(create|delete)([[:space:]]|$)'
sp_guard_deny '(^|[[:space:]/])az[[:space:]]+group[[:space:]]+(create|delete)([[:space:]]|$)'
sp_guard_deny '(^|[[:space:]/])azd[[:space:]]+(up|deploy|provision|down)([[:space:]]|$)'
