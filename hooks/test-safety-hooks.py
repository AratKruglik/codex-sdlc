#!/usr/bin/env python3
"""Behavior tests for the fail-open SDLC guard and telemetry hooks."""

from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent.parent


def invoke(name: str, payload: str, cwd: Path) -> tuple[int, dict]:
    completed = subprocess.run(
        [sys.executable, str(ROOT / "hooks" / name)],
        input=payload,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        cwd=cwd,
        check=False,
    )
    return completed.returncode, json.loads(completed.stdout)


def decision(body: dict) -> str:
    return body["hookSpecificOutput"]["permissionDecision"]


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        repo = Path(tmp)
        (repo / ".codex").mkdir()
        marker = repo / ".codex/.sdlc-run-active.json"
        marker.write_text(json.dumps({
            "task_slug": "guard-test",
            "git_flow": {"task_type": "feature"},
            "stack": {"providers": ["sdlc", "react-plugin"]},
        }))

        code, body = invoke("config-protection.py", json.dumps({
            "cwd": str(repo), "tool_input": {"path": "eslint.config.js"},
        }), repo)
        assert code == 0 and decision(body) == "deny"

        code, body = invoke("config-protection.py", json.dumps({
            "cwd": str(repo), "tool_input": {"path": "src/App.tsx"},
        }), repo)
        assert code == 0 and decision(body) == "allow"

        code, body = invoke("pre-commit-guard.py", json.dumps({
            "cwd": str(repo), "tool_input": {"cmd": "git commit --no-verify -m test"},
        }), repo)
        assert code == 0 and decision(body) == "deny"

        code, body = invoke("pre-commit-guard.py", json.dumps({
            "cwd": str(repo), "tool_input": {"cmd": "git status --short"},
        }), repo)
        assert code == 0 and decision(body) == "allow"

        code, body = invoke("dispatch-telemetry.py", json.dumps({
            "hook_event_name": "PreToolUse", "cwd": str(repo),
            "tool_input": {"agent_type": "react_architect", "task_name": "sdlc_2_development_frontend_plan",
                           "message": "Phase 2/4: development — frontend [pass:plan]"},
        }), repo)
        assert code == 0 and decision(body) == "allow"
        usage = repo / "docs/plans/guard-test/_usage.jsonl"
        row = json.loads(usage.read_text().splitlines()[0])
        assert row["agent_type"] == "react_architect" and row["status"] == "pending"

        for hook in ("config-protection.py", "pre-commit-guard.py", "dispatch-telemetry.py"):
            code, body = invoke(hook, "not-json", repo)
            assert code == 0 and isinstance(body, dict)

    print("safety-hooks: all behavior tests passed")


if __name__ == "__main__":
    main()
