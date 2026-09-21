#!/usr/bin/env python3
"""Best-effort Codex subagent lifecycle telemetry; always exits successfully."""

from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
from typing import Any


def now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def load_json(path: Path) -> dict[str, Any] | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def recognized_usage(path: Path | None) -> dict[str, Any]:
    totals = {"input_tokens": 0, "cached_input_tokens": 0, "output_tokens": 0}
    events = 0
    model = None
    if not path or not path.is_file():
        return {**totals, "usage_source": "unavailable", "recognized_events": 0, "observed_model": None}
    try:
        lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    except OSError:
        lines = []
    for line in lines:
        try:
            item = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(item, dict):
            continue
        candidate = item
        if item.get("type") == "event_msg" and isinstance(item.get("payload"), dict):
            candidate = item["payload"]
        if candidate.get("type") != "turn.completed" or not isinstance(candidate.get("usage"), dict):
            continue
        usage = candidate["usage"]
        for key in totals:
            value = usage.get(key)
            if isinstance(value, int) and value >= 0:
                totals[key] += value
        if isinstance(candidate.get("model"), str):
            model = candidate["model"]
        events += 1
    return {
        **totals,
        "usage_source": "measured" if events else "unavailable",
        "recognized_events": events,
        "observed_model": model,
    }


def response(event: str) -> dict[str, Any]:
    if event == "PreToolUse":
        return {"hookSpecificOutput": {"hookEventName": event, "permissionDecision": "allow"}}
    return {"continue": True, "suppressOutput": True}


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        if not isinstance(payload, dict):
            payload = {}
    except Exception:
        payload = {}
    event = str(payload.get("hook_event_name", ""))
    try:
        root = Path(str(payload.get("cwd") or os.getcwd()))
        state_path = root / ".codex" / ".sdlc-run-active.json"
        state = load_json(state_path)
        if state and datetime.now().timestamp() - state_path.stat().st_mtime < 21600:
            slug = str(state.get("task_slug", "unknown"))
            out = root / "docs" / "plans" / slug / "_usage.jsonl"
            out.parent.mkdir(parents=True, exist_ok=True)
            tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
            row: dict[str, Any] = {
                "recorded_at": now(),
                "event": event,
                "agent_id": payload.get("agent_id"),
                "agent_type": payload.get("agent_type") or tool_input.get("agent_type"),
                "task_name": tool_input.get("task_name"),
            }
            if event == "PreToolUse":
                message = str(tool_input.get("message") or tool_input.get("prompt") or "")
                row["label"] = message.splitlines()[0] if message else None
                row["requested_model"] = tool_input.get("model")
                row["status"] = "pending"
            elif event == "SubagentStart":
                row["status"] = "started"
            elif event == "SubagentStop":
                transcript = payload.get("agent_transcript_path")
                row.update(recognized_usage(Path(transcript) if isinstance(transcript, str) else None))
                summary = str(payload.get("last_assistant_message") or "")
                row["compact_summary_chars"] = len(summary)
                row["estimated_output_tokens"] = (len(summary) + 3) // 4 if summary else None
                row["status"] = "completed"
            with out.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps(row, separators=(",", ":")) + "\n")
    except Exception:
        pass
    print(json.dumps(response(event), separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
