#!/usr/bin/env bash
# SessionStart hook for Codex: when a fresh .codex/.sdlc-run-active.json exists in cwd,
# inject a one-line resume reminder. Silent in every other session.
set -uo pipefail

# shellcheck source=_telemetry-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_telemetry-lib.sh"

payload=$(cat 2>/dev/null) || exit 0
[ -n "$payload" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
[ "$(json_get "$payload" "hook_event_name")" = "SessionStart" ] || exit 0

case "$(json_get "$payload" "source")" in
    startup|resume|compact) ;;
    *) exit 0 ;;
esac

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || exit 0

line=$(jq -r '
    select((.schema_version // 0) >= 2)
    | (.phase_status // {}) as $ps
    | ($ps | to_entries) as $entries
    | ([$entries[] | select(.value | test("^(completed|failed|skipped.*)$"))] | length) as $done
    | ($entries | length) as $total
    | ([$entries[] | select(.value | test("^(completed|failed|skipped.*)$") | not) | .key] | first // "post-checks") as $next
    | "Active SDLC run \"\(.task_slug // "unknown")\" on branch \(.git_flow.branch_name // "unknown") (\($done)/\($total) phases done; next: \($next)). Run `$sdlc:start --resume` to continue or `$sdlc:status` to inspect."' <<<"$state" 2>/dev/null) || exit 0

[ -n "$line" ] || exit 0
jq -cn --arg c "$line" '{hookSpecificOutput:{hookEventName:"SessionStart", additionalContext:$c}}'
exit 0
