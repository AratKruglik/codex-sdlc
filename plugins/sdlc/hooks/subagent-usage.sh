#!/usr/bin/env bash
# SubagentStop hook for Codex: summarize a finished subagent's token usage and append a
# "stop" row to docs/plans/{slug}/_usage.jsonl.
#
# Measurement priority (Codex-first):
#   1. Aggregate `model_usage` rows recorded by Codex's native `PostModelRequest` hook
#      (hooks/model-usage.sh) for this `agent_id`. This avoids relying on unstable
#      rollout transcript formats and captures exact cached input + reasoning output tokens.
#   2. Fallback: parse `agent_transcript_path` if present (handles environments where
#      PostModelRequest was skipped or in synthetic tests).
#   3. Otherwise: emit `usage_source: "transcript_missing"` with null tokens.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

PRICING="${SDLC_PRICING_FILE:-${HOOK_DIR}/../references/pricing.json}"

payload=$(cat 2>/dev/null) || exit 0
[ -n "$payload" ] || exit 0
tool=$(json_tool) || exit 0
[ "$(json_get "$payload" "hook_event_name")" = "SubagentStop" ] || exit 0

root=$(resolve_project_root "$payload")
slug=$(active_task_slug "$root") || exit 0
log=$(usage_log_path "$root" "$slug") || exit 0

agent_id=$(json_get "$payload" "agent_id")
[ -n "$agent_id" ] || exit 0
agent_type=$(bare_agent "$(json_get "$payload" "agent_type")")
last_message=$(handoff_message "$payload")
last_chars=${#last_message}
ts=$(now_iso)

# ── Path 1: Native Codex PostModelRequest rows for this agent_id ────────────
if [ "$tool" = jq ] && [ -f "$log" ]; then
    pricing_json=$(cat "$PRICING" 2>/dev/null || echo '{}')
    row=$(jq -c -R 'fromjson? // empty' "$log" 2>/dev/null \
        | jq -sc --arg ts "$ts" --arg id "$agent_id" --arg at "$agent_type" \
                 --argjson lc "$last_chars" --argjson pricing "$pricing_json" '
        [ .[] | select(.event == "model_usage" and .agent_id == $id) ] as $reqs
        | if ($reqs | length) == 0 then empty else
          {
            input:  ([$reqs[] | .input_tokens // 0] | add // 0),
            output: ([$reqs[] | .output_tokens // 0] | add // 0),
            cw:     ([$reqs[] | .cache_creation_input_tokens // 0] | add // 0),
            cr:     ([$reqs[] | .cache_read_input_tokens // 0] | add // 0),
            reason: ([$reqs[] | .reasoning_output_tokens // 0] | add // 0),
            turns:  ($reqs | length),
            model:  ([$reqs[] | .model // empty | select(. != "unknown")] | last // "unknown"),
            cost:   (if any($reqs[]; .cost_usd == null) then null else ([$reqs[] | .cost_usd // 0] | add | . * 1000000 | round / 1000000) end),
            credits:(if any($reqs[]; .credits == null) then null else ([$reqs[] | .credits // 0] | add | . * 10000 | round / 10000) end)
          } as $u
          | {
              event: "stop", ts: $ts, agent_id: $id, agent_type: $at, model: $u.model,
              input_tokens: $u.input, output_tokens: $u.output,
              cache_creation_input_tokens: $u.cw, cache_read_input_tokens: $u.cr,
              reasoning_output_tokens: $u.reason,
              turns: $u.turns, cost_usd: $u.cost, credits: $u.credits,
              pricing_note: (if $u.cost == null then "unknown model" else null end),
              last_message_chars: $lc, usage_source: "measured"
            }
        end' 2>/dev/null)
    if [ -n "${row:-}" ]; then
        append_row "$log" "$row"
        exit 0
    fi
fi

# ── Path 2: Transcript fallback ─────────────────────────────────────────────
subagent_file=$(subagent_transcript "$payload")
if [ -z "$subagent_file" ]; then
    if [ "$tool" = jq ]; then
        row=$(jq -cn --arg ts "$ts" --arg id "$agent_id" --arg at "$agent_type" --argjson lc "$last_chars" \
            '{event:"stop", ts:$ts, agent_id:$id, agent_type:$at, model:null,
              input_tokens:null, output_tokens:null, cache_creation_input_tokens:null,
              cache_read_input_tokens:null, reasoning_output_tokens:null, turns:null,
              cost_usd:null, credits:null, pricing_note:null,
              last_message_chars:$lc, usage_source:"transcript_missing"}')
    else
        row=$(python3 -c '
import json, sys
print(json.dumps({"event":"stop","ts":sys.argv[1],"agent_id":sys.argv[2],"agent_type":sys.argv[3],
  "model":None,"input_tokens":None,"output_tokens":None,"cache_creation_input_tokens":None,
  "cache_read_input_tokens":None,"reasoning_output_tokens":None,"turns":None,
  "cost_usd":None,"credits":None,"pricing_note":None,
  "last_message_chars":int(sys.argv[4]),"usage_source":"transcript_missing"}, separators=(",",":")))
' "$ts" "$agent_id" "$agent_type" "$last_chars")
    fi
    append_row "$log" "$row"
    exit 0
fi

if [ "$tool" = jq ]; then
    pricing_json=$(cat "$PRICING" 2>/dev/null || echo '{}')
    row=$(jq -c -R 'fromjson? // empty' "$subagent_file" 2>/dev/null \
        | jq -sc --arg ts "$ts" --arg id "$agent_id" --arg at "$agent_type" \
                 --argjson lc "$last_chars" --argjson pricing "$pricing_json" '
        [ .[] | select(.type == "assistant" and (.message.usage? // null) != null) ]
        | to_entries
        | map({key: (.value.message.id // ("__line_" + (.key|tostring))), value: .value})
        | reduce .[] as $e ({}; .[$e.key] = $e.value)
        | [ .[] ] as $msgs
        | {
            input:  ([$msgs[] | .message.usage.input_tokens // 0] | add // 0),
            output: ([$msgs[] | .message.usage.output_tokens // 0] | add // 0),
            cw:     ([$msgs[] | .message.usage.cache_creation_input_tokens // 0] | add // 0),
            cr:     ([$msgs[] | (.message.usage.cached_input_tokens // .message.usage.cache_read_input_tokens // 0)] | add // 0),
            turns:  ($msgs | length),
            model:  ([$msgs[] | .message.model // empty | select(. != "unknown")] | last // "unknown")
          } as $u
        | ($u.model | ascii_downcase) as $m
        | ([ ($pricing.match // [])[] | . as $rule | select($m | test($rule.pattern; "i")) | .tier ] | first // null) as $tier
        | (if $tier != null then $pricing.tiers[$tier] else null end) as $p
        | {
            event: "stop", ts: $ts, agent_id: $id, agent_type: $at, model: $u.model,
            input_tokens: $u.input, output_tokens: $u.output,
            cache_creation_input_tokens: $u.cw, cache_read_input_tokens: $u.cr,
            turns: $u.turns,
            cost_usd: (if $p == null then null else
                (($u.input * $p.input + $u.cw * $p.input * ($p.cache_write_multiplier // 1)
                  + $u.cr * $p.input * $p.cache_read_multiplier + $u.output * $p.output) / 1000000
                 * 1000000 | round / 1000000) end),
            pricing_note: (if $p == null then "unknown model" else null end),
            last_message_chars: $lc, usage_source: "measured"
          }' 2>/dev/null)
else
    row=$(python3 - "$subagent_file" "$PRICING" "$ts" "$agent_id" "$agent_type" "$last_chars" <<'PY' 2>/dev/null
import json, re, sys
path, pricing_path, ts, agent_id, agent_type, last_chars = sys.argv[1:7]
msgs, line_no = {}, 0
with open(path, encoding="utf-8", errors="replace") as fh:
    for line in fh:
        line_no += 1
        try:
            e = json.loads(line)
        except Exception:
            continue
        if e.get("type") != "assistant":
            continue
        m = e.get("message") or {}
        if not m.get("usage"):
            continue
        msgs[m.get("id") or f"__line_{line_no}"] = m
def n(v):
    try: return int(v or 0)
    except Exception: return 0
u = {"input": 0, "output": 0, "cw": 0, "cr": 0}
model = "unknown"
for m in msgs.values():
    us = m["usage"]
    u["input"] += n(us.get("input_tokens")); u["output"] += n(us.get("output_tokens"))
    u["cw"] += n(us.get("cache_creation_input_tokens"))
    u["cr"] += n(us.get("cached_input_tokens") or us.get("cache_read_input_tokens"))
    if m.get("model") and m["model"] != "unknown":
        model = m["model"]
try:
    pricing = json.load(open(pricing_path))
except Exception:
    pricing = {}
tier = None
for rule in pricing.get("match", []):
    if re.search(rule["pattern"], model.lower(), re.I):
        tier = rule["tier"]; break
p = pricing.get("tiers", {}).get(tier) if tier else None
cost = None
if p:
    cost = round((u["input"] * p["input"] + u["cw"] * p["input"] * p.get("cache_write_multiplier", 1.0)
                  + u["cr"] * p["input"] * p["cache_read_multiplier"] + u["output"] * p["output"]) / 1e6, 6)
print(json.dumps({"event": "stop", "ts": ts, "agent_id": agent_id, "agent_type": agent_type,
    "model": model, "input_tokens": u["input"], "output_tokens": u["output"],
    "cache_creation_input_tokens": u["cw"], "cache_read_input_tokens": u["cr"],
    "turns": len(msgs), "cost_usd": cost, "pricing_note": None if p else "unknown model",
    "last_message_chars": int(last_chars), "usage_source": "measured"}, separators=(",", ":")))
PY
)
fi

[ -n "${row:-}" ] && append_row "$log" "$row"
exit 0
