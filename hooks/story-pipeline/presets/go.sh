# Preset: Go with gofmt, golangci-lint, go vet and go test. A starting point, not a tested recipe.
# Use: sp_project <name> <dir> go, then override any SP_<NAME>_<KEY> after it (docs/projects.md).
sp_set CODE_REGEX '\.go$'
sp_set TOOL go
sp_set DEPS_DIR ""
sp_set INSTALL_CMD "go mod download"
# gofmt -l exits 0 even when files need formatting, so fail on any output.
sp_set FORMAT_CMD 'f() { out=$(gofmt -l "$@"); [ -z "$out" ] || { echo "needs gofmt:"; echo "$out"; return 1; }; }; f'
sp_set FORMAT_FIX_CMD "gofmt -w"
sp_set LINT_CMD 'f() { golangci-lint run $(printf "./%s\n" "$@" | xargs -n1 dirname | sort -u); }; f'
sp_set TYPECHECK_CMD "go vet ./..."
# Related tests: the packages the changed files are in.
sp_set TEST_RELATED_CMD 'f() { go test $(printf "./%s\n" "$@" | xargs -n1 dirname | sort -u); }; f'
sp_set TEST_FILE_CMD 'f() { go test "./$(dirname "$1")"; }; f'
sp_set FULL_CMD "go vet ./... && go test ./..."
# Red phase is off until you add a `go test -json`-to-contract adapter (docs/red-phase.md, "Go").
sp_set RED 0
sp_set RED_REASON_REGEX 'Error Trace|expected|got|not implemented'
sp_guard_deny_task '(^|[[:space:]/])go[[:space:]]+(get|install)([[:space:]]|$)'
sp_guard_deny_task '(^|[[:space:]/])go[[:space:]]+mod[[:space:]]+(tidy|edit)([[:space:]]|$)'
