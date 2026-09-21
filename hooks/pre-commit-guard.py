#!/usr/bin/env python3
"""Deny commit bypasses and obvious staged secrets during an active run."""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def answer(decision: str = "allow", reason: str | None = None) -> None:
    body = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": decision}}
    if reason:
        body["hookSpecificOutput"]["permissionDecisionReason"] = reason
    print(json.dumps(body, separators=(",", ":")))


try:
    payload = json.load(sys.stdin)
    tool_input = payload.get("tool_input") or {}
    command = str(tool_input.get("cmd") or tool_input.get("command") or "")
    root = Path(str(payload.get("cwd") or os.getcwd()))
    marker = root / ".codex" / ".sdlc-run-active.json"
    active = marker.is_file() and time.time() - marker.stat().st_mtime < 21600
    if not active or not re.search(r"(^|[;&|]\s*)git\s+commit(?:\s|$)", command):
        answer()
    elif "--no-verify" in command or re.search(r"(?:^|\s)-n(?:\s|$)", command):
        answer("deny", "SDLC runs may not bypass the project's commit hooks. Commit without --no-verify/-n.")
    else:
        diff = subprocess.run(
            ["git", "diff", "--cached", "-U0"], cwd=root, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10, check=False,
        ).stdout
        patterns = [
            r"sk-[A-Za-z0-9_-]{20,}", r"AKIA[0-9A-Z]{16}",
            r"-----BEGIN [A-Z ]*PRIVATE KEY",
            r"(?i)(password|secret|token|api_?key)\s*[:=]\s*['\"][^'\"]{8,}",
        ]
        added = "\n".join(line[1:] for line in diff.splitlines() if line.startswith("+") and not line.startswith("+++"))
        if any(re.search(pattern, added) for pattern in patterns):
            answer("deny", "The staged diff contains a credential-like value. Remove it from history and use a secret store or environment variable.")
        else:
            answer()
except Exception:
    answer()
raise SystemExit(0)
