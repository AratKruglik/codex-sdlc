#!/usr/bin/env bash
set -uo pipefail
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/enforce-agent-model.sh"
export SDLC_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

check() {
    local name="$1" payload="$2" filter="$3" expected="$4" got
    got=$(printf '%s' "$payload" | bash "$HOOK" | jq -r "$filter")
    if [ "$got" = "$expected" ]; then
        PASS=$((PASS + 1)); printf '  ok   %s\n' "$name"
    else
        FAIL=$((FAIL + 1)); printf '  FAIL %s: got %s, want %s\n' "$name" "$got" "$expected"
    fi
}

check "role file remains authoritative when no override is sent" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"business_analyst"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "explicit mismatch is aligned to the registered role" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"security_analyst","model":"gpt-5.6-luna"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "matching explicit model is accepted" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"developer","model":"gpt-5.6-terra"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "dashed compatibility identifier resolves" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"laravel-architect","model":"gpt-5.6-luna"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-terra'

check "non-spawn tool passes" \
  '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "unknown role fails open" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"no_such_agent"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = "0" ]
