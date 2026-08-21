#!/usr/bin/env bash
# Codex PreToolUse hook: enforce the declared model tier on every subagent spawn
# and deny off-roster project-local agents during an SDLC pipeline run.
#
# Port of the Claude Code hook of the same name. Two things differ:
#
#  1. Claude Code gives a stable tool name ("Agent") and a stable input key
#     ("subagent_type", port-ok). Codex does not document its spawn tool signature, so
#     this hook matches on SHAPE: any tool_input carrying one of the known agent
#     identifier keys. Unknown shapes fail open.
#  2. Claude Code resolves a subagent's model as
#     CLAUDE_CODE_SUBAGENT_MODEL -> parameter -> frontmatter (port-ok), which is why the
#     original hook had to rewrite the parameter. In Codex the role file's own
#     `model` key participates in resolution (explicit spawn value ->
#     [agents] defaults -> parent), so this hook only has to ensure the spawn
#     does not pass a WEAKER explicit value than the role declares.
#
# Requires jq or python3. Fails open (allow) if neither is present.
set -uo pipefail

SDLC_HOME_FILE="${CODEX_HOME:-$HOME/.codex}/sdlc-home"
SDLC_HOME="${SDLC_HOME:-$( [ -f "$SDLC_HOME_FILE" ] && cat "$SDLC_HOME_FILE" )}"
PROJECT_ROOT="${PWD}"
MARKER_PATH="${PROJECT_ROOT}/.codex/.sdlc-run-active.json"
MARKER_MAX_AGE_SECONDS=21600   # 6h — a crashed run must not wedge later dispatches

# Keys a spawn tool might use for the agent identifier. Order matters: first hit wins.
AGENT_KEYS='.tool_input.agent_name // .tool_input.agent // .tool_input.role // .tool_input.subagent // .tool_input.name // empty'

allow() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}\n'
}

allow_with_model() {
    # $1 = model to force onto the spawn.
    local model="$1"
    jq -n --arg m "$model" --argjson ti "$TOOL_INPUT_JSON" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"allow",
        updatedInput:($ti + {model:$m})}}'
}

deny_with_notice() {
    local reason="$1" msg="$2"
    jq -n --arg r "$reason" --arg m "$msg" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",
        permissionDecisionReason:$r},systemMessage:$m}'
}

payload=$(cat)

command -v jq >/dev/null 2>&1 || { allow; exit 0; }

hook_event=$(printf '%s' "$payload" | jq -r '.hook_event_name // empty')
[ "$hook_event" = "PreToolUse" ] || { allow; exit 0; }

TOOL_INPUT_JSON=$(printf '%s' "$payload" | jq -c '.tool_input // {}')
agent_name=$(printf '%s' "$payload" | jq -r "$AGENT_KEYS")

# Not a spawn (or an unrecognised spawn shape) — nothing to enforce.
[ -n "$agent_name" ] || { allow; exit 0; }

canonical="${agent_name//-/_}"
role_file="${SDLC_HOME}/agents/${canonical}.toml"

# ── run marker: deny off-roster PROJECT-LOCAL agents during a pipeline run ──
#
# Deliberately narrow, exactly as in the Claude Code original: only agents that
# exist as .codex/agents/<name>.toml in THIS project are candidates for denial.
# Built-in roles (default, worker, explorer) and our own roster are never denied.
if [ -f "$MARKER_PATH" ]; then
    now=$(date +%s)
    mtime=$(stat -f %m "$MARKER_PATH" 2>/dev/null || stat -c %Y "$MARKER_PATH" 2>/dev/null || echo "$now")
    age=$(( now - mtime ))
    if [ "$age" -lt "$MARKER_MAX_AGE_SECONDS" ]; then
        if [ -f "${PROJECT_ROOT}/.codex/agents/${agent_name}.toml" ] \
           || [ -f "${PROJECT_ROOT}/.codex/agents/${canonical}.toml" ]; then
            if ! jq -e --arg a "$canonical" '.roster | index($a)' "$MARKER_PATH" >/dev/null 2>&1; then
                deny_with_notice \
                  "Agent '${agent_name}' is a project-local agent that is not on this pipeline run's roster. Dispatch the agent named by the active stack profile instead." \
                  "SDLC: blocked off-roster project-local agent '${agent_name}'. Add it via agent_overrides in .codex/sdlc.local.yaml if this was intentional."
                exit 0
            fi
        fi
    fi
fi

# ── model enforcement ───────────────────────────────────────────────────────
[ -n "$SDLC_HOME" ] && [ -f "$role_file" ] || { allow; exit 0; }

declared_model=$(grep -m1 '^model = ' "$role_file" | sed 's/^model = "\(.*\)"$/\1/')
[ -n "$declared_model" ] || { allow; exit 0; }

requested_model=$(printf '%s' "$payload" | jq -r '.tool_input.model // empty')

if [ -z "$requested_model" ] || [ "$requested_model" = "$declared_model" ]; then
    # Nothing passed, or already correct. Still pin it explicitly so that a
    # change to [agents] defaults cannot silently retier a phase.
    allow_with_model "$declared_model"
else
    log_dir="${PROJECT_ROOT}/docs/plans"
    [ -d "$log_dir" ] && printf '%s\t%s\trequested=%s\tforced=%s\n' \
        "$(date -u +%FT%TZ)" "$canonical" "$requested_model" "$declared_model" \
        >> "${log_dir}/_model-enforcement.log" 2>/dev/null
    allow_with_model "$declared_model"
fi
exit 0
