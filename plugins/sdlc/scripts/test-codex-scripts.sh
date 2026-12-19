#!/usr/bin/env bash
# Native Codex scripts & contract test suite for plugins/sdlc/scripts/*.sh.
# Run: bash plugins/sdlc/scripts/test-codex-scripts.sh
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
mkdir -p "${CODEX_HOME}/agents"

# ── 1. sync-agents.sh ───────────────────────────────────────────────────────
printf 'name = "custom-user"\ndescription = "user owned"\n' > "${CODEX_HOME}/agents/custom-user.toml"
sync_out=$(bash "${SCRIPT_DIR}/sync-agents.sh" --dev-root "${REPO_ROOT}" --target "${CODEX_HOME}/agents" --json)
if printf '%s' "$sync_out" | jq -e '.in_sync == true and .total_available == 37 and (.created | length) == 37' >/dev/null 2>&1 \
    && [ -f "${CODEX_HOME}/agents/custom-user.toml" ]; then
    pass "sync-agents: syncs all 37 TOML agents & preserves user-owned agents"
else
    fail "sync-agents: initial sync" "$sync_out"
fi

sync_again=$(bash "${SCRIPT_DIR}/sync-agents.sh" --dev-root "${REPO_ROOT}" --target "${CODEX_HOME}/agents" --json)
if printf '%s' "$sync_again" | jq -e '.in_sync == true and (.created | length) == 0 and (.updated | length) == 0' >/dev/null 2>&1; then
    pass "sync-agents: idempotent on re-run"
else
    fail "sync-agents: idempotency" "$sync_again"
fi

# ── 2. Stack detection across representative repos ──────────────────────────
make_repo() {
    local name="$1"
    mkdir -p "${TMP}/${name}"
    (cd "${TMP}/${name}" && git init -b main >/dev/null 2>&1)
}

make_repo repo-laravel
cat > "${TMP}/repo-laravel/composer.json" <<'EOF'
{"require":{"php":"^8.3","laravel/framework":"^12.0"}}
EOF
touch "${TMP}/repo-laravel/artisan"

out=$(bash "${SCRIPT_DIR}/detect-stack.sh" --repo "${TMP}/repo-laravel" --plugins-root "${REPO_ROOT}/plugins")
if printf '%s' "$out" | jq -e '.primary_profile.stack == "laravel"' >/dev/null 2>&1; then
    pass "detect-stack: detects laravel"
else
    fail "detect-stack: laravel" "$out"
fi

make_repo repo-inertia
cat > "${TMP}/repo-inertia/composer.json" <<'EOF'
{"require":{"php":"^8.3","laravel/framework":"^12.0","inertiajs/inertia-laravel":"^2.0"}}
EOF
cat > "${TMP}/repo-inertia/package.json" <<'EOF'
{"dependencies":{"react":"^19.0.0","@inertiajs/react":"^2.0.0"}}
EOF
touch "${TMP}/repo-inertia/artisan"

out=$(bash "${SCRIPT_DIR}/detect-stack.sh" --repo "${TMP}/repo-inertia" --plugins-root "${REPO_ROOT}/plugins")
if printf '%s' "$out" | jq -e '.primary_profile.stack == "inertia-react"' >/dev/null 2>&1; then
    pass "detect-stack: detects inertia-react over laravel"
else
    fail "detect-stack: inertia-react" "$out"
fi

make_repo repo-fastapi
cat > "${TMP}/repo-fastapi/pyproject.toml" <<'EOF'
[project]
name = "api"
dependencies = ["fastapi>=0.115", "uvicorn>=0.32"]
EOF
out=$(bash "${SCRIPT_DIR}/detect-stack.sh" --repo "${TMP}/repo-fastapi" --plugins-root "${REPO_ROOT}/plugins")
if printf '%s' "$out" | jq -e '.primary_profile.stack == "fastapi"' >/dev/null 2>&1; then
    pass "detect-stack: detects fastapi"
else
    fail "detect-stack: fastapi" "$out"
fi

make_repo repo-vanilla
out=$(bash "${SCRIPT_DIR}/detect-stack.sh" --repo "${TMP}/repo-vanilla" --plugins-root "${REPO_ROOT}/plugins")
if printf '%s' "$out" | jq -e '.primary_profile.stack == "vanilla"' >/dev/null 2>&1; then
    pass "detect-stack: falls back to vanilla"
else
    fail "detect-stack: vanilla" "$out"
fi

# ── 3. security-init.sh & Starlark execpolicy ───────────────────────────────
bash "${SCRIPT_DIR}/security-init.sh" --repo "${TMP}/repo-laravel" --dev-root "${REPO_ROOT}" >/dev/null
if [ -f "${TMP}/repo-laravel/.codex/rules/sdlc-safety.rules" ] \
    && [ -f "${TMP}/repo-laravel/.codex/security-patterns.yaml" ] \
    && [ -f "${TMP}/repo-laravel/.codex/codex-security-guidance.md" ]; then
    pass "security-init: materializes Starlark rules, YAML patterns, and guidance"
else
    fail "security-init: missing files" "$(ls -la "${TMP}/repo-laravel/.codex" 2>&1)"
fi

if command -v codex >/dev/null 2>&1; then
    if codex execpolicy check --rules "${TMP}/repo-laravel/.codex/rules/sdlc-safety.rules" -- git push --force origin main | jq -e '.decision == "forbidden"' >/dev/null 2>&1; then
        pass "security-init: codex execpolicy check verifies forbidden rule"
    else
        fail "security-init: codex execpolicy check" "expected forbidden"
    fi
fi

# ── 4. check-init.sh ────────────────────────────────────────────────────────
bash "${SCRIPT_DIR}/check-init.sh" --repo "${TMP}/repo-laravel" --plugins-root "${REPO_ROOT}/plugins" >/dev/null
if [ -x "${TMP}/repo-laravel/.codex/sdlc-check.sh" ] && grep -q 'artisan' "${TMP}/repo-laravel/.codex/sdlc-check.sh"; then
    pass "check-init: writes executable .codex/sdlc-check.sh with Laravel checks"
else
    fail "check-init" "missing or incomplete .codex/sdlc-check.sh"
fi

# ── 5. doctor.sh (JSON + human output) ──────────────────────────────────────
doc_json=$(bash "${SCRIPT_DIR}/doctor.sh" --repo "${TMP}/repo-laravel" --plugins-root "${REPO_ROOT}/plugins" --json)
if printf '%s' "$doc_json" | jq -e '.stack.active_profile == "laravel" and .agent_sync.in_sync == true and .safety.safety_rules_present == true' >/dev/null 2>&1; then
    pass "doctor.sh --json: reports stack, agent_sync, and safety cleanly"
else
    fail "doctor.sh --json" "$doc_json"
fi

if bash "${SCRIPT_DIR}/doctor.sh" --repo "${TMP}/repo-laravel" --plugins-root "${REPO_ROOT}/plugins" >/dev/null; then
    pass "doctor.sh human output: exits 0 cleanly"
else
    fail "doctor.sh human output" "non-zero exit"
fi

# ── 6. Contract checks for discover / plan / audit ──────────────────────────
python3 - "${PLUGIN_ROOT}" <<'PY' && pass "contracts: product-researcher & security-analyst TOML + openai.yaml + SKILL.md" || fail "contracts" "mismatch"
import pathlib, sys, tomllib

root = pathlib.Path(sys.argv[1])

pr = tomllib.loads((root / "agents/product-researcher.toml").read_text())
assert pr["model"] == "gpt-6.3-astra", pr
assert pr["model_reasoning_effort"] == "high", pr
assert pr["features"]["shell_tool"] is False, pr

sa = tomllib.loads((root / "agents/security-analyst.toml").read_text())
assert sa["model"] == "gpt-6.3-astra", sa
assert sa["model_reasoning_effort"] == "xhigh", sa
assert sa["features"]["shell_tool"] is False, sa

for skill in ("discover", "plan", "audit"):
    oa = (root / "skills" / skill / "agents/openai.yaml").read_text()
    assert "allow_implicit_invocation: false" in oa, skill
    md = (root / "skills" / skill / "SKILL.md").read_text()
    assert "disable-model-invocation" not in md, skill
    assert "gpt-6.3-astra" in md or "pipeline-orchestrator/SKILL.md" in md, skill
PY

echo ""
echo "Codex script tests: ${pass_count} passed, ${fail_count} failed"
[ "$fail_count" -eq 0 ]
