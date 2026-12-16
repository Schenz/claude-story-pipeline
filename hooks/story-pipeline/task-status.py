#!/usr/bin/env python3
"""Accept-phase check for the story-pipeline lead: one call, every task in the wave.

Why it exists: the lead's turns re-read a context of several hundred thousand tokens, and before this script it spent
10-13 tool calls per dispatched agent on bookkeeping (commit lists, porcelain, verdict reads, criterion diffs). The
rules are deterministic, so a script applies them and the lead reads one line per task.

Usage:
  python3 -I task-status.py T<n>=<task worktree>,<base sha>,<agents>[,<criterion test>;<criterion test>|-] ...
<agents> is `+`-joined agentIds from the Agent tool's result, oldest first. Every sp-result block those agents
reported counts (a SubagentHandback, or a final message holding the block). Per agent:
  <id>/red         count only its red blocks (the old attempt after a `test-wrong`)
  <id>@<key>       take the verdict from $SP_STATE/<key>.verdict, a hook run you did yourself (`lead-t<n>-<id>`)
The criterion list defaults to the tests the latest red block tags `criterion`; `-` turns the freeze check off (a
review-ordered fix round that adds a test to a criterion file).

One line per task:
  T<n> ACCEPT <phase> commits=<k> verdict=passed [red=<sha>]
  T<n> RUNNING <agent> hasn't reported (its report wakes you; after a session restart, it never will)
  T<n> WAIT <agent>: verdict not written yet; run `await-verdict.sh <agent>` with run_in_background
  T<n> VERIFY <agent>: verdict skipped:<checks>; run the checks yourself (waves.md section 4)
  T<n> FIX <reasons>   a fix round (waves.md section 10), or test-wrong / blocked handling
`red=` is the newest commit of the red blocks, by git order: the point green resumes from and test-wrong branches at.

Plan writes (the same call, so bookkeeping costs no extra lead turn):
  --plan <PLAN.draft.md>  under each checked T, add every sp-result block its agents reported that the T doesn't
                          hold yet (as returned, matched on the block's lines), and an ACCEPT or FIX line with the time;
                          set the T's last `agents:` line to the spec's agent list
  --note T<n>=<text>      add a line under T<n> (a review verdict, "merged into story at <sha>", a lead: line)
  --tick T<n>             tick T<n>'s checkbox (an H<n> or W<n> item too); --untick T<n> clears it (a reopen)
  --phase <name>          add `<name> <now>` to the `phases:` line ("wave 2 end")
  --log <text>            add `<now>: <text>` at the end of the Log
Each flag repeats. With --plan and no task specs, only the notes, ticks, phases and log are written. Every change goes in
one write; a T<n> with no `- [ ] T<n>` line in the plan changes nothing and exits 2.
Exit 0 when every task is ACCEPT, 1 otherwise; 2 on a usage error.
Env: SP_AWAIT_PROJECTS (transcripts root, default ~/.claude/projects), SP_STATE (verdicts), SP_HOOKS (this directory).
"""
import glob
import json
import os
import re
import subprocess
import sys
from datetime import datetime

HOOKS = os.environ.get("SP_HOOKS") or os.path.dirname(os.path.abspath(__file__))
PROJECTS = os.environ.get("SP_AWAIT_PROJECTS") or os.path.expanduser("~/.claude/projects")
STATE = os.environ.get("SP_STATE") or os.path.join(os.environ.get("TMPDIR") or "/tmp", "sp-verify")
FENCE = "```sp-result"
FIELDS = ("status", "task", "phase", "commits", "files", "tests", "commands", "notes")
SHA = re.compile(r"^([0-9a-f]{40})\b")


def git(wt, *args):
    r = subprocess.run(["git", "-C", wt, *args], capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def transcript(agent):
    hits = glob.glob(f"{PROJECTS}/*/*/subagents/agent-{agent}.jsonl")
    return hits[0] if hits else None


def records(path):
    with open(path, errors="replace") as f:
        for line in f:
            try:
                o = json.loads(line)
            except ValueError:
                continue
            if isinstance(o, dict):
                yield o


def texts(content, kind):
    if isinstance(content, str):
        return content if kind == "text" else ""
    return "\n".join(c.get("text", "") for c in content or [] if isinstance(c, dict) and c.get("type") == kind)


def reports(path):
    """Reports in order (hand-backs, or a classic final message holding the block), whether the agent has been
    running since the last one, and whether any report was a hand-back."""
    msgs, running, handed = [], False, False
    for o in records(path):
        content = (o.get("message") or {}).get("content")
        if o.get("type") == "assistant":
            hb = [c for c in content or [] if isinstance(c, dict) and c.get("type") == "tool_use"
                  and c.get("name") == "SubagentHandback"]
            if hb:
                msgs.append((hb[-1].get("input") or {}).get("message", ""))
                running, handed = False, True
            elif FENCE in texts(content, "text"):
                msgs.append(texts(content, "text"))
                running = False
            elif msgs:
                running = True
        elif o.get("type") == "user" and msgs and texts(content, "text").strip():
            running = True
    return msgs, running, handed


def parse_block(msg):
    # Agents sometimes drop the closing fence when the block ends the message.
    m = re.search(re.escape(FENCE) + r"[ \t]*\n(.*?)(?:```|\Z)", msg, re.S)
    if not m:
        return None
    block, cur = {k: [] for k in FIELDS}, None
    block["raw"] = [l.rstrip() for l in m.group(1).strip("\n").splitlines()]
    for line in m.group(1).splitlines():
        f = re.match(r"^(%s):\s*(.*)$" % "|".join(FIELDS), line)
        if f:
            cur = f.group(1)
            if f.group(2).strip():
                block[cur].append(f.group(2).strip())
        elif cur and line.strip():
            block[cur].append(line.strip())
    block["commits"] = [SHA.match(c).group(1) for c in block["commits"] if SHA.match(c)]
    return block


def phase_of(b):
    return (b["phase"] or [""])[0]


def verdict(agent, key):
    if key:
        try:
            return "verdict: " + open(os.path.join(STATE, f"{key}.verdict")).read().strip()
        except OSError:
            return f"verdict: none ({key}.verdict missing)"
    r = subprocess.run(["bash", f"{HOOKS}/await-verdict.sh", agent, "0"], capture_output=True, text=True,
                       env={**os.environ, "SP_AWAIT_PROJECTS": PROJECTS})
    return r.stdout.strip()


def check(spec):
    name, _, rest = spec.partition("=")
    parts = rest.split(",")
    agents = [a for a in (parts[2].split("+") if len(parts) > 2 else []) if a]
    if not re.fullmatch(r"T\w+", name) or len(parts) < 3 or not agents:
        raise ValueError(spec)
    wt, base = parts[0], parts[1]
    given = parts[3] if len(parts) > 3 else ""

    blocks = []
    return status_line(name, wt, base, given, agents, blocks), blocks


def status_line(name, wt, base, given, agents, blocks):
    last_agent, last_key, handed, running_line = None, None, False, None
    for i, a in enumerate(agents):
        a, _, key = a.partition("@")
        aid, _, only = a.partition("/")
        tp = transcript(aid)
        if not tp:
            return f"{name} FIX no transcript for agent {aid}"
        msgs, running, handed = reports(tp)
        for msg in msgs:
            b = parse_block(msg)
            if b and (not only or phase_of(b) == only):
                blocks.append(b)
        if i == len(agents) - 1:
            last_agent, last_key = aid, key
            if not msgs or running:
                running_line = f"{name} RUNNING {aid} hasn't reported (its report wakes you; after a session restart, it never will)"
    if running_line:
        return running_line
    if not blocks:
        return f"{name} FIX no sp-result block from {', '.join(agents)}"
    last = blocks[-1]
    status, phase = (last["status"] or ["?"])[0], phase_of(last)

    reasons = []
    if status != "done":
        reasons.append(f"status: {status}: {(last['notes'] or [''])[0][:200]}")
    rc, out = git(wt, "rev-list", "--topo-order", f"{base}..HEAD")
    if rc != 0:
        return f"{name} FIX git rev-list {base}..HEAD failed in {wt}"
    order = out.split()  # newest first
    actual, reported = set(order), {c for b in blocks for c in b["commits"]}
    if actual - reported:
        reasons.append("commits no block reports: " + " ".join(sorted(c[:12] for c in actual - reported)))
    if reported - actual:
        reasons.append("reported commits not on the branch: " + " ".join(sorted(c[:12] for c in reported - actual)))
    rc, dirty = git(wt, "status", "--porcelain")
    if dirty:
        reasons.append("uncommitted: " + " ".join(l[3:] for l in dirty.splitlines()[:5]))

    reds = [b for b in blocks if phase_of(b) == "red"]
    red_commits = {c for b in reds for c in b["commits"]}
    red = next((c for c in order if c in red_commits), None)  # newest red commit by git order, not by list order
    tagged = [t.split()[0] for t in (reds[-1]["tests"] if reds else []) if t.split()[-1:] == ["criterion"]]
    criterion = [] if given == "-" else ([c for c in given.split(";") if c] or tagged)
    if phase == "red":
        missing = [c for c in criterion if c not in tagged]
        if missing:
            reasons.append("criterion tests not tagged criterion: " + " ".join(missing))
    elif phase in ("green", "refactor") and given != "-":
        if not criterion:
            reasons.append("no criterion list: pass it, or `-` for a fix round that may change criterion files")
        else:
            since = red or base
            rc, changed = git(wt, "diff", "--name-only", f"{since}..HEAD", "--", *criterion)
            if changed:
                reasons.append(f"criterion tests changed after red {since[:12]}: " + " ".join(changed.split()))
    if reasons:
        return f"{name} FIX " + "; ".join(reasons)

    v = verdict(last_agent, last_key)
    tail = f" red={red}" if red else ""
    if v == "verdict: passed":
        return f"{name} ACCEPT {phase} commits={len(actual)} verdict=passed{tail}"
    if v == "verdict: timeout":
        return f"{name} WAIT {last_agent}: verdict not written yet; run `await-verdict.sh {last_agent}` with run_in_background"
    if v.startswith("verdict: skipped:"):
        return f"{name} VERIFY {last_agent}: {v[9:]}; run the checks yourself (waves.md section 4)"
    if v.startswith("await-verdict: no hand-back") or (not handed and v.startswith("await-verdict")):
        return f"{name} VERIFY {last_agent}: classic report; pass {last_agent}@agent-{last_agent} to read its verdict file"
    return f"{name} FIX {last_agent}: {v}"


def task_span(lines, name):
    """(start, end) of T<n>'s entry: its checkbox line through the line before the next entry or heading."""
    start = next((i for i, l in enumerate(lines) if re.match(r"^- \[[ x]\] %s\b" % re.escape(name), l)), None)
    if start is None:
        return None
    end = next((i for i in range(start + 1, len(lines)) if re.match(r"^(- \[|#)", lines[i])), len(lines))
    while end > start + 1 and not lines[end - 1].strip():
        end -= 1
    return start, end


def has_block(entry, raw):
    """The entry already holds this block: the same lines (matched stripped, so indent and an (old) mark don't
    matter), or, for a block with commits, the same phase: line followed by its first commits: line (a hand paste)."""
    body = [l.strip() for l in raw]
    held = [l.strip() for l in entry]
    if any(held[i:i + len(body)] == body for i in range(len(held) - len(body) + 1)):
        return True
    phase = next((l for l in body if l.startswith("phase:")), None)
    sha = next((m.group(1) for l in body if (m := SHA.match(l.removeprefix("commits:").strip()))), None)
    if not phase or not sha:
        return False
    return any(l == phase and any(sha in x for x in held[i + 1:i + 4]) for i, l in enumerate(held))


def write_plan(path, now, recorded, notes, ticks, unticks, phases, logs, agents_of):
    try:
        lines = open(path).read().split("\n")
    except OSError as e:
        return f"plan: can't read {path}: {e.strerror}", 2
    adds = {}
    for name, line, blocks in recorded:
        new = []
        span = task_span(lines, name)
        entry = lines[span[0]:span[1]] if span else []
        for b in blocks:
            if not has_block(entry + new, b["raw"]):
                new += ["  " + FENCE] + ["  " + l for l in b["raw"]] + ["  ```"]
        if (" ACCEPT " in line or " FIX " in line) and not any(l.strip().startswith(line) for l in entry + new):
            new.append(f"  {line} ({now[11:16]})")
        adds.setdefault(name, []).extend(new)
        if span and agents_of.get(name):
            i = next((i for i in range(span[1] - 1, span[0] - 1, -1) if "agents:" in lines[i]), None)
            if i is not None:
                lines[i] = lines[i][:lines[i].index("agents:")] + "agents: " + agents_of[name]
    for name, text in notes:
        adds.setdefault(name, []).append("  " + text)
    missing = [n for n in list(adds) + ticks + unticks if not task_span(lines, n)]
    if missing:
        return f"plan: no task line for {' '.join(sorted(set(missing)))} in {path}; nothing written", 2
    count = 0
    for name, new in adds.items():
        start, end = task_span(lines, name)
        lines[end:end] = new
        count += len(new)
    for name in ticks:
        start, _ = task_span(lines, name)
        lines[start] = lines[start].replace("- [ ]", "- [x]", 1)
    for name in unticks:
        start, _ = task_span(lines, name)
        lines[start] = lines[start].replace("- [x]", "- [ ]", 1)
    if phases:
        i = next((i for i, l in enumerate(lines) if l.startswith("phases:")), None)
        if i is None:
            return f"plan: no phases: line in {path}; nothing written", 2
        lines[i] = lines[i].rstrip() + "".join(f" · {p} {now}" for p in phases)
    if logs:
        while lines and not lines[-1].strip():
            lines.pop()
        lines += [f"{now[:10]} {now[11:16]}: {t}" for t in logs] + [""]
    with open(path + ".tmp", "w") as f:
        f.write("\n".join(lines))
    os.replace(path + ".tmp", path)
    return (f"plan: +{count} lines under tasks, {len(ticks)} ticked, {len(phases)} phases, {len(logs)} log lines", 0)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 2
    plan, notes, ticks, unticks, phases, logs, specs = None, [], [], [], [], [], []
    it = iter(argv)
    for a in it:
        if a in ("--plan", "--note", "--tick", "--untick", "--phase", "--log"):
            v = next(it, None)
            if v is None:
                print(f"task-status: {a} needs a value")
                return 2
            if a == "--plan":
                plan = v
            elif a == "--note":
                n, sep, text = v.partition("=")
                if not sep or not re.fullmatch(r"T\w+", n):
                    print(f"task-status: bad --note {v!r}; expected T<n>=<text>")
                    return 2
                notes.append((n, text))
            else:
                {"--tick": ticks, "--phase": phases, "--log": logs}.get(a, unticks).append(v)
        else:
            specs.append(a)
    if (notes or ticks or unticks or phases or logs) and not plan:
        print("task-status: --note, --tick, --untick, --phase and --log need --plan")
        return 2
    if not specs and not plan:
        print(__doc__.strip())
        return 2
    now = datetime.now().astimezone().isoformat(timespec="minutes")
    print("now:", now)
    rc, recorded = 0, []
    for spec in specs:
        try:
            line, blocks = check(spec)
        except ValueError:
            print(f"task-status: bad spec {spec!r}; expected T<n>=<wt>,<base>,<agent>[+<agent>][,<test>;<test>|-]")
            return 2
        print(line)
        recorded.append((line.split()[0], line, blocks))
        rc |= 0 if " ACCEPT " in line else 1
    if plan:
        msg, prc = write_plan(plan, now, recorded, notes, ticks, unticks, phases, logs,
                              {n: sp.partition('=')[2].split(',')[2] for n, sp in zip([r[0] for r in recorded], specs)})
        print(msg)
        rc = prc or rc
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
