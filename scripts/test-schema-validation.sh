#!/usr/bin/env bash
# Exercises scripts/validate-schema.py: negative fixtures must fail, real repo
# files must pass. Run: bash scripts/test-schema-validation.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

pass_count=0
fail_count=0

assert_invalid() {
    local kind="$1" file="$2"
    out=$(python3 scripts/validate-schema.py "$kind" "$file" 2>&1)
    status=$?
    if [ "$status" = "1" ]; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %-45s rejected as expected\n' "$file"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %-45s expected exit 1, got %s\n%s\n' "$file" "$status" "$out"
    fi
}

assert_valid() {
    local kind="$1" file="$2"
    out=$(python3 scripts/validate-schema.py "$kind" "$file" 2>&1)
    status=$?
    if [ "$status" = "0" ]; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %-45s accepted as expected\n' "$file"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %-45s expected exit 0, got %s\n%s\n' "$file" "$status" "$out"
    fi
}

echo "=== negative workflow fixtures ==="
for f in scripts/test-fixtures/workflows/*.yaml; do
    assert_invalid workflow "$f"
done

echo "=== negative stack fixtures ==="
for f in scripts/test-fixtures/stacks/*.md; do
    assert_invalid stack "$f"
done

echo "=== positive controls (real repo files) ==="
assert_valid workflow workflows/default.yaml
assert_valid stack stacks/python.md
assert_valid stack stacks/laravel.md

echo
printf '%d passed, %d failed\n' "$pass_count" "$fail_count"
[ "$fail_count" = "0" ]
