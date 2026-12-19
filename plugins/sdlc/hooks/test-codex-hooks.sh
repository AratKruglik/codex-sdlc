#!/usr/bin/env bash
# Native Codex hook test suite for plugins/sdlc/hooks/*.sh.
# Run: bash plugins/sdlc/hooks/test-codex-hooks.sh
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${PLUGIN_ROOT}/../.." && pwd)"

pass_count=0
fail_count=0

pass() { pass_count=$((pass_count + 1)); printf 'PASS  %s\n' "$1"; }
fail() { fail_count=$((fail_count + 1)); printf 'FAIL  %s — %s\n' "$1" "$2"; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export CODEX_HOME="${TMP}/codex-home"
export PLUGIN_ROOT
mkdir -p "${CODEX_HOME}/agents" "${TMP}/repo/.codex" "${TMP}/repo/docs/plans/billing"

# Sync core + laravel agents into isolated CODEX_HOME
bash "${PLUGIN_ROOT}/scripts/sync-agents.sh" --dev-root "${REPO_ROOT}" --target "${CODEX_HOME}/agents" >/dev/null

# Synthetic git repo
(
    cd "${TMP}/repo" || exit 1
    git init -b main >/dev/null 2>&1
    cat > composer.json <<'EOF'
{"require":{"php":"^8.3","laravel/framework":"^12.0"}}
EOF
    touch artisan
)

now=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
write_state() {
    local task_type="${1:-feature}"
    cat > "${TMP}/repo/.codex/.sdlc-run-active.json" <<EOF
{
  "schema_version": 2,
  "task_slug": "billing",
  "stack": "laravel",
  "workflow": "full-feature",
  "started_at": "${now}",
  "updated_at": "${now}",
  "git_flow": {"task_type": "${task_type}", "branch_name": "feat/billing"},
  "roster": ["laravel-plugin:laravel-architect", "sdlc:business-analyst", "sdlc:qa-engineer", "sdlc:security-analyst", "sdlc:document-writer"],
  "phase_agents": {"dev": "laravel-plugin:laravel-architect"},
  "phase_status": {"business_analysis": "completed", "development": "pending"}
}
EOF
}
write_state feature

# ── 1. enforce-agent-model.sh ───────────────────────────────────────────────
out=$(jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"Agent",cwd:$cwd,tool_input:{subagent_type:"laravel-plugin:laravel-architect",prompt:"[pass:plan]\nDesign billing"}}' \
    | bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.updatedInput.model == "gpt-6.3-astra" and .hookSpecificOutput.updatedInput.reasoning_effort == "high" and .hookSpecificOutput.updatedInput.fork_turns == "none"' >/dev/null 2>&1; then
    pass "enforce-agent-model: plan pass -> gpt-6.3-astra / high / fork_turns=none"
else
    fail "enforce-agent-model: plan pass" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"Agent",cwd:$cwd,tool_input:{subagent_type:"laravel-plugin:laravel-architect",prompt:"[pass:implement]\nImplement billing"}}' \
    | bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.updatedInput.model == "gpt-6.2-sol" and .hookSpecificOutput.updatedInput.reasoning_effort == "medium" and .hookSpecificOutput.updatedInput.fork_turns == "none"' >/dev/null 2>&1; then
    pass "enforce-agent-model: implement pass -> gpt-6.2-sol / medium / fork_turns=none"
else
    fail "enforce-agent-model: implement pass" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"spawn_agent",cwd:$cwd,tool_input:{agent_type:"security-analyst",message:"Review diff"}}' \
    | bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.updatedInput.model == "gpt-6.3-astra" and .hookSpecificOutput.updatedInput.reasoning_effort == "xhigh" and .hookSpecificOutput.updatedInput.fork_turns == "none"' >/dev/null 2>&1; then
    pass "enforce-agent-model: security-analyst -> gpt-6.3-astra / xhigh"
else
    fail "enforce-agent-model: security-analyst" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"spawn_agent",cwd:$cwd,tool_input:{agent_type:"document-writer",message:"Write PR"}}' \
    | bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.updatedInput.model == "gpt-6-luna" and .hookSpecificOutput.updatedInput.reasoning_effort == "low"' >/dev/null 2>&1; then
    pass "enforce-agent-model: document-writer -> gpt-6-luna / low"
else
    fail "enforce-agent-model: document-writer" "$out"
fi

out=$(SDLC_MODEL_FAST="gpt-5.4-mini" jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"spawn_agent",cwd:$cwd,tool_input:{agent_type:"document-writer",message:"Write PR"}}' \
    | SDLC_MODEL_FAST="gpt-5.4-mini" bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.updatedInput.model == "gpt-5.4-mini"' >/dev/null 2>&1; then
    pass "enforce-agent-model: SDLC_MODEL_FAST override respected"
else
    fail "enforce-agent-model: SDLC_MODEL_FAST override" "$out"
fi

mkdir -p "${TMP}/repo/.codex/agents"
printf 'name = "rogue"\ndescription = "unmanaged"\n' > "${TMP}/repo/.codex/agents/rogue.toml"
out=$(jq -n --arg cwd "${TMP}/repo" \
    '{tool_name:"spawn_agent",cwd:$cwd,tool_input:{agent_type:"rogue",message:"Do stuff"}}' \
    | bash "${SCRIPT_DIR}/enforce-agent-model.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; then
    pass "enforce-agent-model: off-roster local agent denied during active run"
else
    fail "enforce-agent-model: off-roster local agent" "$out"
fi

# ── 2. extract-edited-files.sh ──────────────────────────────────────────────
patch_json=$(jq -n '{tool_name:"apply_patch",tool_input:{command:"*** Begin Patch\n*** Update File: app/A.php\n*** Add File: app/B.php\n*** Delete File: app/C.php\n*** Move to: app/D.php\n*** End Patch"}}')
files=$(printf '%s' "$patch_json" | bash "${SCRIPT_DIR}/extract-edited-files.sh")
if [ "$(printf '%s\n' "$files" | wc -l | tr -d ' ')" -eq 4 ] && printf '%s\n' "$files" | grep -qx 'app/D.php'; then
    pass "extract-edited-files: extracts all 4 paths from multi-file apply_patch"
else
    fail "extract-edited-files: multi-file apply_patch" "$files"
fi

# ── 3. config-protection.sh ─────────────────────────────────────────────────
out=$(jq -n --arg cwd "${TMP}/repo" \
    '{hook_event_name:"PreToolUse",tool_name:"apply_patch",cwd:$cwd,tool_input:{command:"*** Begin Patch\n*** Update File: .codex/config.toml\n@@\n-hooks = true\n+hooks = false\n*** End Patch"}}' \
    | bash "${SCRIPT_DIR}/config-protection.sh" '.codex/config.toml' '.codex/rules/*')
if printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; then
    pass "config-protection: blocks apply_patch on .codex/config.toml during feature run"
else
    fail "config-protection: feature block" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" \
    '{hook_event_name:"PreToolUse",tool_name:"apply_patch",cwd:$cwd,tool_input:{command:"*** Begin Patch\n*** Update File: app/Order.php\n@@\n*** End Patch"}}' \
    | bash "${SCRIPT_DIR}/config-protection.sh" '.codex/config.toml' '.codex/rules/*')
if [ -z "$out" ]; then
    pass "config-protection: allows normal source file apply_patch"
else
    fail "config-protection: normal file" "$out"
fi

write_state chore
out=$(jq -n --arg cwd "${TMP}/repo" \
    '{hook_event_name:"PreToolUse",tool_name:"apply_patch",cwd:$cwd,tool_input:{command:"*** Begin Patch\n*** Update File: .codex/config.toml\n*** End Patch"}}' \
    | bash "${SCRIPT_DIR}/config-protection.sh" '.codex/config.toml')
if [ -z "$out" ]; then
    pass "config-protection: stands down during chore run"
else
    fail "config-protection: chore stand-down" "$out"
fi
write_state feature

# ── 4. pre-commit-guard.sh ──────────────────────────────────────────────────
out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$cwd,tool_input:{command:"cat .env"}}' \
    | bash "${SCRIPT_DIR}/pre-commit-guard.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; then
    pass "pre-commit-guard: blocks reading .env"
else
    fail "pre-commit-guard: .env block" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$cwd,tool_input:{command:"cat .env.example"}}' \
    | bash "${SCRIPT_DIR}/pre-commit-guard.sh")
if [ -z "$out" ]; then
    pass "pre-commit-guard: allows reading .env.example"
else
    fail "pre-commit-guard: .env.example allow" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$cwd,tool_input:{command:"git commit --no-verify -m x"}}' \
    | bash "${SCRIPT_DIR}/pre-commit-guard.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; then
    pass "pre-commit-guard: blocks git commit --no-verify during active run"
else
    fail "pre-commit-guard: --no-verify block" "$out"
fi

# ── 5. PostModelRequest full-pipeline telemetry ─────────────────────────────
rm -f "${TMP}/repo/docs/plans/billing/_usage.jsonl"
jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PostModelRequest",session_id:"s1",cwd:$cwd,model:"gpt-6.3-astra",token_usage:{input_tokens:5000,cached_input_tokens:2000,output_tokens:600}}' \
    | bash "${SCRIPT_DIR}/model-usage.sh"
jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PreToolUse",session_id:"s1",cwd:$cwd,tool_use_id:"t1",tool_name:"Agent",tool_input:{subagent_type:"laravel-plugin:laravel-architect",model:"gpt-6.2-sol",reasoning_effort:"medium",description:"Phase 3/6: dev [pass:implement]"}}' \
    | bash "${SCRIPT_DIR}/dispatch-log.sh"
jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"SubagentStart",session_id:"s1",cwd:$cwd,agent_id:"a1",agent_type:"laravel-plugin:laravel-architect"}' \
    | bash "${SCRIPT_DIR}/dispatch-log.sh"
jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"PostModelRequest",session_id:"s1",cwd:$cwd,agent_id:"a1",agent_type:"laravel-plugin:laravel-architect",model:"gpt-6.2-sol",token_usage:{input_tokens:12000,cached_input_tokens:8000,output_tokens:2500}}' \
    | bash "${SCRIPT_DIR}/model-usage.sh"
jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"SubagentStop",session_id:"s1",cwd:$cwd,agent_id:"a1",agent_type:"laravel-plugin:laravel-architect"}' \
    | bash "${SCRIPT_DIR}/subagent-usage.sh"

report=$(bash "${PLUGIN_ROOT}/scripts/usage-report.sh" billing --project-root "${TMP}/repo")
if printf '%s' "$report" | jq -e '.cost_scope == "full_pipeline_including_orchestrator" and .total_cost_usd == 0.0338 and .orchestrator_cost_usd == 0.0488 and .total_cost_usd_including_orchestrator == 0.0826 and .total_credits == 2.065' >/dev/null 2>&1; then
    pass "PostModelRequest telemetry: exact orchestrator + subagent USD & credits"
else
    fail "PostModelRequest telemetry" "$report"
fi

# ── 6. user-prompt-run-plan.sh ──────────────────────────────────────────────
out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"UserPromptSubmit",prompt:"$sdlc:start Add Stripe billing",cwd:$cwd}' \
    | bash "${SCRIPT_DIR}/user-prompt-run-plan.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.additionalContext | contains("=== SDLC RUN PLAN")' >/dev/null 2>&1; then
    pass "user-prompt-run-plan: precomputes plan on \$sdlc:start"
else
    fail "user-prompt-run-plan: \$sdlc:start" "$out"
fi

out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"UserPromptSubmit",prompt:"just a regular question",cwd:$cwd}' \
    | bash "${SCRIPT_DIR}/user-prompt-run-plan.sh")
if [ -z "$out" ]; then
    pass "user-prompt-run-plan: silent on normal prompt"
else
    fail "user-prompt-run-plan: normal prompt" "$out"
fi

# ── 7. session-start-run-context.sh ─────────────────────────────────────────
out=$(jq -n --arg cwd "${TMP}/repo" '{hook_event_name:"SessionStart",source:"startup",cwd:$cwd}' \
    | bash "${SCRIPT_DIR}/session-start-run-context.sh")
if printf '%s' "$out" | jq -e '.hookSpecificOutput.additionalContext | contains("$sdlc:start --resume")' >/dev/null 2>&1; then
    pass "session-start-run-context: surfaces \$sdlc:start --resume for active run"
else
    fail "session-start-run-context" "$out"
fi

echo ""
echo "Codex hook tests: ${pass_count} passed, ${fail_count} failed"
[ "$fail_count" -eq 0 ]
