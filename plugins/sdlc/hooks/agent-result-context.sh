#!/usr/bin/env bash
# PostToolUse(Agent) hook for Codex: inject per-dispatch telemetry, running totals
# (phases + orchestrator + nested), cost-cap alert, and stack post-implement diagnostics.
set -uo pipefail

COMPACT_BUDGET_TOKENS=3000
POST_CHECK_MAX_CHARS=6000

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"
REPORT="${HOOK_DIR}/../scripts/usage-report.sh"

quiet() { exit 0; }

payload=$(cat 2>/dev/null) || quiet
[ -n "$payload" ] || quiet
command -v jq >/dev/null 2>&1 || quiet
[ -f "$REPORT" ] || quiet
[ "$(json_get "$payload" "hook_event_name")" = "PostToolUse" ] || quiet
is_agent_tool "$(json_get "$payload" "tool_name")" || quiet

description=$(extract_tool_description "$payload")
parse_description "$description"
[ -n "$PARSED_PHASE" ] || quiet
agent_type=$(bare_agent "$(extract_tool_agent_type "$payload")")
[ -n "$agent_type" ] || quiet

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || quiet
slug=$(json_get "$state" "task_slug")
[ -n "$slug" ] || quiet

report=$(bash "$REPORT" "$slug" --project-root "$root" 2>/dev/null) || quiet
[ -n "$report" ] || quiet

text=$(printf '%s' "$report" | jq -r \
    --arg at "$agent_type" --arg ph "$PARSED_PHASE" --arg as "$PARSED_ASPECT" --arg pa "$PARSED_PASS" \
    --arg desc "$description" --argjson state "$state" --argjson budget "$COMPACT_BUDGET_TOKENS" '
    def nz: if . == null then "—" else tostring end;
    def money: if . == null then "—" else "$" + (tostring) end;
    ([ .dispatches[]
       | select((.nested | not) and .agent_type == $at and .phase == $ph
                and ((.aspect // "") == $as) and ((.pass // "") == $pa)) ]
     | sort_by(.started_at // "") | last) as $r
    | if $r == null then empty else
      ("SDLC telemetry for \($desc): usage_source=\($r.status | if . == "completed" then "measured" else . end) model_id=\($r.model | nz) input=\($r.input_tokens | nz) (cache_read=\($r.cache_read_input_tokens | nz)) output=\($r.output_tokens | nz) turns=\($r.turns | nz) cost_usd=\($r.cost_usd | nz) pricing_note=\($r.pricing_note | nz)"),
      ("Running total: phases=\(.total_cost_usd | money) orchestrator=\(.orchestrator_cost_usd // 0 | money) nested=\(.nested_cost_usd | money) (measured rows)"),
      (if (($r.last_message_chars // 0) / 4 | floor) > $budget
       then "compact_handoff_violation: true (~\(($r.last_message_chars / 4) | floor) tokens > \($budget))" else empty end),
      (($state.max_total_cost_usd) as $cap
       | if ($cap | type) == "number" and .total_cost_usd > $cap then
           ([ $state.resolved_phases[]?[]? ]
            | map(select(. as $p
                         | [ ($state.phase_status // {}) | to_entries[]
                             | select((.key | split("/")[0]) == $p)
                             | select(.value | IN("completed","skipped","skipped-cost-cap") | not) ]
                         | length > 0))
            | join(", ")) as $remaining
           | "💸 Cost cap exceeded for workflow '\''\($state.active_workflow // "default")'\''\n   Cap: $\($cap)   Spent so far: $\(.total_cost_usd) (through phase \($ph))\n   Remaining phases: \(if $remaining == "" then "none" else $remaining end)\nAsk the user: continue / stop here (SKILL.md 3d-3)."
         else empty end)
    end' 2>/dev/null)
[ -n "$text" ] || quiet

agent_id=$(printf '%s' "$report" | jq -r --arg at "$agent_type" --arg ph "$PARSED_PHASE" --arg as "$PARSED_ASPECT" --arg pa "$PARSED_PASS" '
    [ .dispatches[] | select((.nested | not) and .agent_type == $at and .phase == $ph
                             and ((.aspect // "") == $as) and ((.pass // "") == $pa)) ]
    | sort_by(.started_at // "") | last | .agent_id // empty' 2>/dev/null)
if [ -n "$agent_id" ]; then
    check=$(jq -R 'fromjson? // empty' "${root}/docs/plans/${slug}/_usage.jsonl" 2>/dev/null \
        | jq -rs --arg id "$agent_id" --argjson max "$POST_CHECK_MAX_CHARS" '
            [.[] | select(.event == "post_check" and .agent_id == $id) | .message] | last // empty
            | if length > $max then .[0:$max] + "\n… truncated; re-run the check for the rest." else . end' 2>/dev/null)
    [ -z "$check" ] || text="${text}
${check}"
fi

jq -cn --arg t "$text" '{hookSpecificOutput:{hookEventName:"PostToolUse", additionalContext:$t}}'
exit 0
