#!/usr/bin/env bash
# Structural verification of a codex-sdlc port. Run after every migration task.
#
# Checks, in order:
#   1. every agents/*.toml parses and carries the required keys
#   2. every stacks/*.md validates against schemas/stack.schema.json and every
#      agent it names has a matching role file
#   3. every skills/*/SKILL.md has name + description frontmatter
#  3b. first-party command skills have no truncated code spans or duplicate step numbers
#   4. every workflows/*.yaml validates against schemas/workflow.schema.json
#  4b. stack resolver and native marketplace contracts
#   5. hooks are executable and contain no Claude-Code-only tokens
#   6. no Claude-Code identifiers survive anywhere in the tree
#   7. every skills/ directory is reachable from $SKILLS_ROOT (discovery root)
#   8. codex-sdlc hooks are registered in $CODEX_HOME/hooks.json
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

# ── 2. stack profile frontmatter + agent references ─────────────────────────
section "2. stack profile frontmatter + agent references"
missing_refs=0
schema_bad=0
if ! command -v python3 >/dev/null 2>&1; then
    fail "python3 not available — cannot validate stack profiles"
else
    for profile in stacks/*.md; do
        [ -e "$profile" ] || continue
        out=$(python3 scripts/validate-schema.py stack "$profile" 2>&1)
        status=$?
        if [ "$status" = "2" ]; then
            printf '%s\n' "$out" | sed 's/^/       /'
            fail "PyYAML/jsonschema not installed — cannot validate $profile"
            schema_bad=$((schema_bad + 1))
            continue
        fi
        if [ "$status" != "0" ]; then
            printf '%s\n' "$out" | grep '^BAD' | sed 's/^BAD /       /'
            fail "$profile: frontmatter or agents-per-phase section invalid"
            schema_bad=$((schema_bad + 1))
            continue
        fi
        agents_json=$(printf '%s\n' "$out" | sed -n 's/^OK [^ ]* agents=\(\[.*\]\)$/\1/p')
        for ref in $(printf '%s' "$agents_json" | python3 -c 'import json, sys; print("\n".join(json.load(sys.stdin)))'); do
            if [ ! -f "agents/${ref}.toml" ]; then
                fail "$profile references agent '$ref' with no agents/${ref}.toml"
                missing_refs=$((missing_refs + 1))
            fi
        done
    done
    [ "$missing_refs" = "0" ] && [ "$schema_bad" = "0" ] && pass "all stack profiles valid against schemas/stack.schema.json; all agent references resolve"
fi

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

# ── 3b. first-party command skill markdown structure ───────────────────────
# The generic frontmatter check above (section 3) would not have caught the
# sdlc-doctor truncation bug: malformed inline-code spans and duplicate step
# numbers are valid frontmatter, just broken prose. Scoped to the small set of
# first-party orchestration commands, where a truncation silently sends an
# agent to the wrong path or skips a diagnostic step.
section "3b. first-party command skill structure"
COMMAND_SKILLS="pipeline-orchestrator sdlc-doctor sdlc-start sdlc-list-stacks sdlc-batch sdlc-security-init"
structure_bad=0
structure_count=0
for name in $COMMAND_SKILLS; do
    f="skills/$name/SKILL.md"
    structure_count=$((structure_count + 1))
    [ -e "$f" ] || { fail "$f: first-party command skill is missing"; structure_bad=$((structure_bad + 1)); continue; }
    out=$(python3 - "$f" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
problems = []

in_fence = False
seen = set()
for lineno, line in enumerate(text.splitlines(), start=1):
    stripped = line.strip()
    if re.match(r'^(>\s*)*```', stripped):
        in_fence = not in_fence
        continue
    if in_fence:
        continue
    if re.match(r'^#{1,6}\s', line):
        seen = set()

    # Strip well-formed backtick code spans (CommonMark: an opening run of N
    # backticks is closed by the next run of exactly N) to see if anything is
    # left dangling. A naive odd/even backtick count would misfire on lines
    # like "```` ```json ... ```` " that escape a literal triple-backtick run
    # inside a quad-backtick span.
    working = line
    changed = True
    while changed:
        changed = False
        for n in range(6, 0, -1):
            pattern = re.compile(r'(?<!`)`{%d}(?!`)(.+?)(?<!`)`{%d}(?!`)' % (n, n))
            new = pattern.sub('', working)
            if new != working:
                working = new
                changed = True
    if '`' in working:
        problems.append(f"{path}:{lineno}: odd number of backticks (unterminated inline code span)")
    if re.search(r'`\{SDLC_HOME\}/`', line) or re.search(r'`\{SDLC_HOME\}/$', line):
        problems.append(f"{path}:{lineno}: truncated path reference (code span ends right after '{{SDLC_HOME}}/')")

    m = re.match(r'^(\d+)\.\s+\*\*', line)
    if m:
        step = m.group(1)
        if step in seen:
            problems.append(f"{path}:{lineno}: duplicate top-level step number '{step}.'")
        seen.add(step)

for p in problems:
    print(f"BAD {p}")
if not problems:
    print(f"OK {path}")
PY
)
    printf '%s\n' "$out" | grep '^BAD' | sed 's/^BAD /       /'
    if printf '%s\n' "$out" | grep -q '^OK'; then
        : # clean, nothing to do
    elif printf '%s\n' "$out" | grep -q '^BAD'; then
        structure_bad=$((structure_bad + 1))
        fail "$f has malformed inline code spans or duplicate step numbers"
    else
        structure_bad=$((structure_bad + 1))
        fail "$f: structure check produced no output — python3 unavailable or the check crashed"
    fi
done
[ "$structure_bad" = "0" ] && pass "$structure_count first-party command skill(s) structurally clean"

# ── 4. workflows ────────────────────────────────────────────────────────────
section "4. workflow recipes"
wf_files=()
for w in workflows/*.yaml; do
    [ -e "$w" ] || continue
    case "$w" in */test-fixtures/*) continue ;; esac
    wf_files+=("$w")
done
if [ "${#wf_files[@]}" = "0" ]; then
    fail "no workflow recipes found under workflows/*.yaml"
elif ! command -v python3 >/dev/null 2>&1; then
    fail "python3 not available — cannot validate workflow schemas"
else
    out=$(python3 scripts/validate-schema.py workflow "${wf_files[@]}" 2>&1)
    status=$?
    if [ "$status" = "2" ]; then
        printf '%s\n' "$out" | sed 's/^/       /'
        fail "PyYAML/jsonschema not installed — cannot validate workflow schemas"
    else
        printf '%s\n' "$out" | grep '^BAD' | sed 's/^BAD /       /'
        if [ "$status" = "0" ]; then
            pass "${#wf_files[@]} workflow recipe(s) valid against schemas/workflow.schema.json"
        else
            fail "$(printf '%s\n' "$out" | grep -c '^BAD') workflow recipe schema violation(s)"
        fi
    fi
fi

# ── 4b. runtime + marketplace contracts ────────────────────────────────────
section "4b. stack resolver and native marketplace"
runtime_bad=0
if ! python3 scripts/test-detect-stack.py >/dev/null 2>&1; then
    fail "stack detector contract tests failed"
    runtime_bad=$((runtime_bad + 1))
fi
if ! python3 scripts/test-runtime-dependencies.py >/dev/null 2>&1; then
    fail "runtime dependency resolver contract tests failed"
    runtime_bad=$((runtime_bad + 1))
fi
if ! python3 - <<'PY'
import json
from pathlib import Path

root = Path('.')
portable = json.loads((root / 'plugin.json').read_text())
compat = json.loads((root / '.codex-plugin/plugin.json').read_text())
market = json.loads((root / '.agents/plugins/marketplace.json').read_text())
assert portable['name'] == compat['name'] == 'codex-sdlc'
assert portable['version'] == compat['version'] == '1.0.0'
assert portable['extensions']['com.openai']['hooks'] == './hooks/hooks.json'
assert compat['hooks'] == './hooks/hooks.json'
assert market['plugins'][0]['source'] == {'source': 'local', 'path': './'}
json.loads((root / 'hooks/hooks.json').read_text())
PY
then
    fail "native plugin or marketplace manifest contract failed"
    runtime_bad=$((runtime_bad + 1))
fi
[ "$runtime_bad" = "0" ] && pass "stack/dependency resolver tests and Codex 1.0.0 marketplace manifests valid"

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
for h in hooks/*.py; do
    [ -e "$h" ] || continue
    [ -x "$h" ] || { fail "$h is not executable"; hook_bad=$((hook_bad + 1)); }
    python3 - "$h" <<'PY' 2>/dev/null || {
import pathlib, sys
compile(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'), sys.argv[1], 'exec')
PY
        fail "$h does not compile"; hook_bad=$((hook_bad + 1));
    }
done
[ "$hook_bad" = "0" ] && pass "hook scripts clean"
if ! python3 hooks/test-safety-hooks.py >/dev/null 2>&1; then
    fail "guard/telemetry hook behavior tests failed"
fi

# ── 6. leftover Claude Code identifiers ─────────────────────────────────────
section "6. leftover Claude Code identifiers"
LEFTOVER_PATTERN='CLAUDE_PLUGIN_ROOT|CLAUDE_CODE_SUBAGENT_MODEL|\.claude/plugins/cache|subagent_type|CLAUDE\.md|claude-plugin|AratKruglik/claude-sdlc/schemas|Generated by claude-sdlc'
if hits=$(grep -REn "$LEFTOVER_PATTERN" \
            --include='*.md' --include='*.sh' --include='*.json' \
            --include='*.toml' --include='*.yaml' . 2>/dev/null \
          | grep -v '^\./scripts/verify-port\.sh:' \
          | grep -v '^\./docs/port-notes/' \
          | grep -v '^\./docs/superpowers/plans/' \
          | grep -v '^\./references/providers\.json:.*claude-plugins-official' \
          | grep -v '^\./runtime-dependencies\.json:.*claude-plugins-official' \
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
    expected=$(python3 - <<'PY'
import json
d = json.load(open('hooks/hooks.json'))
print(sum(len(groups) for groups in d.get('hooks', {}).values()))
PY
)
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
    if [ "$ours" = "$expected" ]; then
        pass "$expected codex-sdlc hook groups registered ($theirs third-party preserved)"
    elif [ "$ours" = "0" ]; then
        fail "no codex-sdlc hooks in $hooks_file ($theirs third-party group(s) present)"
        fail "model pinning and phase telemetry are INACTIVE — run scripts/install.sh"
    else
        fail "expected $expected codex-sdlc hook groups, found $ours in $hooks_file"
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
