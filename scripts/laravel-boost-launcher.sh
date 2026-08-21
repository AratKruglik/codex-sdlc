#!/usr/bin/env bash
# Resolve how to run `artisan boost:mcp` in THIS project, then exec it.
#
# Codex MCP config is static TOML — no conditionals, no fallbacks — but "how do I
# run artisan here" is a property of the project, not of the machine. A Laravel
# project may use Sail, plain docker compose, Herd, or a system PHP, and the app
# root inside a container is not always /var/www. Hardcoding any one of those
# breaks every other setup, so the config points at this script instead.
#
# stdio MCP is just stdin/stdout, so exec'ing the real server from here is
# transparent to Codex.
#
# Usage:
#   laravel-boost-launcher.sh            exec the server (what the MCP config does)
#   laravel-boost-launcher.sh --print    print the resolved command and exit
#   laravel-boost-launcher.sh --explain  print the command plus how it was decided
#
# Override, highest priority first:
#   1. mcp.laravel_boost.command in <project>/.codex/sdlc.local.yaml
#   2. $SDLC_ARTISAN_RUNNER  (e.g. "ddev exec php")
set -uo pipefail

MODE="${1:-exec}"
PROJECT_ROOT="${PWD}"
REASON=""
CMD=()

note() { REASON="$1"; }

have() { command -v "$1" >/dev/null 2>&1; }

# ── 1. explicit project override ────────────────────────────────────────────
# Minimal targeted parse — we want one scalar, not a YAML implementation.
local_yaml="${PROJECT_ROOT}/.codex/sdlc.local.yaml"
if [ -f "$local_yaml" ]; then
    override=$(awk '
        /^mcp:[[:space:]]*$/           { in_mcp = 1; next }
        /^[^[:space:]]/                { in_mcp = 0; in_boost = 0 }
        in_mcp && /^[[:space:]]+laravel_boost:[[:space:]]*$/ { in_boost = 1; next }
        in_boost && /^[[:space:]]+[a-z_]+:[[:space:]]*$/     { in_boost = 0 }
        in_boost && /^[[:space:]]+command:[[:space:]]*/ {
            sub(/^[[:space:]]+command:[[:space:]]*/, "")
            gsub(/^["'"'"']|["'"'"']$/, "")
            print; exit
        }
    ' "$local_yaml")
    if [ -n "${override:-}" ]; then
        note "explicit override in .codex/sdlc.local.yaml"
        # shellcheck disable=SC2206
        CMD=($override)
    fi
fi

# ── 2. environment override ─────────────────────────────────────────────────
if [ "${#CMD[@]}" -eq 0 ] && [ -n "${SDLC_ARTISAN_RUNNER:-}" ]; then
    note "SDLC_ARTISAN_RUNNER environment variable"
    # shellcheck disable=SC2206
    CMD=(${SDLC_ARTISAN_RUNNER} artisan boost:mcp)
fi

# ── 3. Laravel Sail ─────────────────────────────────────────────────────────
# Checked before plain compose: a Sail project also has a compose file, but sail
# knows the service name and the user mapping already.
if [ "${#CMD[@]}" -eq 0 ] && [ -x "${PROJECT_ROOT}/vendor/bin/sail" ]; then
    note "Laravel Sail (vendor/bin/sail present)"
    CMD=("${PROJECT_ROOT}/vendor/bin/sail" php artisan boost:mcp)
fi

# ── 4. docker compose with a PHP-bearing service ────────────────────────────
# Deliberately requires a service whose NAME looks like a PHP app service. A
# project that only containerises postgres and redis while PHP runs on the host
# via Herd is extremely common — it must fall through to step 5, not try to exec
# artisan inside the database.
compose_file=""
for f in compose.yaml compose.yml docker-compose.yml docker-compose.yaml; do
    [ -f "${PROJECT_ROOT}/$f" ] && { compose_file="${PROJECT_ROOT}/$f"; break; }
done

if [ "${#CMD[@]}" -eq 0 ] && [ -n "$compose_file" ] && have docker; then
    service=""
    for candidate in laravel.test app php php-fpm web application backend; do
        if grep -Eq "^[[:space:]]{2}${candidate}:[[:space:]]*$" "$compose_file"; then
            service="$candidate"; break
        fi
    done
    if [ -n "$service" ]; then
        # The app root inside the container is not knowable from the host, so ask
        # the container. Relative `artisan` (resolved from WORKDIR) is tried first
        # because a correct image sets WORKDIR to the app root.
        artisan_path=""
        for probe in artisan /var/www/html/artisan /var/www/artisan /app/artisan /srv/app/artisan; do
            if docker compose -f "$compose_file" exec -T "$service" \
                 test -f "$probe" >/dev/null 2>&1; then
                artisan_path="$probe"; break
            fi
        done
        if [ -n "$artisan_path" ]; then
            note "docker compose service '$service', artisan at '$artisan_path'"
            CMD=(docker compose -f "$compose_file" exec -T "$service" php "$artisan_path" boost:mcp)
        else
            note "docker compose service '$service' found but no artisan inside it"
        fi
    fi
fi

# ── 5. Laravel Herd ─────────────────────────────────────────────────────────
if [ "${#CMD[@]}" -eq 0 ] && [ -f "${PROJECT_ROOT}/artisan" ] && have herd; then
    note "Laravel Herd (herd on PATH)"
    CMD=(herd php artisan boost:mcp)
fi

# ── 6. system PHP ───────────────────────────────────────────────────────────
if [ "${#CMD[@]}" -eq 0 ] && [ -f "${PROJECT_ROOT}/artisan" ] && have php; then
    note "system PHP ($(command -v php))"
    CMD=(php artisan boost:mcp)
fi

# ── nothing worked ──────────────────────────────────────────────────────────
if [ "${#CMD[@]}" -eq 0 ]; then
    cat >&2 <<MSG
[laravel-boost] Cannot determine how to run artisan in $PROJECT_ROOT.
  Checked: .codex/sdlc.local.yaml override, \$SDLC_ARTISAN_RUNNER, vendor/bin/sail,
           docker compose service, herd, system php.
  Fix by adding to <project>/.codex/sdlc.local.yaml:

    mcp:
      laravel_boost:
        command: "php artisan"      # or "ddev exec php artisan", etc.

  The pipeline works without this server — agents fall back to running artisan
  through Bash. Only the Artisan-aware MCP tools are unavailable.
MSG
    exit 1
fi

# Boost itself must be installed, or the server exits with a confusing error.
if [ -f "${PROJECT_ROOT}/composer.json" ] \
   && ! grep -q '"laravel/boost"' "${PROJECT_ROOT}/composer.json" 2>/dev/null; then
    printf '[laravel-boost] laravel/boost is not in composer.json — install it with:\n' >&2
    printf '  composer require laravel/boost --dev\n' >&2
    [ "$MODE" = "exec" ] && exit 1
fi

case "$MODE" in
    --print)   printf '%s\n' "${CMD[*]}" ;;
    --explain) printf 'command: %s\nreason:  %s\n' "${CMD[*]}" "$REASON" ;;
    *)         exec "${CMD[@]}" ;;
esac
