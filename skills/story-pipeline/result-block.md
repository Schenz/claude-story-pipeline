# Result block

Every build agent (`sp-qa` in red, the project's developer agent in green/refactor or build, and any role agent you
add) ends its final message with exactly one fenced `sp-result` block. The lead reads it; the Stop-hook verifier
checks the claims independently. The core agent files (`sp-qa`, `sp-developer`) mirror the template below; keep them
in sync. Agents that extend `sp-developer` get it from there.

````
```sp-result
status: done | blocked | test-wrong
task: T<n>
phase: red | green | refactor | build
commits: <full sha> <subject>  (one per line)
files: <repo-relative paths>
tests: <path> criterion|guard  (red only; one per line)
commands: <command> → exit <code>  (one per line, trimmed)
notes: <anything unverified, or why blocked/test-wrong>
```
````

- The block is the last thing in the final message. Standalone (non-pipeline) use writes `task: -`.
- `phase: build` is a project without a red phase (`RED=0`): the developer ran its own test-first loop.
- `commits:` full 40-char SHAs from `git -C <worktree> rev-parse HEAD`, not abbreviated.
- `status: test-wrong` is for green: a given test cannot be right. Say which test and why in `notes:`. Don't edit it.
- `status: blocked`: say what is missing in `notes:`.
- `tests:` is red only. `criterion` tests must fail for the right reason (an assertion or `not implemented`). `guard`
  tests pin existing behavior and may pass.
- List every command you ran, with its exit code. Put anything you did not run or could not verify in `notes:`.
