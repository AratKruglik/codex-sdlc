#!/usr/bin/env bash
# PreToolUse(apply_patch|Edit|Write) hook: protect a stack's tooling config and Codex
# safety settings during an SDLC pipeline run.
#
# Invoked with protected globs as arguments:
#   bash config-protection.sh 'pint.json' 'phpstan.neon*' '.editorconfig'
#
# Codex adaptation:
#   - Supports Codex's native `apply_patch` tool (extracting all touched file paths from
#     `*** Update File:`, `*** Add File:`, `*** Delete File:`, `*** Move to:` in
#     `tool_input.command`) as well as compatibility `Edit`/`Write` (`tool_input.file_path`).
#   - Active ONLY while a fresh `.codex/.sdlc-run-active.json` exists AND
#     `git_flow.task_type` is not `chore`. Silent outside a run.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { exit 0; }

[ "$#" -gt 0 ] || allow

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow

[ "$(json_get "$payload" "hook_event_name")" = "PreToolUse" ] || allow
case "$(json_get "$payload" "tool_name")" in
    apply_patch|Edit|Write) ;;
    *) allow ;;
esac

targets=$(printf '%s' "$payload" | bash "${HOOK_DIR}/extract-edited-files.sh" 2>/dev/null)
[ -n "$targets" ] || allow

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || allow
task_type=$(json_get "$state" "git_flow.task_type")
[ "$task_type" != "chore" ] || allow

bs=\\
root_norm="${root//"$bs"//}"

while IFS= read -r target; do
    [ -n "$target" ] || continue
    target_norm="${target//"$bs"//}"
    rel="${target_norm#"${root_norm}"/}"
    rel="${rel#./}"
    base="${target_norm##*/}"

    for glob in "$@"; do
        # shellcheck disable=SC2254  # $glob is a pattern on purpose
        case "$rel" in $glob) ;; *) case "$base" in $glob) ;; *) continue ;; esac ;; esac

        reason="\`${rel}\` is protected configuration (tooling, Codex rules/settings, or the project's check script), and this is an SDLC pipeline run (task_type=${task_type}). Editing it here would loosen the project's standards to make one feature's diff pass. Fix the code to satisfy existing rules instead. If the rule itself should change, raise it with the user or run a \`chore\` task where this guard stands down."
        if command -v jq >/dev/null 2>&1; then
            jq -cn --arg r "$reason" \
                '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
        else
            python3 -c 'import json,sys; print(json.dumps({"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":sys.argv[1]}},separators=(",",":")))' "$reason" 2>/dev/null || exit 0
        fi
        exit 0
    done
done <<< "$targets"

allow
