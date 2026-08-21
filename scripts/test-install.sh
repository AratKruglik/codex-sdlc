#!/usr/bin/env bash
# Isolated end-to-end test for scripts/install.sh. Never touches the operator's
# real $HOME/.codex or $HOME/.agents/skills — every case gets its own throwaway
# CODEX_HOME/SKILLS_ROOT under mktemp -d.
# Run: bash scripts/test-install.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL="$ROOT/scripts/install.sh"

pass_count=0
fail_count=0

assert() {
    local desc="$1" cond="$2"
    if eval "$cond"; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %s\n' "$desc"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %s\n' "$desc"
    fi
}

run_case() {
    local case_name="$1" install_mode="$2"
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-install-test.XXXXXX")
    local codex_home="$tmp/codex-home"
    local skills_root="$tmp/skills-root"

    echo "=== $case_name (INSTALL_MODE=$install_mode) ==="

    # First install.
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" INSTALL_MODE="$install_mode" \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    local status=$?
    assert "$case_name: install.sh exits 0" "[ '$status' = '0' ]"

    assert "$case_name: agent roles linked" \
        "[ -e '$codex_home/agents/business_analyst.toml' ]"

    if [ "$install_mode" = "copy" ]; then
        assert "$case_name: skill materialized as a real directory" \
            "[ -f '$skills_root/sdlc-start/SKILL.md' ] && [ ! -L '$skills_root/sdlc-start' ]"
    else
        assert "$case_name: skill symlinked" \
            "[ -L '$skills_root/sdlc-start' ]"
    fi
    assert "$case_name: discovery root readable" \
        "[ -r '$skills_root/sdlc-start/SKILL.md' ]"

    assert "$case_name: hooks.json has 3 codex-sdlc groups" \
        "[ \"\$(python3 -c \"import json; d=json.load(open('$codex_home/hooks.json')); print(sum(1 for v in d.get('hooks', {}).values() for g in v if g.get('_codex_sdlc')))\")\" = '3' ]"

    assert "$case_name: config.toml has exactly one managed block" \
        "[ \"\$(grep -cF '# >>> codex-sdlc managed block >>>' '$codex_home/config.toml')\" = '1' ]"

    assert "$case_name: sdlc-home pointer written" \
        "[ -s '$codex_home/sdlc-home' ]"

    local first_agent_count
    first_agent_count=$(find "$codex_home/agents" -name '*.toml' | wc -l | tr -d ' ')

    # Re-run: idempotency.
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" INSTALL_MODE="$install_mode" \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    status=$?
    assert "$case_name: second install.sh exits 0" "[ '$status' = '0' ]"

    local second_agent_count
    second_agent_count=$(find "$codex_home/agents" -name '*.toml' | wc -l | tr -d ' ')
    assert "$case_name: re-run does not duplicate agent roles" \
        "[ '$first_agent_count' = '$second_agent_count' ]"

    assert "$case_name: re-run does not duplicate managed block" \
        "[ \"\$(grep -cF '# >>> codex-sdlc managed block >>>' '$codex_home/config.toml')\" = '1' ]"

    assert "$case_name: re-run hooks.json still has exactly 3 codex-sdlc groups" \
        "[ \"\$(python3 -c \"import json; d=json.load(open('$codex_home/hooks.json')); print(sum(1 for v in d.get('hooks', {}).values() for g in v if g.get('_codex_sdlc')))\")\" = '3' ]"

    rm -rf "$tmp"
}

run_dry_run_case() {
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-install-test.XXXXXX")
    local codex_home="$tmp/codex-home"
    local skills_root="$tmp/skills-root"

    echo "=== dry run ==="
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" DRY_RUN=1 \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    local status=$?
    assert "dry-run: install.sh exits 0" "[ '$status' = '0' ]"
    assert "dry-run: does not create CODEX_HOME" "[ ! -e '$codex_home' ]"
    assert "dry-run: does not create SKILLS_ROOT" "[ ! -e '$skills_root' ]"

    rm -rf "$tmp"
}

run_case "first install" "link"
run_case "first install" "copy"
run_dry_run_case

echo
printf '%d passed, %d failed\n' "$pass_count" "$fail_count"
[ "$fail_count" = "0" ]
