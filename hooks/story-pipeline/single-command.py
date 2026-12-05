#!/usr/bin/env python3
"""PreToolUse (Bash) hook: one simple command per Bash call.

A single simple command can be auto-approved by a permission rule; a compound one usually can't, so the session stops
for a prompt. This hook refuses the compound shapes so the work is split into calls that each auto-approve:

  - `&&`, `;`, a newline, or `&` followed by another command (pipes, `||`, redirects like `2>&1` and a trailing `&`
    are allowed);
  - a heredoc (`<<`): write the script or message to a file with the Write tool and run or pass the file;
  - a newline followed by `#` inside a quoted argument (a multi-line `python -c "..."` with a comment line), which
    hides arguments from Claude Code's path validation, so it always prompts.

The scan is quote- and escape-aware: operators inside '...' or "...", or after a backslash, don't count. That keeps
URLs, echo strings, backslash line continuations and `find ... -exec ... \\;` working.

Unlike guard.sh, this applies in every repository, not just configured ones. Unparseable input is never blocked.
"""
import json
import sys


def _newline_then_hash(cmd, i, n):
    if cmd[i] not in ("\n", "\r"):
        return False
    j = i + 1
    while j < n and cmd[j] in (" ", "\t", "\n", "\r"):
        j += 1
    return j < n and cmd[j] == "#"


def scan(cmd):
    """The first violation: 'heredoc', 'and', 'semicolon', 'newline', 'background' or 'quoted_comment'; None if fine."""
    cmd = cmd.rstrip()  # a trailing newline separates nothing
    in_single = in_double = in_ansi = escaped = False
    i, n = 0, len(cmd)
    while i < n:
        c = cmd[i]
        prev = cmd[i - 1] if i else ""
        if escaped:
            escaped = False
        elif in_single:  # fully literal in bash: no escapes
            if _newline_then_hash(cmd, i, n):
                return "quoted_comment"
            in_single = c != "'"
        elif in_ansi:  # $'...': backslash escapes apply
            if c == "\\":
                escaped = True
            elif c == "'":
                in_ansi = False
        elif in_double:
            if _newline_then_hash(cmd, i, n):
                return "quoted_comment"
            if c == "\\":
                escaped = True
            elif c == '"':
                in_double = False
        elif c == "\\":
            escaped = True  # covers backslash-newline continuations
        elif c == "'" and prev == "$":
            in_ansi = True
        elif c == "'":
            in_single = True
        elif c == '"':
            in_double = True
        elif c == "#" and (i == 0 or prev in " \t"):
            j = cmd.find("\n", i)  # a comment runs to the end of the line; a newline after it still separates
            if j < 0:
                return None
            i = j
            continue
        elif c == "<" and cmd[i + 1 : i + 2] == "<":
            if cmd[i + 2 : i + 3] == "<":  # a here-string (<<<) is one command
                i += 3
                continue
            if cmd.rfind("$((", 0, i) > cmd.rfind("))", 0, i):  # a shift inside $(( ... ))
                i += 2
                continue
            return "heredoc"
        elif c == "&" and cmd[i + 1 : i + 2] == "&":
            return "and"
        elif c == "&" and prev not in "<>|" and cmd[i + 1 : i + 2] != ">" and cmd[i + 1 :].strip():
            return "background"  # `a & b` runs two commands; a trailing `&`, `2>&1`, `&>` and `|&` are fine
        elif c == ";":
            return "semicolon"
        elif c in ("\n", "\r"):
            return "newline"
        i += 1
    return None


def reason(code):
    if code == "heredoc":
        return ("sp-single-command: heredoc (<<) in a Bash command. Write the script or text to a file with the Write "
                "tool and run or pass that file instead, so the call can auto-approve.")
    if code == "quoted_comment":
        return ("sp-single-command: a quoted multi-line argument with a '#' comment line. It hides arguments from path "
                "validation, so it can never auto-approve. Write it to a file with the Write tool and run the file.")
    op = {"and": "&&", "semicolon": ";", "newline": "a newline", "background": "`&` followed by another command"}[code]
    return (f"sp-single-command: compound Bash command (found {op}). Run one command per Bash call, so each can "
            "auto-approve: split this into separate calls (independent ones can go in the same message).")


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return
    if data.get("tool_name") != "Bash":
        return
    cmd = (data.get("tool_input") or {}).get("command")
    if not isinstance(cmd, str) or not cmd.strip():
        return
    code = scan(cmd)
    if code:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                                 "permissionDecisionReason": reason(code)}}))


if __name__ == "__main__":
    main()
