#!/usr/bin/env bash
# Extract edited file paths from a Codex PreToolUse/PostToolUse hook payload on stdin.
# Supports:
#   - Codex native `apply_patch` (`tool_input.command` / `tool_input.input` patch text with
#     `*** Update File: <path>`, `*** Add File: <path>`, `*** Delete File: <path>`, `*** Move to: <path>`)
#   - Compatibility `Edit` / `Write` (`tool_input.file_path`)
# Prints one path per line (deduplicated, preserving order). Fails open (prints nothing, exit 0).
set -uo pipefail

payload=$(cat 2>/dev/null) || exit 0
[ -n "$payload" ] || exit 0

if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$payload" | python3 -c '
import json, re, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
ti = d.get("tool_input")
if not isinstance(ti, dict):
    sys.exit(0)
paths = []
fp = ti.get("file_path") or ti.get("path")
if isinstance(fp, str) and fp.strip():
    paths.append(fp.strip())
patch = ti.get("command") or ti.get("input") or ti.get("patch") or ""
if isinstance(patch, str) and patch:
    for line in patch.splitlines():
        m = re.match(r"^\*\*\*\s+(?:Update File|Add File|Delete File|Move to):\s*(.+?)\s*$", line)
        if m:
            p = m.group(1).strip()
            if p:
                paths.append(p)
seen = set()
for p in paths:
    if p not in seen:
        seen.add(p)
        print(p)
' 2>/dev/null
    exit 0
fi

if command -v jq >/dev/null 2>&1; then
    fp=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null)
    if [ -n "$fp" ]; then
        printf '%s\n' "$fp"
        exit 0
    fi
    patch=$(printf '%s' "$payload" | jq -r '.tool_input.command // .tool_input.input // .tool_input.patch // empty' 2>/dev/null)
    if [ -n "$patch" ]; then
        printf '%s\n' "$patch" | sed -nE 's/^\*\*\* (Update File|Add File|Delete File|Move to):[[:space:]]*(.+)$/\2/p' | awk '!seen[$0]++'
    fi
fi
exit 0
