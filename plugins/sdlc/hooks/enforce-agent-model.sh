#!/usr/bin/env bash
# PreToolUse(Agent) hook for Codex: enforce declared model, reasoning_effort, and
# fork_turns="none" on every SDLC subagent dispatch (`spawn_agent` / `Agent`).
#
# Codex upgrade over claude-sdlc:
#   - Codex's `spawn_agent` accepts BOTH `model` AND `reasoning_effort` per dispatch
#     when `fork_turns` is `"none"` (or a positive integer string). Full-history forks
#     ignore overrides, so this hook ensures `fork_turns: "none"` alongside the right
#     `model` and `reasoning_effort` for each phase and pass ([pass:plan] vs [pass:implement]).
#   - Reads agent definitions from `plugins/*/agents/<name>.toml` (and managed copies in
#     `${CODEX_HOME:-~/.codex}/agents/`).
#   - Supports tier overrides via env vars SDLC_MODEL_FLAGSHIP / SDLC_MODEL_BALANCED /
#     SDLC_MODEL_FAST so users on any plan or Codex CLI version can remap models cleanly.
#   - Blocks off-roster project-local `.codex/agents/*.toml` (without `# sdlc-managed`)
#     while a fresh `.codex/.sdlc-run-active.json` state file exists.
#
# Fails open (allow) if jq and python3 are both missing or agent is non-SDLC.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}\n'
}

allow_warn() {
    local msg="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -n --arg msg "$msg" \
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"},"systemMessage":$msg}'
    else
        local escaped
        escaped=$(printf '%s' "$msg" | sed 's/\\/\\\\/g; s/"/\\"/g')
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"},"systemMessage":"%s"}\n' "$escaped"
    fi
}

deny_with_notice() {
    local reason="$1" msg="$2"
    if command -v jq >/dev/null 2>&1; then
        jq -n --arg reason "$reason" --arg msg "$msg" \
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":$reason},"systemMessage":$msg}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c '
import json, sys
print(json.dumps({
    "hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": sys.argv[1],
    },
    "systemMessage": sys.argv[2],
}))
' "$reason" "$msg"
    else
        allow
    fi
}

# Allow users to remap logical tiers via env vars (e.g. Plus/older CLI/API key).
resolve_model_override() {
    local m="$1"
    case "$m" in
        gpt-6.3-astra|gpt-6-astra|opus)
            echo "${SDLC_MODEL_FLAGSHIP:-$m}" ;;
        gpt-6.2-sol|gpt-6-sol|gpt-6.1-terra|sonnet)
            echo "${SDLC_MODEL_BALANCED:-$m}" ;;
        gpt-6-luna|haiku)
            echo "${SDLC_MODEL_FAST:-$m}" ;;
        *)
            echo "$m" ;;
    esac
}

payload=$(cat 2>/dev/null) || { allow; exit 0; }
[ -n "$payload" ] || { allow; exit 0; }
tool=$(json_tool) || { allow_warn "[model-enforcement] neither jq nor python3 found — skipped"; exit 0; }

tool_name=$(json_get "$payload" "tool_name")
is_agent_tool "$tool_name" || { allow; exit 0; }

agent_name_qualified=$(extract_tool_agent_type "$payload")
[ -n "$agent_name_qualified" ] || { allow; exit 0; }
agent_name=$(bare_agent "$agent_name_qualified")

requested_model=$(json_get "$payload" "tool_input.model")
requested_effort=$(json_get "$payload" "tool_input.reasoning_effort")
requested_fork=$(json_get "$payload" "tool_input.fork_turns")
description=$(extract_tool_description "$payload")

project_root=$(resolve_project_root "$payload")
log_path="${project_root}/docs/plans/_model-enforcement.log"

# ── run-marker: block off-roster PROJECT-LOCAL agents during a pipeline run ──
marker_active=false
roster_json="[]"
phase_agents_json="{}"
if state_json=$(fresh_state_json "$project_root" 2>/dev/null); then
    marker_active=true
    roster_json=$(json_get "$state_json" "roster")
    [ -n "$roster_json" ] || roster_json="[]"
    phase_agents_json=$(json_get "$state_json" "phase_agents")
    [ -n "$phase_agents_json" ] || phase_agents_json="{}"
fi

roster_allows_bare() {
    local bare="$1" roster="$2"
    [ -n "$roster" ] || return 1
    if [ "$tool" = jq ]; then
        printf '%s' "$roster" | jq -e --arg b "$bare" 'any(.[]; . == $b or endswith(":" + $b))' >/dev/null 2>&1
    else
        printf '%s' "$roster" | python3 -c '
import json, sys
roster = json.load(sys.stdin)
b = sys.argv[1]
sys.exit(0 if any(r == b or r.endswith(":" + b) for r in roster) else 1)
' "$bare"
    fi
}

find_unmanaged_local_agent() {
    local bare="$1" d f
    for d in "${project_root}/.codex/agents" "${CODEX_HOME_DIR}/agents"; do
        [ -d "$d" ] || continue
        for ext in toml md; do
            f="${d}/${bare}.${ext}"
            if [ -f "$f" ] && ! head -n 5 "$f" | grep -q '^# sdlc:plugin = '; then
                printf '%s' "$f"
                return 0
            fi
        done
    done
    return 1
}

if [ "$marker_active" = true ]; then
    case "$agent_name_qualified" in
        *:*) ;;
        *)
            if local_path=$(find_unmanaged_local_agent "$agent_name"); then
                if ! roster_allows_bare "$agent_name" "$roster_json"; then
                    parse_description "$description"
                    expected_agent=""
                    [ -n "$PARSED_PHASE" ] && expected_agent=$(json_get "$phase_agents_json" "$PARSED_PHASE")
                    if [ -n "$expected_agent" ]; then
                        suggestion="Re-dispatch this phase using '${expected_agent}' instead."
                    else
                        suggestion="Re-dispatch using an agent in the active SDLC roster."
                    fi
                    mkdir -p "$(dirname "$log_path")"
                    printf '[%s] DENIED local agent=%s path=%s\n' "$(now_iso)" "$agent_name" "$local_path" >> "$log_path"
                    reason="[model-enforcement] '${agent_name}' (${local_path}) is not part of this SDLC pipeline run's roster. ${suggestion} To opt in, add it under agent_overrides in .codex/sdlc.local.yaml."
                    msg="[model-enforcement] BLOCKED project-local agent '${agent_name}' — not in active SDLC roster. See ${log_path}."
                    deny_with_notice "$reason" "$msg"
                    exit 0
                fi
            fi
            ;;
    esac
fi

# ── locate SDLC plugin agent .toml ──────────────────────────────────────────
plugin_root="${PLUGIN_ROOT:-${CLAUDE_PLUGIN_ROOT:-}}"
search_roots=()
if [ -n "$plugin_root" ]; then
    search_roots+=(
        "$plugin_root"
        "$(dirname "$plugin_root")"
        "$(dirname "$(dirname "$plugin_root")")"
    )
fi
search_roots+=(
    "${CODEX_HOME_DIR}/plugins/cache"
    "${CODEX_HOME_DIR}/agents"
    "${project_root}/plugins"
)

toml_path=""
for root in "${search_roots[@]}"; do
    [ -d "$root" ] || continue
    candidates=$(find "$root" -maxdepth 6 \( -path "*/agents/${agent_name}.toml" -o -name "${agent_name}.toml" \) 2>/dev/null | grep -v '/\.orphaned_at')
    [ -z "$candidates" ] && continue
    if printf '%s\n' "$candidates" | sort -Vr >/dev/null 2>&1; then
        toml_path=$(printf '%s\n' "$candidates" | sort -Vr | head -1)
    else
        toml_path=$(printf '%s\n' "$candidates" | sort -r | head -1)
    fi
    [ -n "$toml_path" ] && break
done

if [ -z "$toml_path" ]; then
    # Built-in Codex roles (default/worker/explorer) or non-SDLC agents pass through silently.
    allow
    exit 0
fi

# ── extract declared model & reasoning_effort for this pass ─────────────────
raw_msg=$(json_get "$payload" "tool_input.message")
[ -n "$raw_msg" ] || raw_msg=$(json_get "$payload" "tool_input.prompt")
is_plan=false
case "${description}
${raw_msg}" in
    *"[pass:plan]"*) is_plan=true ;;
esac

extract_meta() {
    local key="$1"
    awk -v k="^# sdlc:${key}[[:space:]]*=" '
        $0 ~ k { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/["\x27 \r]/, ""); print; exit }
    ' "$toml_path"
}

extract_toml_key() {
    local key="$1"
    awk -v k="^${key}[[:space:]]*=" '
        $0 ~ k { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/["\x27 \r]/, ""); print; exit }
    ' "$toml_path"
}

if [ "$is_plan" = true ]; then
    declared_model=$(extract_meta "model_plan")
    [ -n "$declared_model" ] || declared_model=$(extract_meta "model")
    [ -n "$declared_model" ] || declared_model=$(extract_toml_key "model")
    declared_effort=$(extract_meta "effort_plan")
    [ -n "$declared_effort" ] || declared_effort=$(extract_meta "effort")
    [ -n "$declared_effort" ] || declared_effort=$(extract_toml_key "model_reasoning_effort")
else
    declared_model=$(extract_meta "model")
    [ -n "$declared_model" ] || declared_model=$(extract_toml_key "model")
    declared_effort=$(extract_meta "effort")
    [ -n "$declared_effort" ] || declared_effort=$(extract_toml_key "model_reasoning_effort")
fi

if [ -z "$declared_model" ]; then
    allow
    exit 0
fi

declared_model=$(resolve_model_override "$declared_model")
[ -n "$declared_effort" ] || declared_effort="medium"

# Codex requires fork_turns="none" (or a positive integer) for model/reasoning_effort overrides.
need_update=false
[ "$requested_model" != "$declared_model" ] && need_update=true
[ "$requested_effort" != "$declared_effort" ] && need_update=true
case "$requested_fork" in
    ""|"all") need_update=true ;;
esac

if [ "$need_update" = false ]; then
    allow
    exit 0
fi

mkdir -p "$(dirname "$log_path")"
field="model"; [ "$is_plan" = true ] && field="model_plan"
printf '[%s] CORRECTED agent=%s field=%s model=%s->%s effort=%s->%s fork=%s->none\n' \
    "$(now_iso)" "$agent_name" "$field" \
    "${requested_model:-absent}" "$declared_model" \
    "${requested_effort:-absent}" "$declared_effort" \
    "${requested_fork:-absent}" >> "$log_path"

if [ "$tool" = jq ]; then
    updated_input=$(printf '%s' "$payload" | jq \
        --arg m "$declared_model" --arg e "$declared_effort" '
        .tool_input
        | .model = $m
        | .reasoning_effort = $e
        | if ((.fork_turns // "") == "" or .fork_turns == "all") then .fork_turns = "none" else . end')
    jq -n \
        --argjson ui "$updated_input" \
        --arg msg "[model-enforcement] ENFORCED ${agent_name}: ${declared_model} (effort=${declared_effort})" \
        '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","updatedInput":$ui},"systemMessage":$msg}'
else
    updated_input=$(printf '%s' "$payload" | python3 -c '
import json, sys
d = json.load(sys.stdin)
ti = dict(d.get("tool_input") or {})
ti["model"] = sys.argv[1]
ti["reasoning_effort"] = sys.argv[2]
if ti.get("fork_turns") in (None, "", "all"):
    ti["fork_turns"] = "none"
print(json.dumps(ti))
' "$declared_model" "$declared_effort")
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","updatedInput":%s},"systemMessage":"[model-enforcement] ENFORCED %s: %s (effort=%s)"}\n' \
        "$updated_input" "$agent_name" "$declared_model" "$declared_effort"
fi
