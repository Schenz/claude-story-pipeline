# The red phase

In a project with `RED=1`, every code task starts with the project's developer agent writing stubs and **criterion
tests** that must fail *for the right reason*: an assertion, or the stub's "not implemented". It stops there, and
the SubagentStop hook judges that stop: a test that fails because of a typo, an import error or a compile error
proves nothing, so the hook rejects it. Then the lead resumes the same agent (`SP_MODE=green`) to make the tests
pass without touching them.

The hook can only judge this from a machine-readable test report. That's the one stack-specific piece: each red
project needs its test runner to write the **contract JSON** below.

## The contract

```json
{
  "testResults": [
    {
      "name": "/abs/path/to/orders.test.ts",
      "status": "failed",
      "message": "",
      "assertionResults": [
        { "status": "failed", "failureMessages": ["AssertionError: expected 1 to be 2\n    at ..."] },
        { "status": "passed", "failureMessages": [] }
      ]
    }
  ]
}
```

- One `testResults` entry per test file. `name` is the file's absolute path; the hook matches criterion tests
  (repo-relative) as a suffix of it.
- A file with `status: "failed"` and no failed assertion in it failed to load (`message` says why): always the wrong
  reason. A `message` next to failed assertions is fine (Jest repeats the failures there).
- For each failed assertion, the **first line** of `failureMessages[0]` is judged, with terminal colors stripped. It's
  the right reason if it matches `AssertionError|expected .+ to |expect\(|not implemented`, or the project's
  `RED_REASON_REGEX`.
- Any other test file in the report that failed means "existing tests must stay green".

This is exactly what vitest (`--reporter=json --outputFile.json=<file>`) and Jest (`--json --outputFile=<file>`)
write, which is why the `typescript` preset has `RED=1` out of the box.

## Turning it on for a project

```bash
SP_<NAME>_RED=1
SP_<NAME>_TEST_JSON_ARGS="<args that make TEST_RELATED_CMD write the report to {json}>"
SP_<NAME>_RED_REASON_REGEX='<your assertion library’s failure prefixes>'
```

In red mode the verifier runs `TEST_RELATED_CMD TEST_JSON_ARGS <files>`, with `{json}` replaced by a temp file. If the
runner can't write the contract itself, `TEST_RELATED_CMD` becomes an adapter: run the tests, convert the runner's own
report, write it to the path. The adapter belongs in the repo (`scripts/`), so it's versioned with the test setup.

### A converter skeleton

All three adapters below have the same shape: run the tests with the runner's own machine output, then convert.
Here's the skeleton for the conversion; adapt the parsing.

```python
#!/usr/bin/env python3
"""Convert <runner> output to the story-pipeline red-phase contract. Usage: to-contract.py <runner-report> <out.json>"""
import json, os, sys

def convert(report_path):
    files = {}  # abs test file path -> {"name", "status", "message", "assertionResults"}
    # ... parse the runner's report; for each test case:
    #   f = files.setdefault(abs_path, {"name": abs_path, "status": "passed", "message": "", "assertionResults": []})
    #   f["assertionResults"].append({"status": "failed" or "passed", "failureMessages": [message] or []})
    #   if failed: f["status"] = "failed"
    # ... and for a file that failed to load or compile: f["message"] = "<the error>"
    return {"testResults": list(files.values())}

json.dump(convert(sys.argv[1]), open(sys.argv[2], "w"))
```

### .NET (xUnit, NUnit, MSTest)

`dotnet test --logger "trx;LogFileName=<file>"` writes a TRX (XML) report. Each `UnitTestResult` has `outcome`
(`Passed` / `Failed`) and, when failed, `Output/ErrorInfo/Message`. Map each test to its source file with the test
class name (`TestDefinitions/UnitTest/TestMethod/@className`) → the `.cs` file that declares it, or keep one entry per
class and name criterion tests by their class file. A build failure produces no TRX at all: the hook reports "tests did
not run" with the build output, which is the right outcome.

**Wiring an adapter.** `TEST_JSON_ARGS` is inserted between the command and the files, so let the adapter script take
an optional `--report <path>` first:

```bash
sp_project api src/Api csharp
SP_API_RED=1
SP_API_TEST_RELATED_CMD="bash ../../scripts/dotnet-tests.sh"   # relative to the project dir
SP_API_TEST_JSON_ARGS="--report {json}"
SP_API_RED_REASON_REGEX='Assert\.|Expected|NotImplementedException|not implemented'
```

Green mode runs `bash ../../scripts/dotnet-tests.sh <files>`; red mode runs
`bash ../../scripts/dotnet-tests.sh --report <temp file> <files>` (the temp file has no `.json` suffix, so test for
the flag, not the extension). The script checks whether `$1` is `--report`. If it is, it takes the path from `$2` and
runs `dotnet test --logger "trx;LogFileName=r.trx" --results-directory <tmp>`, converts the TRX to the
contract at that path, and exits with `dotnet test`'s status. Otherwise it just runs the tests.

### pytest

`pytest --junitxml=<file>` (built in) or the `pytest-json-report` plugin. In JUnit XML, each `testcase` has `file` (or
`classname`) and a `failure` child with a `message` when it failed; collection errors appear as an `error` element,
which maps to `message` (the wrong reason). Set `RED_REASON_REGEX='AssertionError|assert |NotImplementedError'`.

### Go

`go test -json ./pkg/...` writes one JSON event per line: `{"Action":"fail","Package":"…","Test":"TestX","Output":…}`.
Collect `Output` lines per test, and map tests to files with `go test -list` or by the `_test.go` file that declares
`func TestX`. A compile error shows as a package-level `fail` with no tests: map it to `message`. Stubs
`panic("not implemented")`, so `not implemented` matches.

## Try it

From a scratch branch in the clone, with a criterion test you just wrote and committed on its own (the check covers
everything since `HEAD~1`, and red mode still runs format, lint and typecheck on it, so it must be clean for those):

```bash
echo '{"cwd":"/tmp","session_id":"try"}' | SP_VERIFY_ROOT="$PWD" SP_VERIFY_BASE=$(git rev-parse HEAD~1) \
  SP_VERIFY_MODE=red SP_VERIFY_CRITERION=<repo-relative test path> SP_VERIFY_KEY=try \
  ~/.claude/hooks/story-pipeline/verify.sh
cat "${TMPDIR:-/tmp}/sp-verify/try.verdict"
```

`passed` means the hook accepted the red. `blocked` prints why: `did not fail`, `wrong failure reason: …`,
`suite failed to load`, or `tests did not run` with the runner's last 20 lines.

## Without a red phase

`RED=0` is a fine place to stay. The project's tasks go to its developer agent in build mode, which writes the test,
sees it fail, then makes the change, in one dispatch. You lose the independent check that the test fails for the
right reason before any product code exists, and the cross-role handoff that keeps the developer from writing tests to
fit the code. Infra projects stay `RED=0` on purpose: a stub in a stack breaks every synth test at once, which proves
nothing.
