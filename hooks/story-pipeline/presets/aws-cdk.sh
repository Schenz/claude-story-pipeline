# Preset: AWS CDK app in TypeScript (its own package root, e.g. infra/). docs/cloud.md covers AWS vs Azure.
# Use: sp_project infra infra aws-cdk, then override any SP_INFRA_<KEY> after it (docs/projects.md).
# Starts from the typescript preset, then switches red off: a stub in a stack breaks every synth test, which proves
# nothing, so infra tasks run their own test-first loop (assertion first, then the change).
. "$SP_HOOKS_DIR/presets/typescript.sh"
sp_set RED 0
sp_set TEST_JSON_ARGS ""
sp_set FULL_CMD "pnpm exec tsc --noEmit && pnpm exec vitest run && pnpm exec cdk synth -q"
# Nothing deploys from an agent session: the pipeline merges; your CD system deploys.
sp_guard_deny '(^|[[:space:]/])cdk[[:space:]]+(deploy|destroy|bootstrap)([[:space:]]|$)'
sp_guard_deny '(^|[[:space:]/])aws[[:space:]]+cloudformation[[:space:]]+(deploy|create-stack|update-stack|delete-stack|execute-change-set)([[:space:]]|$)'
