#!/usr/bin/env bash
# Materializes / syncs SDLC plugin custom agents (plugins/*/agents/*.toml) into
# Codex's custom agents directory (${CODEX_HOME:-~/.codex}/agents/ by default, or
# <repo>/.codex/agents/ with --project).
#
# Why this script exists in Codex:
#   Codex discovers custom subagent TOML definitions from ~/.codex/agents/*.toml and
#   .codex/agents/*.toml rather than from inside plugin cache folders. Every plugin in
#   codex-sdlc ships its canonical agent definitions under agents/*.toml with a
#   `# sdlc:plugin = <plugin>` header. This script copies/updates those files safely
#   without ever overwriting user-authored custom agents.
#
# Usage:
#   sync-agents.sh [--plugins-root DIR] [--dev-root DIR] [--target DIR] [--project REPO]
#                  [--prune] [--dry-run] [--json]
set -uo pipefail

CODEX_HOME_DIR="${CODEX_HOME:-${HOME}/.codex}"
plugins_root="${CODEX_HOME_DIR}/plugins/cache"
dev_root=""
target_dir="${CODEX_HOME_DIR}/agents"
prune=false
dry_run=false
json_out=false

while [ $# -gt 0 ]; do
    case "$1" in
        --plugins-root) plugins_root="${2:-}"; shift 2 ;;
        --dev-root)     dev_root="${2:-}"; shift 2 ;;
        --target)       target_dir="${2:-}"; shift 2 ;;
        --project)      target_dir="${2:-.}/.codex/agents"; shift 2 ;;
        --prune)        prune=true; shift ;;
        --dry-run)      dry_run=true; shift ;;
        --json)         json_out=true; shift ;;
        -h|--help)      sed -n '2,18p' "$0"; exit 0 ;;
        *)              echo "usage: sync-agents.sh [--plugins-root DIR] [--dev-root DIR] [--target DIR] [--project REPO] [--prune] [--dry-run] [--json]" >&2; exit 2 ;;
    esac
done

scan_root="$plugins_root"
if [ -z "$(find "$plugins_root" -path '*/agents/*.toml' -type f 2>/dev/null | head -1)" ] && [ -n "$dev_root" ]; then
    scan_root="${dev_root%/plugins}/plugins"
    [ -d "$scan_root" ] || scan_root="$dev_root"
fi

# Collect newest version of each agent TOML carrying `# sdlc:plugin = `
declare -A src_by_file=()
while IFS= read -r f; do
    [ -n "$f" ] || continue
    # Skip orphaned plugin caches
    case "$f" in */.orphaned_at*) continue ;; esac
    plugin_dir="${f%/agents/*}"
    [ -e "${plugin_dir}/.orphaned_at" ] && continue
    head -n 5 "$f" | grep -q '^# sdlc:plugin = ' || continue
    base=$(basename "$f")
    # Input is version-sorted descending, so first seen wins
    if [ -z "${src_by_file[$base]+x}" ]; then
        src_by_file["$base"]="$f"
    fi
done < <(
    if [ -d "$scan_root" ]; then
        cands=$(find "$scan_root" -maxdepth 6 -path '*/agents/*.toml' -type f 2>/dev/null)
        if [ -n "$cands" ]; then
            if printf '%s\n' "$cands" | sort -Vr >/dev/null 2>&1; then
                printf '%s\n' "$cands" | sort -Vr
            else
                printf '%s\n' "$cands" | sort -r
            fi
        fi
    fi
)

created=()
updated=()
unchanged=()
skipped_user=()
pruned=()

[ "$dry_run" = false ] && mkdir -p "$target_dir"

for base in $(printf '%s\n' "${!src_by_file[@]}" | sort); do
    [ -n "$base" ] || continue
    src="${src_by_file[$base]}"
    dst="${target_dir}/${base}"
    if [ ! -f "$dst" ]; then
        [ "$dry_run" = false ] && cp "$src" "$dst"
        created+=("$base")
    elif ! head -n 5 "$dst" | grep -q '^# sdlc:plugin = '; then
        # User-authored custom agent with the same filename — never clobber!
        skipped_user+=("$base")
    elif cmp -s "$src" "$dst"; then
        unchanged+=("$base")
    else
        [ "$dry_run" = false ] && cp "$src" "$dst"
        updated+=("$base")
    fi
done

if [ "$prune" = true ] && [ -d "$target_dir" ]; then
    for dst in "$target_dir"/*.toml; do
        [ -f "$dst" ] || continue
        base=$(basename "$dst")
        head -n 5 "$dst" | grep -q '^# sdlc:plugin = ' || continue
        if [ -z "${src_by_file[$base]+x}" ]; then
            [ "$dry_run" = false ] && rm -f "$dst"
            pruned+=("$base")
        fi
    done
fi

to_json_array() {
    if [ $# -eq 0 ]; then
        echo '[]'
    else
        printf '%s\n' "$@" | jq -R . | jq -sc .
    fi
}

if [ "$json_out" = true ]; then
    command -v jq >/dev/null 2>&1 || { echo '{"error":"jq required"}'; exit 3; }
    jq -cn \
        --arg target "$target_dir" \
        --arg scan_root "$scan_root" \
        --argjson dry_run "$dry_run" \
        --argjson total "${#src_by_file[@]}" \
        --argjson created "$(to_json_array "${created[@]+"${created[@]}"}")" \
        --argjson updated "$(to_json_array "${updated[@]+"${updated[@]}"}")" \
        --argjson unchanged "$(to_json_array "${unchanged[@]+"${unchanged[@]}"}")" \
        --argjson skipped_user "$(to_json_array "${skipped_user[@]+"${skipped_user[@]}"}")" \
        --argjson pruned "$(to_json_array "${pruned[@]+"${pruned[@]}"}")" \
        '{target_dir:$target, scan_root:$scan_root, dry_run:$dry_run, total_available:$total,
          in_sync: (if $dry_run then (($created | length) == 0 and ($updated | length) == 0) else true end),
          created:$created, updated:$updated, unchanged:$unchanged,
          skipped_user:$skipped_user, pruned:$pruned}'
    exit 0
fi

[ "$dry_run" = true ] && echo "[DRY RUN] No files modified."
echo "✅ Codex SDLC custom agents sync complete (${target_dir})"
echo "   Available from installed plugins: ${#src_by_file[@]}"
echo "   Created:   ${#created[@]}"
echo "   Updated:   ${#updated[@]}"
echo "   Unchanged: ${#unchanged[@]}"
[ "${#pruned[@]}" -gt 0 ] && echo "   Pruned:    ${#pruned[@]}"
if [ "${#skipped_user[@]}" -gt 0 ]; then
    echo "   ⚠️  Skipped user-authored agents (not overwritten): ${skipped_user[*]}"
fi
echo
echo "Start a new Codex session so newly synced agents are loaded."
exit 0
