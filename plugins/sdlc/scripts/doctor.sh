#!/usr/bin/env bash
# Collects everything $sdlc:doctor reports for Codex and prints it — JSON with --json,
# human-readable report otherwise. Read-only except seeding docs/cost-baseline.md when absent.
#
# Usage: doctor.sh [--repo DIR] [--plugins-root DIR] [--dev-root DIR] [--json]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CODEX_HOME_DIR="${CODEX_HOME:-${HOME}/.codex}"
MARKER_MAX_AGE_SECONDS=21600

repo="."
plugins_root="${CODEX_HOME_DIR}/plugins/cache"
dev_root=""
json_out=false

while [ $# -gt 0 ]; do
    case "$1" in
        --repo)         repo="${2:-.}"; shift 2 ;;
        --plugins-root) plugins_root="${2:-}"; shift 2 ;;
        --dev-root)     dev_root="${2:-}"; shift 2 ;;
        --json)         json_out=true; shift ;;
        -h|--help)      sed -n '2,6p' "$0"; exit 0 ;;
        *)              echo "usage: doctor.sh [--repo DIR] [--plugins-root DIR] [--dev-root DIR] [--json]" >&2; exit 2 ;;
    esac
done

command -v jq >/dev/null 2>&1 || { echo '{"error":"jq is required"}'; exit 3; }

repo_abs=$(cd "$repo" 2>/dev/null && pwd -P) || repo_abs="$repo"
scan_root="$plugins_root"
if [ -z "$(find "$plugins_root" -name stack.md -type f 2>/dev/null | head -1)" ] && [ -n "$dev_root" ]; then
    scan_root="${dev_root%/plugins}/plugins"
    [ -d "$scan_root" ] || scan_root="$dev_root"
fi

now_epoch=$(date -u +%s)
iso_to_epoch() {
    local ts="$1" bsd
    bsd=$(printf '%s' "$ts" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')
    date -u -d "$ts" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%S%z" "$bsd" +%s 2>/dev/null || echo ""
}

plugin_name_of_dir() {
    local base
    base=$(basename "$1")
    case "$base" in [0-9]*|local) basename "$(dirname "$1")" ;; *) printf '%s' "$base" ;; esac
}

# ── 1-2. dependencies ───────────────────────────────────────────────────────
while IFS= read -r f; do
    [ -n "$f" ] || continue
    jq -e . "$f" >/dev/null 2>&1 || { echo "{\"error\":\"malformed runtime-dependencies.json: $f\"}"; exit 1; }
done < <(find "$scan_root" -maxdepth 5 -name runtime-dependencies.json 2>/dev/null)
if [ -f "${SCRIPT_DIR}/deps-preflight.sh" ]; then
    deps=$(bash "${SCRIPT_DIR}/deps-preflight.sh" --plugins-root "$plugins_root" ${dev_root:+--dev-root "$dev_root"})
else
    deps='{"results":{},"all_satisfied":true,"dependencies":[],"security_guidance_available":false}'
fi
deps_preflight=$(jq -c '(.dependencies // []) | map({(.name): {status, policy, missing_skills: (.missing_skills // []), install_command: (.install_command // []), version: (.version // null)}}) | add // {}' <<<"$deps")
would_abort=$(jq -r '[(.dependencies // [])[] | select(.status == "missing" and .policy == "block")] | length > 0' <<<"$deps")

# ── 3. stack ────────────────────────────────────────────────────────────────
stack_fresh=$(bash "${SCRIPT_DIR}/detect-stack.sh" --repo "$repo" --plugins-root "$scan_root")
plugin_data="${PLUGIN_DATA:-${CLAUDE_PLUGIN_DATA:-}}"
cache_dir="${plugin_data:+${plugin_data}/stack-cache}"
[ -n "$cache_dir" ] || cache_dir="${CODEX_HOME_DIR}/.sdlc-stack-cache"
if command -v shasum >/dev/null 2>&1; then digest=$(printf '%s' "$repo_abs" | shasum -a 1 | cut -c1-16)
elif command -v sha1sum >/dev/null 2>&1; then digest=$(printf '%s' "$repo_abs" | sha1sum | cut -c1-16)
else digest=""; fi
stack_cache='{"present":false,"age_seconds":null,"cached_primary":null,"agrees_with_fresh_detection":null}'
if [ -n "$digest" ] && [ -f "${cache_dir}/${digest}.json" ]; then
    cached=$(cat "${cache_dir}/${digest}.json" 2>/dev/null)
    if jq -e . <<<"$cached" >/dev/null 2>&1; then
        cached_at=$(iso_to_epoch "$(jq -r '.detected_at // empty' <<<"$cached")")
        age=null; [ -n "$cached_at" ] && age=$((now_epoch - cached_at))
        stack_cache=$(jq -cn --argjson age "$age" --argjson c "$cached" --argjson f "$stack_fresh" '
            {present: true, age_seconds: $age, cached_primary: ($c.primary_profile.stack // null),
             agrees_with_fresh_detection: (($c.primary_profile.stack // null) == ($f.primary_profile.stack // null) and ($c.aspect_ties // {}) == ($f.aspect_ties // {}))}')
    fi
fi
stack_json=$(jq -cn --argjson f "$stack_fresh" --argjson c "$stack_cache" '
    {active_profile: ($f.primary_profile.stack // null), primary_priority: ($f.primary_profile.priority // null),
     profile_source: ($f.primary_profile.source // null),
     all_installed: ($f.all_profiles // [] | map(.stack)), active_profiles: $f.active_profiles,
     aspect_ties: $f.aspect_ties, project_shape: ($f.project_shape // null), session_cache: $c}')

# ── 3b. Codex custom agents sync check ──────────────────────────────────────
agent_sync='{"in_sync":false,"total_available":0,"missing":0,"outdated":0}'
if [ -f "${SCRIPT_DIR}/sync-agents.sh" ]; then
    sync_raw=$(bash "${SCRIPT_DIR}/sync-agents.sh" --plugins-root "$plugins_root" ${dev_root:+--dev-root "$dev_root"} --dry-run --json 2>/dev/null || echo "")
    if [ -n "$sync_raw" ] && jq -e . <<<"$sync_raw" >/dev/null 2>&1; then
        agent_sync=$(jq -c '{in_sync, target_dir, total_available, missing: (.created | length), outdated: (.updated | length), skipped_user}' <<<"$sync_raw")
    fi
fi

# ── 4. cost baseline ────────────────────────────────────────────────────────
baseline="${repo}/docs/cost-baseline.md"
baseline_seeded=false
if [ ! -f "$baseline" ] && [ -f "${PLUGIN_DIR}/templates/cost-baseline.md" ]; then
    mkdir -p "${repo}/docs" 2>/dev/null && cp "${PLUGIN_DIR}/templates/cost-baseline.md" "$baseline" 2>/dev/null && baseline_seeded=true
fi
cost_baseline='{"available":false,"runs_aggregated":null,"avg_cost_per_medium_run_usd":null,"p90_cost_per_medium_run_usd":null,"cache_hit_ratio":null,"cost_scope":null,"last_updated":null,"seeded":false,"file_present":false}'
if [ -f "$baseline" ]; then
    summary=$(awk '/^```json summary/ { inb = 1; next } inb && /^```/ { exit } inb { print }' "$baseline")
    if [ -n "$summary" ] && jq -e . <<<"$summary" >/dev/null 2>&1; then
        cost_baseline=$(jq -c --argjson seeded "$baseline_seeded" '
            {available: ((.runs_aggregated // 0) > 0), runs_aggregated: (.runs_aggregated // 0),
             avg_cost_per_medium_run_usd, p90_cost_per_medium_run_usd, cache_hit_ratio,
             cost_scope: (.cost_scope // "full_pipeline_including_orchestrator"), last_updated, seeded: $seeded, file_present: true}' <<<"$summary")
    else
        cost_baseline=$(jq -c --argjson seeded "$baseline_seeded" '.file_present = true | .seeded = $seeded' <<<"$cost_baseline")
    fi
fi

# ── 5. model routing (from Codex agent .toml metadata) ──────────────────────
profile_agents() {
    local file="$1"
    awk '/^## Agents per phase/ { inb = 1; next } inb && /^## / { exit } inb { print }' "$file" \
        | sed -nE 's/^[-[:space:]]*[a-z_]+:[[:space:]]*([a-z][a-z0-9-]*)[[:space:]]*(#.*)?$/\1/p' \
        | grep -Ev '^(backend|frontend|database|infra|testing|messaging)$' | sort -u
}
profile_roles() {
    local file="$1"
    awk '/^## Agents per phase/ { inb = 1; next } inb && /^## / { exit } inb { print }' "$file" \
        | sed -nE 's/^[-[:space:]]*([a-z_]+):[[:space:]]*([a-z][a-z0-9-]*)?[[:space:]]*(#.*)?$/\1=\2/p' \
        | awk -F= '
            $1 ~ /^(backend|frontend|database|infra|testing|messaging)$/ { if (phase != "" && $2 != "") print phase "=" $2; next }
            { phase = $1; if ($2 != "") print $1 "=" $2 }'
}
primary_source=$(jq -r '.primary_profile.source // empty' <<<"$stack_fresh")
agents='[]'
roles='[]'
if [ -n "$primary_source" ] && [ -f "${scan_root}/${primary_source}" ]; then
    agents=$(profile_agents "${scan_root}/${primary_source}" | jq -R . | jq -sc .)
    roles=$(profile_roles "${scan_root}/${primary_source}" | jq -R 'split("=") | {role: .[0], agent: .[1]}' | jq -sc .)
    while IFS= read -r src; do
        [ -n "$src" ] && [ -f "${scan_root}/${src}" ] || continue
        extra=$(profile_agents "${scan_root}/${src}" | jq -R . | jq -sc .)
        agents=$(jq -cn --argjson a "$agents" --argjson b "$extra" '$a + $b | unique')
    done < <(jq -r '.active_profiles | to_entries[] | .value.source // empty' <<<"$stack_fresh" | sort -u)
fi

toml_meta() {
    awk -v k="^# sdlc:${2}[[:space:]]*=" '$0 ~ k { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/["\x27 \r]/, ""); print; exit }' "$1"
}
toml_field() {
    awk -v k="^${2}[[:space:]]*=" '$0 ~ k { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/["\x27 \r]/, ""); print; exit }' "$1"
}

declared='{}'
for agent in $(jq -r '.[]' <<<"$agents"); do
    file=$(find "$scan_root" -maxdepth 5 -path "*/agents/${agent}.toml" 2>/dev/null | sort -r | head -1)
    if [ -n "$file" ]; then
        model=$(toml_meta "$file" model); [ -n "$model" ] || model=$(toml_field "$file" model)
        plan=$(toml_meta "$file" model_plan)
        effort=$(toml_meta "$file" effort); [ -n "$effort" ] || effort=$(toml_field "$file" model_reasoning_effort)
        effort_plan=$(toml_meta "$file" effort_plan)
        declared=$(jq -c --arg a "$agent" --arg m "$model" --arg p "$plan" --arg e "$effort" --arg ep "$effort_plan" \
            '.[$a] = ({model: (if $m == "" then null else $m end), effort: (if $e == "" then null else $e end)}
                      + (if $p == "" then {} else {model_plan: $p, effort_plan: (if $ep == "" then "high" else $ep end)} end))' <<<"$declared")
    else
        declared=$(jq -c --arg a "$agent" '.[$a] = {model: null, missing: true}' <<<"$declared")
    fi
done

# Inspect Codex config.toml for [agents] and sandbox_mode
config_info='{"sandbox_mode":null,"default_subagent_model":null,"max_concurrent_threads":null,"hooks_disabled":false}'
if command -v python3 >/dev/null 2>&1; then
    config_info=$(python3 - "${CODEX_HOME_DIR}/config.toml" "${repo}/.codex/config.toml" <<'PY' 2>/dev/null || echo "$config_info"
import json, pathlib, sys, tomllib
merged = {}
for p in sys.argv[1:]:
    fp = pathlib.Path(p)
    if fp.is_file():
        try:
            d = tomllib.loads(fp.read_text(encoding="utf-8"))
            for k, v in d.items():
                if isinstance(v, dict) and isinstance(merged.get(k), dict):
                    merged[k].update(v)
                else:
                    merged[k] = v
        except Exception:
            pass
agents_tbl = merged.get("agents") if isinstance(merged.get("agents"), dict) else {}
feats_tbl = merged.get("features") if isinstance(merged.get("features"), dict) else {}
print(json.dumps({
    "sandbox_mode": merged.get("sandbox_mode"),
    "default_subagent_model": agents_tbl.get("default_subagent_model"),
    "max_concurrent_threads": agents_tbl.get("max_concurrent_threads_per_session") or agents_tbl.get("max_threads"),
    "hooks_disabled": feats_tbl.get("hooks") is False,
}))
PY
)
fi

env_overrides=$(jq -cn \
    --arg f "${SDLC_MODEL_FLAGSHIP:-}" --arg b "${SDLC_MODEL_BALANCED:-}" --arg fa "${SDLC_MODEL_FAST:-}" \
    --arg ni "${SDLC_NONINTERACTIVE:-}" \
    '{flagship: (if $f == "" then null else $f end), balanced: (if $b == "" then null else $b end),
      fast: (if $fa == "" then null else $fa end), noninteractive: ($ni == "true" or $ni == "1")}')
model_routing=$(jq -cn --argjson d "$declared" --argjson ci "$config_info" --argjson eo "$env_overrides" '
    {declared_tiers: $d, codex_config: $ci, env_overrides: $eo,
     override_active: (($eo.flagship != null) or ($eo.balanced != null) or ($eo.fast != null))}')

# ── 6. shadowing + run marker ───────────────────────────────────────────────
shadowing='[]'
for dir in "${repo}/.codex/agents" "${CODEX_HOME_DIR}/agents"; do
    [ -d "$dir" ] || continue
    for f in "$dir"/*.toml; do
        [ -f "$f" ] || continue
        # Managed SDLC copies are expected, not shadowing!
        head -n 5 "$f" | grep -q '^# sdlc:plugin = ' && continue
        name=$(basename "$f" .toml)
        hit=$(jq -r --arg n "$name" '.[] | select(. == $n)' <<<"$agents")
        role=""
        if [ -z "$hit" ]; then
            case "$name" in
                developer|dev|architect) role=development ;;
                qa|tester|test|qa-engineer) role=qa ;;
                security|security-reviewer) role=security ;;
                docs|writer|documenter) role=documentation ;;
                ba|analyst) role=business_analysis ;;
            esac
            [ -n "$role" ] && hit=$(jq -r --arg r "$role" '.[] | select(.role == $r) | .agent' <<<"$roles" | head -1)
        fi
        [ -n "$hit" ] || continue
        rel="$f"; case "$f" in "${repo}"/*) rel="${f#"${repo}"/}" ;; "${HOME}"/*) rel="\$HOME/${f#"${HOME}"/}" ;; esac
        shadowing=$(jq -c --arg p "$rel" --arg s "$hit" --arg r "${role:-$name}" '. + [{path: $p, shadows: $s, profile_role: $r}]' <<<"$shadowing")
    done
done

marker="${repo}/.codex/.sdlc-run-active.json"
run_marker='{"present":false,"schema_version":null,"stale":null,"resumable":null,"task_slug":null,"started_at":null,"updated_at":null,"age_seconds":null,"resume_count":null,"phase_status":null,"completed_steps":null,"total_steps":null}'
if [ -f "$marker" ] && state=$(cat "$marker" 2>/dev/null) && jq -e . <<<"$state" >/dev/null 2>&1; then
    ts=$(jq -r '.updated_at // .started_at // empty' <<<"$state")
    ep=$(iso_to_epoch "$ts"); age=null; [ -n "$ep" ] && age=$((now_epoch - ep))
    run_marker=$(jq -cn --argjson s "$state" --argjson age "$age" --argjson max "$MARKER_MAX_AGE_SECONDS" '
        ($s.phase_status // null) as $ps
        | {present: true, schema_version: ($s.schema_version // null),
           stale: (if $age == null then null else $age >= $max end),
           resumable: (($s.schema_version // 0) >= 2), task_slug: ($s.task_slug // null),
           started_at: ($s.started_at // null), updated_at: ($s.updated_at // null), age_seconds: $age,
           resume_count: ($s.resume_count // null), phase_status: $ps,
           completed_steps: (if $ps == null then null else [$ps[] | select(. == "completed" or . == "skipped" or . == "skipped-cost-cap")] | length end),
           total_steps: (if $ps == null then null else ($ps | length) end)}')
fi

# ── 7. dispatch telemetry ───────────────────────────────────────────────────
sdlc_hooks="${PLUGIN_DIR}/hooks/hooks.json"
hooks_registered=false
post_model_registered=false
events='[]'
if [ -f "$sdlc_hooks" ]; then
    events=$(jq -c '.hooks | keys' "$sdlc_hooks")
    hooks_registered=$(jq -r '
        (.hooks.SubagentStart // [] | map(.hooks[].command) | any(test("dispatch-log"))) and
        (.hooks.SubagentStop  // [] | map(.hooks[].command) | any(test("subagent-usage")))' "$sdlc_hooks")
    post_model_registered=$(jq -r '
        (.hooks.PostModelRequest // [] | map(.hooks[].command) | any(test("model-usage")))' "$sdlc_hooks")
fi
precommit=$(jq -r '.hooks.PreToolUse // [] | map(select(.matcher == "Bash") | .hooks[].command) | any(test("pre-commit-guard"))' "$sdlc_hooks" 2>/dev/null || echo false)
json_tool=neither; command -v jq >/dev/null 2>&1 && json_tool=jq
run_armed=$(jq -r 'if .present and .stale == false then true else false end' <<<"$run_marker")
guards='[]'
seen_guard_plugins=" "
while IFS= read -r hj; do
    [ -n "$hj" ] || continue
    pdir=$(dirname "$(dirname "$hj")")
    [ -f "${pdir}/stack.md" ] || continue
    pname=$(plugin_name_of_dir "$pdir")
    [ "$pname" = "sdlc" ] && continue
    case "$seen_guard_plugins" in *" ${pname} "*) continue ;; esac
    seen_guard_plugins="${seen_guard_plugins}${pname} "
    globs=$(jq -r '[.hooks.PreToolUse // [] | .[] | .hooks[].command | select(test("config-protection")) | capture("exec bash \"\\$s\" (?<args>[^;]*);").args] | .[0] // ""' "$hj" 2>/dev/null | tr -d "'" )
    check=$(jq -r '[.hooks.SubagentStop // [] | .[] | .hooks[].command | select(test("post-implement-check")) | capture("exec bash \"\\$s\" (?<args>[^;]*);").args] | .[0] // ""' "$hj" 2>/dev/null | sed -E "s/^(--lang [^ ]+ )?(--service-hint [^ ]+ )?-- //")
    matcher=$(jq -r '[.hooks.SubagentStop // [] | .[] | .matcher // ""] | .[0] // ""' "$hj" 2>/dev/null)
    resolves=false
    if [ -n "$check" ]; then
        first=${check%% *}
        (cd "$repo" 2>/dev/null && command -v "$first" >/dev/null 2>&1) && resolves=true
    fi
    guards=$(jq -c --arg p "$pname" --arg g "$globs" --arg c "$check" --arg m "$matcher" --argjson r "$resolves" --argjson a "$run_armed" '
        . + [{plugin: $p, protected_globs: ($g | split(" ") | map(select(. != ""))), post_implement_check: (if $c == "" then null else $c end),
              architect_matcher: (if $m == "" then null else $m end), check_resolves_in_project: $r, armed: $a}]' <<<"$guards")
done < <(find "$scan_root" -maxdepth 5 -path '*/hooks/hooks.json' 2>/dev/null | sort)
last_run=null
newest=$(ls -t "${repo}"/docs/plans/*/_usage.jsonl 2>/dev/null | head -1)
if [ -n "$newest" ]; then
    slug=$(basename "$(dirname "$newest")")
    report=$(bash "${SCRIPT_DIR}/usage-report.sh" "$slug" --project-root "$repo" 2>/dev/null)
    jq -e . <<<"$report" >/dev/null 2>&1 && last_run=$(jq -c '
        {task_slug, dispatches: (.dispatches | length), usage_source_summary,
         total_cost_usd, orchestrator_cost_usd, nested_cost_usd, cost_scope,
         unknown_model_ids: ([.dispatches[] | select(.pricing_note == "unknown model") | .model] | unique)}' <<<"$report")
fi
dispatch_telemetry=$(jq -cn --argjson hr "$hooks_registered" --argjson pm "$post_model_registered" --argjson ev "$events" --arg jt "$json_tool" --argjson pc "$precommit" \
    --argjson g "$guards" --argjson lr "$last_run" --argjson armed "$run_armed" '
    {hooks_registered: $hr, post_model_request_registered: $pm, events_registered: $ev, json_tool: $jt,
     pre_commit_guard_registered: $pc, guards_armed: $armed, stack_guards: $g, last_run: $lr}')

# ── 8. git flow ─────────────────────────────────────────────────────────────
detected=$(bash "${SCRIPT_DIR}/detect-git-flow.sh" --repo "$repo" 2>/dev/null)
jq -e . <<<"$detected" >/dev/null 2>&1 || detected='{"model":"unknown","confidence":"low"}'
local_yaml="${repo}/.codex/sdlc.local.yaml"
config_keys='[]'
config_model=""
if [ -f "$local_yaml" ]; then
    git_block=$(awk '/^git:[[:space:]]*$/ { inb = 1; next } inb && /^[^[:space:]]/ { exit } inb { print }' "$local_yaml")
    config_keys=$(printf '%s\n' "$git_block" | sed -nE 's/^  ([a-z_]+):.*$/\1/p' | jq -R . | jq -sc .)
    config_model=$(printf '%s\n' "$git_block" | sed -nE 's/^  model:[[:space:]]*([a-z-]+).*$/\1/p' | head -1)
fi
documented='[]'
for cand in AGENTS.md .codex/AGENTS.md CLAUDE.md CONTRIBUTING.md .cursorrules .github/pull_request_template.md .github/PULL_REQUEST_TEMPLATE.md; do
    [ -f "${repo}/${cand}" ] || continue
    states=false
    grep -Eiq 'git[- ]flow|github[- ]flow|trunk[- ]based|branch(es)? (off|from) (develop|main|master)|branches? must|feature/<|feature/\{|naming convention.*branch|branch.*naming convention' "${repo}/${cand}" 2>/dev/null && states=true
    documented=$(jq -c --arg p "$cand" --argjson s "$states" '. + [{path: $p, states_convention: $s}]' <<<"$documented")
done
gf_cache="${repo}/.codex/.sdlc-git-flow.json"
cache_json='{"present":false,"user_confirmed":null,"stale":null,"disagrees_with_detection":null,"detected_at":null,"model":null}'
if [ -f "$gf_cache" ] && cached=$(cat "$gf_cache" 2>/dev/null) && jq -e . <<<"$cached" >/dev/null 2>&1; then
    cep=$(iso_to_epoch "$(jq -r '.detected_at // empty' <<<"$cached")")
    cstale=null; [ -n "$cep" ] && { [ $((now_epoch - cep)) -ge 2592000 ] && cstale=true || cstale=false; }
    cache_json=$(jq -cn --argjson c "$cached" --argjson d "$detected" --argjson stale "$cstale" '
        {present: true, user_confirmed: ($c.user_confirmed // null), stale: $stale,
         disagrees_with_detection: (($c.model // null) != ($d.model // null)), detected_at: ($c.detected_at // null), model: ($c.model // null)}')
fi
git_flow=$(jq -cn --argjson d "$detected" --argjson keys "$config_keys" --arg cm "$config_model" --argjson doc "$documented" --argjson c "$cache_json" '
    ($d.model == "git-flow" and ($d.git_flow_cli_available // false) and ($d.git_flow_initialized // false)) as $cli
    | ($doc | map(select(.states_convention)) | length > 0) as $rules
    | {source: (if ($keys | length) > 0 then "config" else "detection" end), config_override_keys: $keys,
       config_model: (if $cm == "" then null else $cm end), detected: $d,
       branch_creation_method: (if $cli then "git-flow-cli" else "checkout-b" end),
       documented_conventions: $doc,
       topology_conflict: (if $rules and ($cm != "" and $cm != $d.model) then "config says \($cm), topology says \($d.model)" else null end),
       cache: $c}')

# ── 8b. Codex safety setup ──────────────────────────────────────────────────
rules_file="${repo}/.codex/rules/sdlc-safety.rules"
rules_present=false
rules_valid=null
if [ -f "$rules_file" ]; then
    rules_present=true
    if command -v codex >/dev/null 2>&1; then
        if codex execpolicy check --rules "$rules_file" -- git push --force origin main >/dev/null 2>&1; then
            rules_valid=true
        else
            rules_valid=false
        fi
    fi
fi
safety=$(jq -cn \
    --argjson rp "$rules_present" --argjson rv "$rules_valid" \
    --argjson check "$([ -f "${repo}/.codex/sdlc-check.sh" ] && echo true || echo false)" \
    --argjson ci "$config_info" '
    {safety_rules_present: $rp, safety_rules_valid: $rv,
     sandbox_mode: ($ci.sandbox_mode // "default"),
     hooks_disabled: ($ci.hooks_disabled // false),
     check_script: $check}')

# ── 9. assemble ─────────────────────────────────────────────────────────────
doc=$(jq -cn --argjson dp "$deps_preflight" --argjson st "$stack_json" --argjson as "$agent_sync" \
    --argjson cb "$cost_baseline" --argjson mr "$model_routing" --argjson sh "$shadowing" \
    --argjson rm "$run_marker" --argjson dt "$dispatch_telemetry" --argjson gf "$git_flow" \
    --argjson sf "$safety" --argjson wa "$would_abort" '
    {deps_preflight: $dp, stack: $st, agent_sync: $as, cost_baseline: $cb, model_routing: $mr,
     local_agent_shadowing: $sh, run_marker: $rm, dispatch_telemetry: $dt, git_flow: $gf,
     safety: $sf, would_abort_pipeline: $wa}')

if [ "$json_out" = true ]; then
    jq . <<<"$doc"
    exit 0
fi

# ── human rendering ─────────────────────────────────────────────────────────
age_text() {
    local s="$1"
    [ "$s" = null ] && { printf '?'; return; }
    if [ "$s" -ge 3600 ]; then printf '%dh' $((s / 3600)); else printf '%dm' $((s / 60)); fi
}

echo "🩺 Codex SDLC Doctor"
echo
echo "Dependencies (from runtime-dependencies.json):"
if [ "$(jq -r 'length' <<<"$deps_preflight")" = "0" ]; then
    echo "  🔌 no external dependencies declared."
else
    jq -r 'to_entries[] | .key as $n | .value
        | "  \($n) \(.version // "") [policy=\(.policy)]\n    status: \(if .status == "available" then "✅ available" else "⚠️ missing" end)"
          + (if (.missing_skills | length) > 0 then "\n    missing skills: \(.missing_skills | join(", "))" else "" end)
          + (if .status != "available" and (.install_command | length) > 0 then "\n    install:\n" + (.install_command | map("      " + .) | join("\n")) else "" end)
          + "\n"' <<<"$deps_preflight"
fi

echo "Stack profiles:"
jq -r '
    (if .active_profile then "  🎯 active: \(.active_profile) (priority=\(.primary_priority), from \(.profile_source))" else "  🎯 active: none matched" end),
    "  also installed: \((.all_installed | map(select(. != $a)) | join(", ")) | if . == "" then "—" else . end)",
    (if .session_cache.present | not then "  session cache: absent — $sdlc:start will run a full scan"
     elif .session_cache.agrees_with_fresh_detection then "  session cache: fresh (written \(.session_cache.age_seconds / 60 | floor)m ago by SessionStart hook)"
     else "  ⚠️  session cache disagrees with fresh detection: cached=\(.session_cache.cached_primary), detected=\(.active_profile) — run $sdlc:start --redetect-stack" end),
    (.aspect_ties | to_entries[] | "  ⚠️  aspect \(.key): tie between \(.value | join(", ")) — $sdlc:start will HALT; use --stack=NAME"),
    "  project shape: pm=\(.project_shape.package_manager // "—") test=\(.project_shape.test_command // "—") typecheck=\(.project_shape.typecheck_command // "—") framework=\(.project_shape.test_framework // "—")"
' --arg a "$(jq -r '.active_profile // ""' <<<"$stack_json")" <<<"$stack_json"
echo

echo "Custom agents sync (~/.codex/agents/):"
jq -r '
    if .total_available == 0 then "  ⚠️  no SDLC agent .toml files found under plugins root"
    elif .in_sync then "  ✅ all \(.total_available) SDLC custom agents synced in \(.target_dir)"
    else "  ⚠️  \(.missing) missing, \(.outdated) outdated in \(.target_dir) — run $sdlc:sync-agents (or bash plugins/sdlc/scripts/sync-agents.sh)" end
' <<<"$agent_sync"
echo

echo "Model routing & Codex config:"
jq -r '
    if .override_active then "  ℹ️  env tier override active: flagship=\(.env_overrides.flagship // "default") balanced=\(.env_overrides.balanced // "default") fast=\(.env_overrides.fast // "default")"
    else "  ✅ default GPT-6 tier routing active (Astra / Sol / Luna)" end,
    "  concurrency: max_concurrent_threads_per_session=\(.codex_config.max_concurrent_threads // "default (4)")",
    "  declared tiers:"
' <<<"$model_routing"
jq -r '.declared_tiers | to_entries[] | "    \(.key | . + (" " * (22 - length | if . < 1 then 1 else . end)))\(if .value.missing then "⚠️  agent .toml not found" elif .value.model_plan then "\(.value.model_plan)/\(.value.effort_plan) (plan) · \(.value.model)/\(.value.effort) (implement)" else "\(.value.model // "—")/\(.value.effort // "—")" end)"' <<<"$model_routing"
echo

echo "Dispatch telemetry:"
if [ "$(jq -r '.hooks_registered' <<<"$dispatch_telemetry")" = true ]; then
    pm_txt="absent"; [ "$(jq -r '.post_model_request_registered' <<<"$dispatch_telemetry")" = true ] && pm_txt="PostModelRequest active (measures subagents + orchestrator)"
    echo "  hooks: ✅ registered (${pm_txt}) — events: $(jq -r '.events_registered | join(", ")' <<<"$dispatch_telemetry")"
else
    echo "  hooks: ❌ dispatch telemetry hooks missing from hooks/hooks.json"
fi
echo "  trust: ℹ️  Remember to review & trust plugin hooks via \`/hooks\` in Codex CLI (or Settings > Hooks in the desktop app)."
echo

echo "Git flow:"
jq -r '
    (if .source == "config" then "  ⚠️  config overrides detection: model=\(.config_model // "detected")" else "  source: detection (no `git:` block in .codex/sdlc.local.yaml)" end),
    (if .detected.model == "unknown" then "  ⚠️  model=unknown — no commits or branches"
     else "  🎯 model: \(.detected.model) (confidence=\(.detected.confidence)) — \(.detected.sources // [] | join(", "))" end),
    "  branches: default=\(.detected.default_branch // "—"), develop=\(.detected.develop_branch // "—")"
' <<<"$git_flow"
echo

echo "Safety:"
jq -r '
    (if .safety_rules_present then
       if .safety_rules_valid == true then "  ✅ .codex/rules/sdlc-safety.rules present & verified via codex execpolicy check"
       elif .safety_rules_valid == false then "  ⚠️  .codex/rules/sdlc-safety.rules failed codex execpolicy check"
       else "  ✅ .codex/rules/sdlc-safety.rules present" end
     else "  ⚠️  .codex/rules/sdlc-safety.rules missing — run $sdlc:security-init" end),
    (if .hooks_disabled then "  ⚠️  [features] hooks = false in config.toml — SDLC hooks will NOT fire!"
     else "  ✅ hooks feature enabled (review & trust in /hooks)" end),
    "  sandbox_mode: \(.sandbox_mode) (recommended: workspace-write)",
    (if .check_script then "  ✅ .codex/sdlc-check.sh present" else "  ℹ️  no .codex/sdlc-check.sh — $sdlc:check-init writes one for CI and pre-push" end)
' <<<"$safety"
echo

echo "Heads-up:"
heads=0
if [ "$(jq -r '.in_sync' <<<"$agent_sync")" != true ]; then
    echo "  ⚠️  custom agents out of sync — run \$sdlc:sync-agents."; heads=$((heads + 1))
fi
if [ "$(jq -r '.safety_rules_present' <<<"$safety")" != true ]; then
    echo "  ⚠️  safety rules not initialized — run \$sdlc:security-init."; heads=$((heads + 1))
fi
if [ "$(jq -r '.hooks_disabled' <<<"$safety")" = true ]; then
    echo "  ❌ hooks are disabled in config.toml — set [features] hooks = true."; heads=$((heads + 1))
fi
if [ "$would_abort" = true ]; then
    echo "  ❌ blocking dependency missing — \$sdlc:start would abort."; heads=$((heads + 1))
fi
[ "$heads" -eq 0 ] && echo "  ✅ nothing blocking — \$sdlc:start can run."
exit 0
