#!/usr/bin/env bash
# Behaviour tests for enforce-agent-model.sh. Run from the repo root.
set -uo pipefail
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/enforce-agent-model.sh"
SDLC_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SDLC_HOME
PASS=0; FAIL=0
check() { # $1 name, $2 payload, $3 jq filter, $4 expected
    local got
    got=$(printf '%s' "$2" | bash "$HOOK" | jq -r "$3")
    if [ "$got" = "$4" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"
    else FAIL=$((FAIL+1)); printf '  FAIL %s: got %s, want %s\n' "$1" "$got" "$4"; fi
}

check "pins declared model for business_analyst" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"business_analyst"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "pins terra for the implementation role" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-terra'

check "pins sol for the plan role" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer_plan"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "overrides a weaker explicit model" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"security_analyst","model":"gpt-5.6-luna"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "accepts dashed agent identifiers" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"laravel-architect"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-terra'

check "passes non-spawn tools through untouched" \
  '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "ignores non-PreToolUse events" \
  '{"hook_event_name":"PostToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "unknown agent fails open" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"no_such_agent"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = "0" ]
