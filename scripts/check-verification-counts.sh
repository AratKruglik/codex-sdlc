#!/usr/bin/env bash
# Detects drift between README.md's stated verification-suite sizes and the
# actual counts in the scripts it describes. This is the automated check the
# "contract drift" proposal calls for, scoped to the concrete facts found
# duplicated during the August 2026 review: verify-port.sh's check count and
# each test script's case count.
# Run: bash scripts/check-verification-counts.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FAILURES=0

check() {
    local label="$1" expected="$2" actual="$3"
    if [ -z "$expected" ]; then
        printf '  FAIL %-45s could not find a stated count in README.md\n' "$label"
        FAILURES=$((FAILURES + 1))
    elif [ -z "$actual" ]; then
        printf '  FAIL %-45s could not compute the actual count\n' "$label"
        FAILURES=$((FAILURES + 1))
    elif [ "$expected" = "$actual" ]; then
        printf '  ok   %-45s %s\n' "$label" "$actual"
    else
        printf '  FAIL %-45s README says %s, actual is %s\n' "$label" "$expected" "$actual"
        FAILURES=$((FAILURES + 1))
    fi
}

readme_count() {
    grep -F "$1" README.md | grep -oE '[0-9]+' | head -1
}

# Only counts numeric top-level sections (section "N. ...") — the "3b" letter
# sub-check is intentionally not numbered here, matching how it's introduced
# in verify-port.sh's own header docblock as a lettered addendum to check 3.
actual_verify_port=$(grep -cE '^section "[0-9]+\.' scripts/verify-port.sh)
check "verify-port.sh structural checks" "$(readme_count 'bash scripts/verify-port.sh')" "$actual_verify_port"

actual_hook=$(bash hooks/test-enforce-agent-model.sh 2>&1 | grep -oE '^[0-9]+ passed,' | grep -oE '^[0-9]+')
check "test-enforce-agent-model.sh tests" "$(readme_count 'test-enforce-agent-model.sh')" "$actual_hook"

actual_gitflow=$(bash scripts/test-detect-git-flow.sh 2>&1 | grep -oE '=== [0-9]+ passed' | grep -oE '[0-9]+')
check "test-detect-git-flow.sh tests" "$(readme_count 'test-detect-git-flow.sh')" "$actual_gitflow"

actual_laravel=$(bash scripts/test-laravel-boost-launcher.sh 2>&1 | grep -oE '^[0-9]+ passed,' | grep -oE '^[0-9]+')
check "test-laravel-boost-launcher.sh tests" "$(readme_count 'test-laravel-boost-launcher.sh')" "$actual_laravel"

actual_typing=$(bash scripts/test-task-typing.sh 2>&1 | grep -oE 'Passed: [0-9]+' | grep -oE '[0-9]+')
check "test-task-typing.sh tests" "$(readme_count 'test-task-typing.sh')" "$actual_typing"

echo
if [ "$FAILURES" = "0" ]; then
    echo "All documented verification counts match reality."
    exit 0
fi
printf '%d count(s) out of sync with README.md — update the "Verifying a change" block.\n' "$FAILURES"
exit 1
