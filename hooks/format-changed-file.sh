#!/usr/bin/env bash
# Codex PostToolUse hook: format the file a tool just edited.
#
# Replaces the 16 near-identical per-plugin formatter hooks of the Claude Code
# marketplace. Those relied on $CLAUDE_FILE, which Codex does not set — Codex
# delivers the whole event as JSON on stdin instead:
#
#   { "hook_event_name": "PostToolUse",
#     "tool_name": "...",
#     "tool_input": { "file_path": "..." }, ... }
#
# Formatter selection is data, not code: see formatters.conf next to this file.
# Always exits 0 — a formatter must never block the pipeline. And every exit path
# prints a valid JSON object: Codex validates hook output and rejects an empty
# stdout, so "silently did nothing" must still be spelled out in JSON.
set -uo pipefail

EMITTED=0
emit() {
    [ "$EMITTED" = "1" ] && return 0
    EMITTED=1
    printf '{"continue":true,"suppressOutput":true}\n'
}
trap emit EXIT

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="${HOOK_DIR}/formatters.conf"

payload=$(cat)

extract_path() {
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$payload" | jq -r '
            .tool_input.file_path // .tool_input.path // .tool_input.filePath // empty'
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s' "$payload" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
ti = d.get("tool_input") or {}
print(ti.get("file_path") or ti.get("path") or ti.get("filePath") or "")
'
    fi
}

file=$(extract_path)
[ -n "$file" ] || exit 0
[ -f "$file" ] || exit 0
[ -f "$CONF" ] || exit 0

ext="${file##*.}"

# formatters.conf lines: <ext> <TAB> <command with {file} placeholder>
# First matching line wins. '#' starts a comment.
while IFS=$'\t' read -r conf_ext conf_cmd; do
    case "$conf_ext" in ''|'#'*) continue ;; esac
    [ "$conf_ext" = "$ext" ] || continue
    cmd="${conf_cmd//\{file\}/$file}"
    bash -c "$cmd" >/dev/null 2>&1
    break
done < "$CONF"

exit 0
