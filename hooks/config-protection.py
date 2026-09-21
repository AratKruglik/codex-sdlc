#!/usr/bin/env python3
"""Protect provider tooling configuration during a fresh non-chore run."""

from __future__ import annotations

import fnmatch
import json
import os
from pathlib import Path
import re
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
    root = Path(str(payload.get("cwd") or os.getcwd()))
    marker = root / ".codex" / ".sdlc-run-active.json"
    if not marker.is_file() or time.time() - marker.stat().st_mtime >= 21600:
        answer()
        raise SystemExit(0)
    state = json.loads(marker.read_text(encoding="utf-8"))
    if (state.get("git_flow") or {}).get("task_type") == "chore":
        answer()
        raise SystemExit(0)

    hook_root = Path(__file__).resolve().parent.parent
    registry = json.loads((hook_root / "references" / "providers.json").read_text(encoding="utf-8"))
    provider_names = ((state.get("stack") or {}).get("providers") or [])
    patterns = {
        str(pattern)
        for name in provider_names
        for pattern in (registry.get("providers", {}).get(name, {}).get("protected_config", []) or [])
    }
    targets: set[str] = set()
    for key in ("file_path", "path", "filePath"):
        if isinstance(tool_input.get(key), str):
            targets.add(tool_input[key])
    patch_text = tool_input.get("patch") or tool_input.get("input")
    if isinstance(patch_text, str):
        targets.update(re.findall(r"^\*\*\* (?:Update|Add|Delete) File: (.+)$", patch_text, re.MULTILINE))

    for target in sorted(targets):
        path = Path(target)
        try:
            relative = str(path.resolve().relative_to(root.resolve())) if path.is_absolute() else str(path)
        except ValueError:
            relative = str(path)
        base = path.name
        matched = next((pattern for pattern in sorted(patterns)
                        if fnmatch.fnmatch(relative, pattern) or fnmatch.fnmatch(base, pattern)), None)
        if matched:
            answer(
                "deny",
                f"{relative} matches protected provider configuration {matched}. Fix source code to satisfy the existing tool configuration; change the configuration in a separate chore run.",
            )
            raise SystemExit(0)
    answer()
except SystemExit:
    raise
except Exception:
    answer()
raise SystemExit(0)
