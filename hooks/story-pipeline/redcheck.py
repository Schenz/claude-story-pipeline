#!/usr/bin/env python3
"""Red-phase judge: did QA's new tests fail for the right reason?

Why it is shaped this way: verify.sh needs a deterministic yes/no on the test run, so a test that fails because of a
typo or a missing module cannot pass as "red". It reads the contract JSON (docs/red-phase.md): the shape vitest's
`--reporter=json` and Jest's `--json` write natively. Other runners need a small adapter that writes the same shape.
Usage:
  python3 -I redcheck.py <report.json> --criterion a.test.ts[,b.test.ts] [--reason <regex>] [--allow c.test.ts ...]
Paths are repo-relative and suffix-matched (on a "/" boundary) against the absolute testResults[].name. A failure
counts as the right reason when the first line of its message matches the built-in RIGHT regex or --reason (the
project's RED_REASON_REGEX). Problems print to stdout, one per line; exit 0 if none, 1 otherwise. Counts in the JSON
are ignored (a load error reports 0 failures). To disable: set the project's RED=0.
"""
import argparse
import json
import re
import sys

# Assertion failures (vitest, Jest, chai, node:assert) and the stubs' "not implemented".
RIGHT = re.compile(r"AssertionError|expected .+ to |expect\(|not implemented")
ANSI = re.compile(r"\x1b\[[0-9;]*m")  # Jest colors its messages unless run with --no-color


def first_line(s):
    s = ANSI.sub("", s or "").strip()
    return s.splitlines()[0] if s else ""


def matches(name, path):
    return name == path or name.endswith("/" + path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("json")
    ap.add_argument("--criterion", action="append", default=[])
    ap.add_argument("--reason", default="")
    ap.add_argument("--allow", nargs="*", action="extend", default=[])
    a = ap.parse_args()
    crit = [p for c in a.criterion for p in c.split(",") if p]
    allow = [p for c in a.allow for p in c.split(",") if p]
    extra = re.compile(a.reason) if a.reason else None

    def right(msg):
        return bool(RIGHT.search(msg) or (extra and extra.search(msg)))

    try:
        data = json.load(open(a.json))
        results = data["testResults"]
        assert isinstance(results, list)
    except Exception:
        print("tests did not run (no JSON report)")
        return 1

    problems = []

    def failed_msgs(r):
        return [(x.get("failureMessages") or [""])[0] for x in r.get("assertionResults") or []
                if x.get("status") == "failed"]

    def suite_error(r):
        # A load error is a failed file with no failed test in it. Jest also fills `message` with the failures of a
        # file that loaded fine, so a message alongside failed tests isn't one.
        return (r.get("status") == "failed" and not failed_msgs(r)
                and (bool(first_line(r.get("message"))) or not r.get("assertionResults")))

    for f in crit:
        rs = [r for r in results if matches(r.get("name", ""), f)]
        if not rs:
            problems.append(f"criterion test {f} not run")
            continue
        bad, nfail = [], 0
        for r in rs:
            if suite_error(r):
                problems.append(f"{f}: suite failed to load: {first_line(r.get('message')) or r.get('status')}")
                nfail += 1
                continue
            for m in failed_msgs(r):
                nfail += 1
                if not right(first_line(m)):
                    bad.append(first_line(m))
        if nfail == 0:
            problems.append(f"criterion test {f} did not fail")
        for m in bad:
            problems.append(f"{f}: wrong failure reason: {m}")

    for r in results:
        n = r.get("name", "")
        if any(matches(n, p) for p in crit + allow):
            continue
        if r.get("status") == "failed" or failed_msgs(r):
            problems.append(f"{n}: existing tests must stay green")

    print("\n".join(problems))
    return 1 if problems else 0


sys.exit(main())
