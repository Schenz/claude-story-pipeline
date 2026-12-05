# Preset: Terraform (or OpenTofu: replace `terraform` with `tofu`), for AWS, Azure or any provider. docs/cloud.md
# covers the choice. A starting point, not a tested recipe.
# Use: sp_project infra infra terraform, then override any SP_INFRA_<KEY> after it (docs/projects.md).
# No red phase: infra tasks run their own test-first loop (`terraform test` assertions first, then the change).
sp_set CODE_REGEX '\.(tf|tfvars|tftest\.hcl)$'
sp_set RED 0
sp_set TOOL terraform
sp_set DEPS_DIR .terraform
sp_set INSTALL_CMD "terraform init -backend=false -input=false"
sp_set FORMAT_CMD "terraform fmt -check"
sp_set FORMAT_FIX_CMD "terraform fmt"
sp_set LINT_CMD ""   # e.g. 'f() { tflint; }; f' if you use tflint
sp_set TYPECHECK_CMD "terraform validate -no-color"
sp_set TEST_RELATED_CMD 'f() { terraform test -no-color; }; f'
sp_set TEST_FILE_CMD 'f() { terraform test -no-color -filter="$1"; }; f'
sp_set FULL_CMD "terraform validate -no-color && terraform test -no-color"
# Nothing applies from an agent session: the pipeline merges; your CD system applies. `plan` stays allowed.
sp_guard_deny '(^|[[:space:]/])(terraform|tofu)([[:space:]]+-[^[:space:]]+)*[[:space:]]+(apply|destroy|import)([[:space:]]|$)'
sp_guard_deny '(^|[[:space:]/])(terraform|tofu)([[:space:]]+-[^[:space:]]+)*[[:space:]]+state[[:space:]]+(rm|mv|push)([[:space:]]|$)'
