#!/usr/bin/env bash
# Precompute the content-addressed stack decision. Silent and fail-open.
set -uo pipefail
payload=$(cat 2>/dev/null || true)
command -v python3 >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0
source_kind=$(printf '%s' "$payload" | jq -r '.source // empty' 2>/dev/null)
case "$source_kind" in compact|fork) exit 0 ;; esac
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)
[ -n "$cwd" ] && [ -d "$cwd" ] || exit 0
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cache="${PLUGIN_DATA:-${CODEX_HOME:-$HOME/.codex}/codex-sdlc-data}/stack-cache"
python3 "$root/scripts/detect-stack.py" --repo "$cwd" --profiles-root "$root/stacks" \
  --providers "$root/references/providers.json" --write-cache --cache-dir "$cache" \
  >/dev/null 2>&1 || true
exit 0
