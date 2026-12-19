#!/usr/bin/env bash
# One-command installer for codex-sdlc plugins and custom agents.
#
# Usage:
#   bash scripts/install.sh [stack-plugin ...]
#
# Examples:
#   bash scripts/install.sh                          # install core `sdlc` only
#   bash scripts/install.sh laravel-plugin inertia-react-plugin
#   bash scripts/install.sh nextjs-plugin            # automatically includes js-foundation + sdlc
#   bash scripts/install.sh --all                    # install all 35 plugins
#   bash scripts/install.sh --local laravel-plugin   # add local checkout as marketplace
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MARKETPLACE_SOURCE="AratKruglik/codex-sdlc"
MARKETPLACE_NAME="sdlc-marketplace"
use_local=false
install_all=false
plugins=()

for arg in "$@"; do
    case "$arg" in
        --local) use_local=true ;;
        --all)   install_all=true ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *)       plugins+=("$arg") ;;
    esac
done

command -v codex >/dev/null 2>&1 || {
    echo "❌ codex CLI not found in PATH. Install OpenAI Codex CLI first: https://developers.openai.com/codex" >&2
    exit 1
}

# Resolve foundation dependencies automatically for selected stack plugins
resolve_foundations() {
    case "$1" in
        nodejs-plugin|nestjs-plugin|nextjs-plugin|react-plugin|vue-plugin|angular-plugin|react-native-plugin|inertia-vue-plugin|inertia-react-plugin)
            echo "js-foundation" ;;
        laravel-plugin|symfony-plugin)
            echo "php-foundation" ;;
        aspnet-core-plugin)
            echo "csharp-foundation" ;;
        java-plugin|spring-boot-plugin|kotlin-plugin)
            echo "java-foundation" ;;
        python-plugin|django-plugin|fastapi-plugin|flask-plugin)
            echo "python-foundation" ;;
        dart-plugin|flutter-plugin)
            echo "dart-foundation" ;;
        swift-plugin|apple-plugin)
            echo "swift-foundation" ;;
        laravel-rust-plugin)
            echo "rust-foundation" ;;
        laravel-go-plugin)
            echo "go-foundation" ;;
    esac
}

if [ "$install_all" = true ]; then
    while IFS= read -r p; do
        [ -n "$p" ] && plugins+=("$p")
    done < <(jq -r '.plugins[].name' "${REPO_ROOT}/.agents/plugins/marketplace.json" 2>/dev/null || ls -1 "${REPO_ROOT}/plugins")
fi

# Always install sdlc core first, plus required foundation libs, deduplicated
queue=("sdlc")
for p in "${plugins[@]+"${plugins[@]}"}"; do
    fnd=$(resolve_foundations "$p")
    [ -n "$fnd" ] && queue+=("$fnd")
    queue+=("$p")
done

deduped=()
seen=" "
for p in "${queue[@]}"; do
    case "$seen" in *" ${p} "*) continue ;; esac
    seen="${seen}${p} "
    deduped+=("$p")
done

src="$MARKETPLACE_SOURCE"
[ "$use_local" = true ] && src="$REPO_ROOT"

echo "1/3 Adding Codex marketplace (${src})..."
codex plugin marketplace add "$src"

echo "2/3 Installing ${#deduped[@]} plugin(s): ${deduped[*]}"
for p in "${deduped[@]}"; do
    echo "    -> codex plugin add ${p}@${MARKETPLACE_NAME}"
    codex plugin add "${p}@${MARKETPLACE_NAME}"
done

echo "3/3 Syncing custom agents into ${CODEX_HOME:-$HOME/.codex}/agents/..."
bash "${REPO_ROOT}/plugins/sdlc/scripts/sync-agents.sh" --dev-root "$REPO_ROOT"

echo
echo "✅ codex-sdlc installed!"
echo
echo "Next steps:"
echo "  1. Start a new Codex session and run \`/hooks\` to review & trust SDLC plugin hooks."
echo "  2. In your project, run:"
echo "       \$sdlc:security-init   # Starlark safety rules (.codex/rules/sdlc-safety.rules)"
echo "       \$sdlc:check-init      # post-pipeline check script (.codex/sdlc-check.sh)"
echo "       \$sdlc:doctor          # verify stack, agents, safety, and git-flow"
echo "  3. Start your first pipeline:"
echo "       \$sdlc:start \"Add subscription billing with Stripe\""
