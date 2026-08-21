#!/usr/bin/env bash
# Detection tests for laravel-boost-launcher.sh.
#
# Each case builds a synthetic project AND a synthetic PATH containing only the
# tools that case is meant to have. Without that, results depend on whatever the
# developer happens to have installed — a machine with Herd would "pass" a system-PHP
# test by resolving to herd, and the suite would prove nothing.
set -uo pipefail
LAUNCHER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/laravel-boost-launcher.sh"
TMP="$(cd "$(mktemp -d)" && pwd -P)"   # -P: macOS maps /tmp -> /private/tmp
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0

# Stub binaries. Only their presence on PATH matters to the launcher.
mkdir -p "$TMP/bin"
for tool in php herd docker; do
    printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/$tool"
    chmod +x "$TMP/bin/$tool"
done
BASE_PATH="/usr/bin:/bin"          # coreutils only: no php, no herd, no docker

path_with() { # echo a PATH containing only the named stubs
    local d="$TMP/pathset-$RANDOM"; mkdir -p "$d"
    for t in "$@"; do ln -sf "$TMP/bin/$t" "$d/$t"; done
    printf '%s:%s' "$d" "$BASE_PATH"
}

run() { # $1 project dir, $2 PATH, rest: extra env
    local dir="$1" p="$2"; shift 2
    ( cd "$dir" && env -i HOME="$HOME" PATH="$p" "$@" bash "$LAUNCHER" --print 2>/dev/null )
}

check() { # $1 name, $2 expected exact, $3 project, $4 PATH, rest env
    local name="$1" want="$2"; shift 2
    local got; got="$(run "$@")"
    if [ "$got" = "$want" ]; then
        PASS=$((PASS+1)); printf '  ok   %-34s -> %s\n' "$name" "$got"
    else
        FAIL=$((FAIL+1)); printf '  FAIL %-34s -> got %q, want %q\n' "$name" "$got" "$want"
    fi
}

mk() { mkdir -p "$TMP/$1"; printf '{"require-dev":{"laravel/boost":"^1.0"}}' > "$TMP/$1/composer.json"; }

# 1. system PHP only
mk native; touch "$TMP/native/artisan"
check "system php" "php artisan boost:mcp" "$TMP/native" "$(path_with php)"

# 2. Herd present -> preferred over bare php
mk herdp; touch "$TMP/herdp/artisan"
check "herd preferred over system php" "herd php artisan boost:mcp" "$TMP/herdp" "$(path_with php herd)"

# 3. Sail wins over compose and over local php
mk sail; touch "$TMP/sail/artisan"
mkdir -p "$TMP/sail/vendor/bin"; printf '#!/bin/sh\n' > "$TMP/sail/vendor/bin/sail"; chmod +x "$TMP/sail/vendor/bin/sail"
printf 'services:\n  laravel.test:\n    image: sail\n' > "$TMP/sail/docker-compose.yml"
check "sail beats compose and php" "$TMP/sail/vendor/bin/sail php artisan boost:mcp" \
      "$TMP/sail" "$(path_with php docker)"

# 4. compose carrying only a database must NOT be chosen
mk dbonly; touch "$TMP/dbonly/artisan"
printf 'services:\n  pgsql:\n    image: postgres\n  redis:\n    image: redis\n' > "$TMP/dbonly/docker-compose.yml"
check "db-only compose falls through" "php artisan boost:mcp" "$TMP/dbonly" "$(path_with php docker)"

# 5. explicit project override wins over everything
mk override; touch "$TMP/override/artisan"
mkdir -p "$TMP/override/.codex"
printf 'mcp:\n  laravel_boost:\n    command: "ddev exec php artisan boost:mcp"\n' > "$TMP/override/.codex/sdlc.local.yaml"
check "sdlc.local.yaml override" "ddev exec php artisan boost:mcp" \
      "$TMP/override" "$(path_with php herd docker)"

# 6. environment override beats autodetect but loses to the yaml override
mk envover; touch "$TMP/envover/artisan"
check "SDLC_ARTISAN_RUNNER" "lando php artisan boost:mcp" \
      "$TMP/envover" "$(path_with php herd)" "SDLC_ARTISAN_RUNNER=lando php"

# 7. no runtime at all -> fail loudly rather than guess
mk empty; touch "$TMP/empty/artisan"
got="$(run "$TMP/empty" "$BASE_PATH")"; rc=$?
if [ "$rc" != "0" ] && [ -z "$got" ]; then
    PASS=$((PASS+1)); printf '  ok   %-34s -> exits nonzero with guidance\n' "no runtime available"
else
    FAIL=$((FAIL+1)); printf '  FAIL %-34s -> rc=%s out=%q\n' "no runtime available" "$rc" "$got"
fi

# 8. missing laravel/boost is reported
mk noboost; touch "$TMP/noboost/artisan"; printf '{"require":{}}' > "$TMP/noboost/composer.json"
if ( cd "$TMP/noboost" && env -i PATH="$(path_with php)" bash "$LAUNCHER" --print 2>&1 >/dev/null ) \
     | grep -q 'composer require laravel/boost'; then
    PASS=$((PASS+1)); printf '  ok   %-34s -> warns about the missing package\n' "boost not installed"
else
    FAIL=$((FAIL+1)); printf '  FAIL %-34s\n' "boost not installed"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = "0" ]
