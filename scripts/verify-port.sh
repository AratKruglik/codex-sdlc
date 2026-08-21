#!/usr/bin/env bash
# Structural verification of a codex-sdlc port. Run after every migration task.
#
# Checks, in order:
#   1. every agents/*.toml parses and carries the required keys
#   2. every agent named in stacks/*.md has a matching role file
#   3. every skills/*/SKILL.md has name + description frontmatter
#   4. every workflows/*.yaml parses and has a phases list
#   5. hooks are executable and contain no Claude-Code-only tokens
#   6. no Claude-Code identifiers survive anywhere in the tree
#
# Exit code 0 = clean, 1 = at least one check failed.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FAILURES=0
pass() { printf '  \033[32mok\033[0m   %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
section() { printf '\n%s\n' "$1"; }

# ── 1. agent role files ─────────────────────────────────────────────────────
section "1. agent role files"
if ! command -v python3 >/dev/null 2>&1; then
    fail "python3 not available — cannot validate TOML"
else
    out=$(python3 - <<'PY'
import pathlib, sys
try:
    import tomllib
except ModuleNotFoundError:
    print("SKIP tomllib requires Python 3.11+")
    sys.exit(0)
required = ("name", "description", "model", "model_reasoning_effort",
            "sandbox_mode", "developer_instructions")
bad = 0
files = sorted(pathlib.Path("agents").glob("*.toml"))
for p in files:
    try:
        d = tomllib.loads(p.read_text(encoding="utf-8"))
    except Exception as exc:
        print(f"BAD {p}: {exc}"); bad += 1; continue
    missing = [k for k in required if k not in d]
    if missing:
        print(f"BAD {p}: missing {', '.join(missing)}"); bad += 1
    if d.get("name") != p.stem:
        print(f"BAD {p}: name={d.get('name')!r} does not match filename"); bad += 1
print(f"COUNT {len(files)} {bad}")
PY
)
    printf '%s\n' "$out" | grep -v '^COUNT' | sed 's/^/       /'
    line=$(printf '%s\n' "$out" | grep '^COUNT' || echo "COUNT 0 1")
    total=$(echo "$line" | awk '{print $2}'); bad=$(echo "$line" | awk '{print $3}')
    if [ "${bad:-1}" = "0" ] && [ "${total:-0}" -gt 0 ]; then
        pass "$total role file(s) valid"
    else
        fail "$bad invalid role file(s) out of ${total:-0}"
    fi
fi

# ── 2. stack profile -> agent cross-reference ───────────────────────────────
section "2. stack profile agent references"
missing_refs=0
for profile in stacks/*.md; do
    [ -e "$profile" ] || continue
    # agent identifiers: snake_case tokens after a known phase/aspect key
    refs=$(grep -Eo '^[[:space:]]*(-[[:space:]]*)?(business_analysis|development|database|qa|security|documentation|testing|infra|messaging|backend|frontend|agent)[[:space:]]*:[[:space:]]*[a-z0-9_]+' "$profile" \
           | sed 's/.*:[[:space:]]*//' | sort -u)
    for ref in $refs; do
        case "$ref" in
            backend|frontend|database|testing|infra|messaging) continue ;;
        esac
        if [ ! -f "agents/${ref}.toml" ]; then
            fail "$profile references agent '$ref' with no agents/${ref}.toml"
            missing_refs=$((missing_refs + 1))
        fi
    done
done
[ "$missing_refs" = "0" ] && pass "all agent references resolve"

# ── 3. skills ───────────────────────────────────────────────────────────────
section "3. skills"
skill_bad=0
skill_count=0
for s in skills/*/SKILL.md; do
    [ -e "$s" ] || continue
    skill_count=$((skill_count + 1))
    head -1 "$s" | grep -q '^---$' || { fail "$s: no frontmatter"; skill_bad=$((skill_bad + 1)); continue; }
    grep -qE '^name:' "$s"        || { fail "$s: no name:"; skill_bad=$((skill_bad + 1)); }
    grep -qE '^description:' "$s" || { fail "$s: no description:"; skill_bad=$((skill_bad + 1)); }
done
[ "$skill_bad" = "0" ] && pass "$skill_count skill(s) valid"

# ── 4. workflows ────────────────────────────────────────────────────────────
section "4. workflow recipes"
wf_bad=0
wf_count=0
for w in workflows/*.yaml; do
    [ -e "$w" ] || continue
    case "$w" in */test-fixtures/*) continue ;; esac
    wf_count=$((wf_count + 1))
    grep -qE '^name:'   "$w" || { fail "$w: no name:";   wf_bad=$((wf_bad + 1)); }
    grep -qE '^phases:' "$w" || { fail "$w: no phases:"; wf_bad=$((wf_bad + 1)); }
done
[ "$wf_bad" = "0" ] && pass "$wf_count workflow recipe(s) valid"

# ── 5. hooks ────────────────────────────────────────────────────────────────
section "5. hooks"
hook_bad=0
for h in hooks/*.sh; do
    [ -e "$h" ] || continue
    [ -x "$h" ] || { fail "$h is not executable"; hook_bad=$((hook_bad + 1)); }
    # Comment lines and any line carrying the `port-ok` marker are exempt:
    # explaining what a Claude Code variable used to be called is documentation,
    # not a leftover dependency.
    if grep -v '^[[:space:]]*#' "$h" | grep -v 'port-ok' \
         | grep -q 'CLAUDE_FILE\|CLAUDE_PLUGIN_ROOT\|CLAUDE_PROJECT_DIR'; then
        fail "$h still references a Claude Code environment variable"
        hook_bad=$((hook_bad + 1))
    fi
done
[ "$hook_bad" = "0" ] && pass "hook scripts clean"

# ── 6. leftover Claude Code identifiers ─────────────────────────────────────
section "6. leftover Claude Code identifiers"
LEFTOVER_PATTERN='CLAUDE_PLUGIN_ROOT|CLAUDE_CODE_SUBAGENT_MODEL|\.claude/plugins/cache|subagent_type|CLAUDE\.md|claude-plugin'
if hits=$(grep -REn "$LEFTOVER_PATTERN" \
            --include='*.md' --include='*.sh' --include='*.json' \
            --include='*.toml' --include='*.yaml' . 2>/dev/null \
          | grep -v '^\./scripts/verify-port\.sh:' \
          | grep -v '^\./docs/port-notes/' \
          | grep -v '^\./PORTING' \
          | grep -v 'port-ok' ); then
    printf '%s\n' "$hits" | sed 's/^/       /' | head -30
    fail "$(printf '%s\n' "$hits" | wc -l | tr -d ' ') leftover reference(s)"
else
    pass "no leftover Claude Code identifiers"
fi


# ── 7. discovery-root reachability ────────────────────────────────────────
# The first six checks all look inside this repo. None of them can tell whether
# Codex can actually SEE these skills: discovery happens from $SKILLS_ROOT, not
# from here. Skipped when nothing is installed yet.
section "7. discovery-root reachability"
SKILLS_ROOT="${SKILLS_ROOT:-$HOME/.agents/skills}"
total=0; reachable=0; unreachable=0; missing_names=""
for d in skills/*/; do
    name="$(basename "${d%/}")"
    total=$((total + 1))
    if [ -r "$SKILLS_ROOT/$name/SKILL.md" ]; then
        reachable=$((reachable + 1))
    else
        unreachable=$((unreachable + 1))
        [ "$unreachable" -le 5 ] && missing_names="$missing_names $name"
    fi
done

if [ "$reachable" = "0" ]; then
    # Nothing installed yet. Not a defect in the repo — say so and move on.
    printf '  \033[33mskip\033[0m not installed (0/%s skills at %s) — run scripts/install.sh\n' \
        "$total" "$SKILLS_ROOT"
elif [ "$unreachable" = "0" ]; then
    pass "all $total skills reachable from $SKILLS_ROOT"
else
    # Partially installed: this is the failure mode worth catching — a stale or
    # broken install where some skills resolve and others silently do not.
    fail "$unreachable of $total skills unreachable at $SKILLS_ROOT (e.g.$missing_names)"
    fail "re-run: INSTALL_MODE=copy bash scripts/install.sh"
fi

# ── 8. hook registration ──────────────────────────────────────────────────
# Same blind spot as check 7: hooks can be present and correct in this repo while
# absent from the file Codex actually reads, and nothing in-repo would notice.
section "8. hook registration"
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
hooks_file="$CODEX_HOME/hooks.json"
if [ ! -f "$hooks_file" ]; then
    printf '  \033[33mskip\033[0m %s does not exist — run scripts/install.sh\n' "$hooks_file"
elif ! command -v python3 >/dev/null 2>&1; then
    printf '  \033[33mskip\033[0m python3 unavailable\n'
else
    counts=$(python3 - "$hooks_file" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print("0 0"); sys.exit(0)
ours = sum(1 for v in d.get("hooks", {}).values() for g in v if g.get("_codex_sdlc"))
theirs = sum(1 for v in d.get("hooks", {}).values() for g in v if not g.get("_codex_sdlc"))
print(ours, theirs)
PY
)
    ours=$(echo "$counts" | awk '{print $1}'); theirs=$(echo "$counts" | awk '{print $2}')
    if [ "$ours" = "3" ]; then
        pass "3 codex-sdlc hook groups registered ($theirs third-party preserved)"
    elif [ "$ours" = "0" ]; then
        fail "no codex-sdlc hooks in $hooks_file ($theirs third-party group(s) present)"
        fail "model pinning and phase telemetry are INACTIVE — run scripts/install.sh"
    else
        fail "expected 3 codex-sdlc hook groups, found $ours in $hooks_file"
    fi
fi

# ── summary ─────────────────────────────────────────────────────────────────
printf '\n'
if [ "$FAILURES" = "0" ]; then
    printf '\033[32mAll checks passed.\033[0m\n'
    exit 0
fi
printf '\033[31m%d check(s) failed.\033[0m\n' "$FAILURES"
exit 1
