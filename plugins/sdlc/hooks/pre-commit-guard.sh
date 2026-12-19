#!/usr/bin/env bash
# PreToolUse(Bash) hook: guard `git commit` and `.env` secret reads during an SDLC pipeline run.
#
# Contract:
#   - Active ONLY while a fresh `.codex/.sdlc-run-active.json` exists. Outside a run it
#     allows everything silently.
#   - Denies:
#       1. Reading `.env` / `.env.local` / `.env.production` / `.env.development` / `.env.staging`
#          via shell commands (second defense layer alongside `.codex/rules/sdlc-safety.rules`).
#          `.env.example` stays readable.
#       2. `git commit --no-verify` / `git commit -n`.
#       3. Staged secrets (API keys, AWS key IDs, private keys, hardcoded credential literals),
#          naming `file:line`.
#   - Warns (never denies) on debug leftovers outside test paths.
#   - Fails open on any error.
set -uo pipefail

# shellcheck source=_telemetry-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_telemetry-lib.sh"

allow() { exit 0; }

deny() {
    local reason="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg r "$reason" \
            '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
    else
        python3 -c 'import json,sys; print(json.dumps({"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":sys.argv[1]}},separators=(",",":")))' "$reason" 2>/dev/null || exit 0
    fi
    exit 0
}

warn() {
    local msg="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg m "$msg" '{systemMessage:$m}'
    fi
    exit 0
}

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow

[ "$(json_get "$payload" "hook_event_name")" = "PreToolUse" ] || allow
[ "$(json_get "$payload" "tool_name")" = "Bash" ] || allow

command=$(json_get "$payload" "tool_input.command")
[ -n "$command" ] || allow

root=$(resolve_project_root "$payload")
fresh_state_json "$root" >/dev/null || allow

# ── 1. Guard direct .env secret file reads (allow .env.example / .env.sample) ─
if printf '%s' "$command" | grep -Eq '(^|[[:space:];|&])(cat|head|tail|less|more|bat|sed|awk|grep|rg|python|python3|node|ruby|php|base64|xxd|od|nl)[[:space:]]+[^;|&]*(\.env(\.(local|production|development|staging)|\.[A-Za-z0-9_-]+\.local)?)([[:space:];|&"'"'"']|$)'; then
    if ! printf '%s' "$command" | grep -Eq '\.env\.(example|sample|template)'; then
        deny "Reading secret .env files is blocked during an SDLC pipeline run. Inspect .env.example instead to learn required configuration keys."
    fi
fi

# ── 2. Guard git commit ─────────────────────────────────────────────────────
case "$command" in
    *"git commit"*) ;;
    *) allow ;;
esac

case "$command" in
    *--no-verify*|*" -n "*)
        deny "This run is an SDLC pipeline run, and \`git commit --no-verify\` skips the project's own pre-commit hooks. Commit without it."
        ;;
esac

command -v git >/dev/null 2>&1 || allow
staged=$(cd "$root" 2>/dev/null && git diff --cached -U0 2>/dev/null) || allow
[ -n "$staged" ] || allow

added=$(printf '%s\n' "$staged" | grep -E '^(\+\+\+ |\+)' || true)
[ -n "$added" ] || allow

locate() {
    local pattern="$1"
    printf '%s\n' "$staged" | awk -v pat="$pattern" '
        /^\+\+\+ / { file = substr($0, 7); next }
        /^@@ / { split($3, a, ","); line = a[1] + 0; if (line < 0) line = -line; next }
        /^\+/ {
            body = substr($0, 2)
            if (body ~ pat) { print file ":" line; found = 1; exit }
            line++
            next
        }
        END { if (!found) exit 1 }
    ' 2>/dev/null
}

for rule in \
    'sk-[A-Za-z0-9_-]{20,}|an OpenAI/Anthropic-style API key' \
    'AKIA[0-9A-Z]{16}|an AWS access key id' \
    '-----BEGIN [A-Z ]*PRIVATE KEY|a private key block' \
    '(password|secret|token|api_?key)[[:space:]]*[:=][[:space:]]*.[^"'"'"']{8,}|a hardcoded credential literal'
do
    pattern="${rule%%|*}"
    label="${rule#*|}"
    if hit=$(locate "$pattern"); then
        deny "Staged change at ${hit} looks like ${label}. Commit blocked: unstage it, move the value to an environment variable or secret store, and rotate it if real. For test fixtures use an unmistakably fake placeholder (e.g. \`sk-EXAMPLE-not-a-real-key\`)."
    fi
done

if debug_hit=$(printf '%s\n' "$staged" | awk '
    /^\+\+\+ / { file = substr($0, 7); next }
    /^\+/ {
        if (file ~ /(test|spec|__tests__|fixtures)/) next
        body = substr($0, 2)
        if (body ~ /console\.log\(|dd\(|var_dump\(|debugger[[:space:]]*;?$|binding\.pry/) { print file; found = 1; exit }
    }
    END { if (!found) exit 1 }
' 2>/dev/null); then
    warn "Heads up: ${debug_hit} stages a debug statement (console.log / dd( / var_dump( / debugger). Not blocking — review before pushing."
fi

allow
