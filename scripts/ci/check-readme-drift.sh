#!/usr/bin/env bash
# Keeps README.md's agent model/effort table in sync with plugins/*/agents/*.toml.
set -uo pipefail

# shellcheck source=scripts/ci/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

README="$REPO_ROOT/README.md"
TABLE_HEADER='| Agent | Plugin | model | model_plan | effort | effort_plan | Rationale |'

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-readme-drift.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

awk -v header="$TABLE_HEADER" '
    index($0, header) == 1 { inside = 1; next }
    inside && /^\|[[:space:]]*-/ { next }
    inside && /^\|/ { print; next }
    inside { exit }
' "$README" > "$WORK/rows.txt"

if [ ! -s "$WORK/rows.txt" ]; then
    report fail "README.md: agent table not found (expected header: $TABLE_HEADER)"
    summary "check-readme-drift"
    exit $?
fi

toml_meta() {
    local file="$1" key="$2" value
    value=$(awk -v k="^# sdlc:${key}[[:space:]]*=" '$0 ~ k { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/["\x27 \r]/, ""); print; exit }' "$file")
    [ -n "$value" ] && printf '%s' "$value" || printf '—'
}

plugin_dir() {
    local col="$1"
    for candidate in "$col" "$col-plugin" "$col-foundation"; do
        [ -d "$REPO_ROOT/plugins/$candidate" ] && { printf '%s' "$candidate"; return; }
    done
    printf '%s' "$col"
}

: > "$WORK/documented.txt"

while IFS='|' read -r _ agent_cell plugin_cell model_cell plan_cell effort_cell effort_plan_cell _; do
    agent=$(printf '%s' "$agent_cell" | tr -d '` ')
    plugin=$(printf '%s' "$plugin_cell" | tr -d ' ')
    [ -n "$agent" ] || continue

    dir=$(plugin_dir "$plugin")
    file="$REPO_ROOT/plugins/$dir/agents/$agent.toml"
    printf '%s\n' "$agent" >> "$WORK/documented.txt"

    if [ ! -f "$file" ]; then
        report fail "README row \`$agent\` ($plugin): no such agent at plugins/$dir/agents/$agent.toml"
        continue
    fi

    drift=""
    for pair in "model:$model_cell" "model_plan:$plan_cell" "effort:$effort_cell" "effort_plan:$effort_plan_cell"; do
        key="${pair%%:*}"
        documented=$(printf '%s' "${pair#*:}" | tr -d '` ')
        actual=$(toml_meta "$file" "$key")
        [ "$documented" = "$actual" ] || drift="$drift $key(README=$documented, toml=$actual)"
    done

    if [ -n "$drift" ]; then
        report fail "README row \`$agent\` drifted from .toml:$drift"
    else
        report ok "\`$agent\` ($plugin): model/model_plan/effort/effort_plan match .toml"
    fi
done < "$WORK/rows.txt"

sort -u "$WORK/documented.txt" -o "$WORK/documented.txt"
find "$REPO_ROOT/plugins" -path '*/agents/*.toml' -exec basename {} .toml \; | sort -u > "$WORK/on-disk.txt"

undocumented=$(comm -13 "$WORK/documented.txt" "$WORK/on-disk.txt")
if [ -n "$undocumented" ]; then
    report fail "agents missing from the README table: $(printf '%s' "$undocumented" | tr '\n' ' ')"
else
    report ok "every agents/*.toml on disk has a README row"
fi

summary "check-readme-drift"
