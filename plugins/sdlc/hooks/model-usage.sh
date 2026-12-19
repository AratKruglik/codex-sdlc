#!/usr/bin/env bash
# PostModelRequest hook (Codex-native): record exact per-request token usage for BOTH
# subagents AND the orchestrator main thread into docs/plans/{slug}/_usage.jsonl.
#
# Codex sends JSON on stdin:
#   { "hook_event_name": "PostModelRequest", "session_id": "...", "cwd": "...",
#     "turn_id": "...", "model": "gpt-6.2-sol", "agent_id": "..."|null,
#     "agent_type": "..."|null, "status": "completed"|"failed"|"cancelled",
#     "error": null|"...",
#     "token_usage": { "input_tokens": N, "cached_input_tokens": N,
#                      "output_tokens": N, "reasoning_output_tokens": N } }
#
# Why this matters (upgrade over claude-sdlc):
#   In Claude Code, telemetry had to parse private subagent JSONL transcripts on SubagentStop
#   and could never meter the orchestrator's own consumption (MODEL-ROUTING.md D7).
#   Codex's PostModelRequest hook gives exact token_usage directly for every model request
#   attempt, including the orchestrator itself (where agent_id is absent/null).
#
# Contract: diagnostic-only, prints NOTHING to stdout, marker-gated, fails open silently.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

PRICING="${SDLC_PRICING_FILE:-${HOOK_DIR}/../references/pricing.json}"

payload=$(cat 2>/dev/null) || exit 0
[ -n "$payload" ] || exit 0
tool=$(json_tool) || exit 0
[ "$(json_get "$payload" "hook_event_name")" = "PostModelRequest" ] || exit 0

root=$(resolve_project_root "$payload")
slug=$(active_task_slug "$root") || exit 0
log=$(usage_log_path "$root" "$slug") || exit 0
ts=$(now_iso)

if [ "$tool" = jq ]; then
    pricing_json=$(cat "$PRICING" 2>/dev/null || echo '{}')
    row=$(printf '%s' "$payload" | jq -c --arg ts "$ts" --argjson pricing "$pricing_json" '
        select((.token_usage // null) != null)
        | (.model // "unknown") as $model
        | ($model | ascii_downcase) as $m
        | ([ ($pricing.match // [])[] | . as $rule | select($m | test($rule.pattern; "i")) | .tier ] | first // null) as $tier
        | (if $tier != null then $pricing.tiers[$tier] else null end) as $p
        | (.token_usage.input_tokens // 0) as $raw_in
        | (.token_usage.cached_input_tokens // .token_usage.cache_read_input_tokens // 0) as $cr
        | (if $raw_in >= $cr then ($raw_in - $cr) else $raw_in end) as $uncached_in
        | (.token_usage.output_tokens // 0) as $out
        | (.token_usage.reasoning_output_tokens // 0) as $reason
        | ((.agent_id // "") | if . == "" then null else . end) as $aid
        | ((.agent_type // "") | split(":") | last | if . == "" then null else . end) as $at
        | {
            event: "model_usage",
            ts: $ts,
            role: (if $aid == null then "orchestrator" else "subagent" end),
            agent_id: $aid,
            agent_type: $at,
            turn_id: (.turn_id // null),
            status: (.status // "completed"),
            model: $model,
            input_tokens: $uncached_in,
            cache_read_input_tokens: $cr,
            cache_creation_input_tokens: 0,
            output_tokens: $out,
            reasoning_output_tokens: $reason,
            cost_usd: (if $p == null then null else
                (($uncached_in * $p.input + $cr * $p.input * $p.cache_read_multiplier + $out * $p.output) / 1000000
                 * 1000000 | round / 1000000) end),
            credits: (if $p == null or ($p.credits_input // null) == null then null else
                (($uncached_in * $p.credits_input + $cr * $p.credits_cached_input + $out * $p.credits_output) / 1000000
                 * 10000 | round / 10000) end),
            pricing_note: (if $p == null then "unknown model" else null end)
          }' 2>/dev/null)
else
    row=$(python3 - "$PRICING" "$ts" <<'PY' 2>/dev/null <<<"$payload"
import json, re, sys
pricing_path, ts = sys.argv[1:3]
d = json.load(sys.stdin)
tu = d.get("token_usage")
if not isinstance(tu, dict):
    sys.exit(0)
model = d.get("model") or "unknown"
raw_in = int(tu.get("input_tokens") or 0)
cr = int(tu.get("cached_input_tokens") or tu.get("cache_read_input_tokens") or 0)
uncached_in = raw_in - cr if raw_in >= cr else raw_in
out = int(tu.get("output_tokens") or 0)
reason = int(tu.get("reasoning_output_tokens") or 0)
aid = d.get("agent_id") or None
at_raw = d.get("agent_type") or ""
at = at_raw.split(":")[-1] if at_raw else None
try:
    pricing = json.load(open(pricing_path))
except Exception:
    pricing = {}
tier = None
for rule in pricing.get("match", []):
    if re.search(rule["pattern"], model.lower(), re.I):
        tier = rule["tier"]
        break
p = pricing.get("tiers", {}).get(tier) if tier else None
cost = None
credits = None
if p:
    cost = round((uncached_in * p["input"] + cr * p["input"] * p["cache_read_multiplier"] + out * p["output"]) / 1e6, 6)
    if "credits_input" in p:
        credits = round((uncached_in * p["credits_input"] + cr * p["credits_cached_input"] + out * p["credits_output"]) / 1e6, 4)
print(json.dumps({
    "event": "model_usage", "ts": ts,
    "role": "orchestrator" if aid is None else "subagent",
    "agent_id": aid, "agent_type": at,
    "turn_id": d.get("turn_id"), "status": d.get("status") or "completed",
    "model": model, "input_tokens": uncached_in,
    "cache_read_input_tokens": cr, "cache_creation_input_tokens": 0,
    "output_tokens": out, "reasoning_output_tokens": reason,
    "cost_usd": cost, "credits": credits,
    "pricing_note": None if p else "unknown model",
}, separators=(",", ":")))
PY
)
fi

[ -n "${row:-}" ] && append_row "$log" "$row"
exit 0
