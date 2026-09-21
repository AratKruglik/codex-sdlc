#!/usr/bin/env bash
# PreToolUse guard for Codex subagent dispatches. It validates registered roles,
# keeps explicit model overrides aligned with the role file and blocks accidental
# off-roster project-local roles during a fresh SDLC run. Every path exits 0.
set -uo pipefail

payload=$(cat 2>/dev/null || true)

allow() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}\n'
    exit 0
}

command -v jq >/dev/null 2>&1 || allow
[ -n "$payload" ] || allow
[ "$(printf '%s' "$payload" | jq -r '.hook_event_name // empty')" = "PreToolUse" ] || allow

tool_name=$(printf '%s' "$payload" | jq -r '.tool_name // empty')
case "$tool_name" in spawn_agent|Agent) ;; *) allow ;; esac

agent_name=$(printf '%s' "$payload" | jq -r '
  .tool_input.agent_type // empty')
[ -n "$agent_name" ] || allow
canonical="${agent_name//-/_}"

hook_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pointer="${CODEX_HOME:-$HOME/.codex}/sdlc-home"
sdlc_root="${PLUGIN_ROOT:-${SDLC_HOME:-$hook_root}}"
if [ ! -f "$sdlc_root/agents/$canonical.toml" ] && [ -f "$pointer" ]; then
    sdlc_root=$(cat "$pointer" 2>/dev/null || true)
fi

project_root=$(printf '%s' "$payload" | jq -r '.cwd // empty')
[ -n "$project_root" ] || project_root="$PWD"
marker="$project_root/.codex/.sdlc-run-active.json"

if [ -f "$marker" ]; then
    now=$(date +%s)
    modified=$(stat -f %m "$marker" 2>/dev/null || stat -c %Y "$marker" 2>/dev/null || echo 0)
    age=$((now - modified))
    if [ "$age" -ge 0 ] && [ "$age" -lt 21600 ]; then
        if [ -f "$project_root/.codex/agents/$canonical.toml" ] &&
           ! jq -e --arg role "$canonical" '.roster | index($role)' "$marker" >/dev/null 2>&1; then
            jq -cn --arg role "$canonical" '{
              hookSpecificOutput:{
                hookEventName:"PreToolUse",
                permissionDecision:"deny",
                permissionDecisionReason:(
                  "Project-local role " + $role +
                  " is not on this SDLC run roster. Add it through agent_overrides to use it intentionally."
                )
              }
            }'
            exit 0
        fi
    fi
fi

role_file="$sdlc_root/agents/$canonical.toml"
[ -f "$role_file" ] || allow
declared=$(sed -n 's/^model = "\(.*\)"$/\1/p' "$role_file" | head -1)
requested=$(printf '%s' "$payload" | jq -r '.tool_input.model // empty')
[ -n "$requested" ] || allow
[ -n "$declared" ] || allow
[ "$requested" = "$declared" ] && allow

tool_input=$(printf '%s' "$payload" | jq -c '.tool_input // {}')
jq -cn --arg model "$declared" --argjson input "$tool_input" '{
  hookSpecificOutput:{
    hookEventName:"PreToolUse",
    permissionDecision:"allow",
    updatedInput:($input + {model:$model})
  },
  systemMessage:("SDLC aligned the explicit model override with registered role model " + $model + ".")
}'
exit 0
