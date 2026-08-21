#!/usr/bin/env bash
# Codex SubagentStop hook: append one line per finished subagent thread.
#
# This records the model the runtime ACTUALLY ran, independent of what the
# orchestrator believes it dispatched. Step 5-reconcile of the orchestrator
# compares the two; a mismatch means the PreToolUse model-pinning hook did not
# fire and every tier figure in the run is fiction.
#
# ⚠️ Every exit path MUST print a valid JSON object. Codex validates the output of
# stop-family hooks and rejects an empty stdout with "hook returned invalid stop
# hook JSON output" — exit 0 with no output is NOT treated as "no opinion" the way
# it is in Claude Code. The EXIT trap below is what guarantees that, because this
# script has several early returns.
set -uo pipefail

EMITTED=0
emit() {
    [ "$EMITTED" = "1" ] && return 0
    EMITTED=1
    printf '{"continue":true,"suppressOutput":true}\n'
}
trap emit EXIT

marker="${PWD}/.codex/.sdlc-run-active.json"
[ -f "$marker" ] || exit 0

command -v jq >/dev/null 2>&1 || exit 0

payload=$(cat)
slug=$(jq -r '.task_slug // "unknown"' "$marker" 2>/dev/null)
out="${PWD}/docs/plans/${slug}/_subagent-events.jsonl"
mkdir -p "$(dirname "$out")" 2>/dev/null || exit 0

printf '%s' "$payload" | jq -c \
  '{ts: (now | todate), event: .hook_event_name, session: .session_id, turn: .turn_id, model: .model}' \
  >> "$out" 2>/dev/null

exit 0
