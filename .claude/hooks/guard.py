#!/usr/bin/env python3
"""Keeps Chairs, workers and checkers inside their role (see CLAUDE.md).

Runs from .claude/settings.json before every Bash, Edit and Write call (hooks in
the agent files themselves are skipped in T3 Code). Exit code 2 blocks the call and
tells the agent why. It catches mistakes; it is not a security wall.
"""
import json
import os
import re
import subprocess
import sys

call = json.load(sys.stdin)
agent = call.get("agent_type") or ""
if agent.startswith("chair-"):
    role = "chair"
elif agent in ("worker", "checker"):
    role = agent
else:
    sys.exit(0)  # The VP, or a Chair running as its own thread.
args = call.get("tool_input", {})
cwd = call.get("cwd") or os.getcwd()


def block(why):
    print(f"Blocked for a {role}: {why}", file=sys.stderr)
    sys.exit(2)


GIT = r"\bgit\s+(?:(?:-C|-c)\s+\S+\s+|--?[\w-]+(?:=\S+)?\s+)*"
EVERYONE = [
    (r"\bsudo\b", "no sudo."),
    (r"\bgh\s+pr\s+merge\b|/pulls/\d+/merge\b", "only the VP merges."),
    (GIT + r"push\b[^;&|\n]*(?:\s--force\S*|\s-f\b|\s\+\S)", "no force-push."),
    (GIT + r"push\b[^;&|\n]*[\s:/]main(?:\s|$|[;&|])", "never push to main."),
    (r"\bgh\s+(?:secret|repo\s+(?:edit|delete)|release)\b", "repository settings belong to the VP."),
]
WORKERS = [
    (GIT + r"(?:add|am|apply|branch|checkout|cherry-pick|clean|commit|merge|mv|pull|push|rebase|reset|restore"
     r"|revert|rm|stash|switch|tag|worktree)\b", "git changes belong to your Chair."),
    (r"\bgh\s+\w+\s+(?:create|edit|close|comment|review|ready|reopen|rerun|cancel|delete|run)\b"
     r"|\bgh\s+api\b.*(?:-X|--method|\s-f|\s-F|--field|--input)", "GitHub changes belong to your Chair."),
]

if call.get("tool_name") == "Bash":
    command = args.get("command", "")
    for pattern, why in EVERYONE + ([] if role == "chair" else WORKERS):
        if re.search(pattern, command):
            block(why)
else:
    path = os.path.realpath(os.path.join(cwd, args.get("file_path", "")))
    root = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                          capture_output=True, text=True).stdout.strip()
    root = os.path.realpath(root or cwd)
    if path.startswith("/tmp/"):
        sys.exit(0)
    if not path.startswith(root + os.sep):
        block(f"{path} is outside your checkout.")
    inside = os.path.relpath(path, root)
    if inside == "CLAUDE.md" or inside.startswith((".claude" + os.sep, ".git" + os.sep)):
        block("the role files belong to the VP.")
