# Proposed Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the six improvements recorded in `docs/proposed-improvements/README.md` (repair the Doctor skill contract, add real schema validation to the port verifier, add CI, add isolated installer tests, add automated contract-drift detection, and fix the concrete port-hygiene inconsistencies), in the delivery order that document specifies.

**Architecture:** Each task is independently testable and independently committable, in the order: (1) Doctor skill repair + a Markdown/path regression check, (2) real YAML+JSON-Schema validation in `scripts/verify-port.sh` via a new shared `scripts/validate-schema.py` helper, plus negative fixtures, (3) isolated `scripts/test-install.sh`, (4) GitHub Actions CI wired to the full local suite, (5) a static drift-detector (`scripts/check-verification-counts.sh`) comparing README-stated test/check counts against the scripts, (6) the concrete hygiene fixes that (5) would have caught (stale check count, stale schema `$id`, stale `claude-sdlc` string). Tasks 5 and 6 are combined into one because task 6's fixes are exactly what task 5's detector is built to catch — implementing the detector first and watching it fail on the current repo is the regression test for task 6's fixes.

**Tech Stack:** Bash (existing test/verify scripts), Python 3.11+ stdlib + PyYAML + jsonschema (already available in this environment; verified via `python3 -c "import yaml, jsonschema"`), GitHub Actions.

---

## Investigation summary (context for the engineer)

A background survey confirmed every claim in `docs/proposed-improvements/README.md` against the actual repo state:

- `skills/sdlc-doctor/SKILL.md` has three genuinely truncated inline-code spans (lines 13, 18, 20) and a duplicate `8.` step number (lines 101 and 114 both say `8.`) — not just terse prose.
- `schemas/workflow.schema.json` and `schemas/stack.schema.json` exist and are real, non-trivial schemas, but `scripts/verify-port.sh` never reads them — it only greps for `^name:`/`^phases:` (workflow check) and hand-rolled regex (stack agent cross-reference).
- **New finding, not in the proposal doc:** `schemas/stack.schema.json` currently has `additionalProperties: false` and does **not** declare `source_plugin`, but every single `stacks/*.md` frontmatter includes `source_plugin`. Turning on schema validation without fixing this first would fail all 19 stack profiles immediately. Task 2 fixes the schema before wiring validation in.
- No `.github/` directory exists — confirmed no CI.
- All four named local test scripts exist, are executable, and currently pass (8/8, 48/48, 8/8, 13/13). `scripts/verify-port.sh` currently has **8** numbered checks (not 6, as the README claims, and not 7 as the proposal doc guessed — it has drifted further since that doc was written).
- `scripts/install.sh` exists, matches the described `CODEX_HOME`/`SKILLS_ROOT`/`INSTALL_MODE`/`DRY_RUN` knobs exactly, and has zero test coverage.
- Two genuine (not "labelled historical") stale `claude-sdlc` references exist outside `docs/port-notes/`: `schemas/workflow.schema.json`'s `$id` and a literal string baked into `agents/document_writer.toml`'s generated commit-footer template.

## File Structure

- `skills/sdlc-doctor/SKILL.md` — fix truncated spans + duplicate step number (Task 1)
- `scripts/verify-port.sh` — regression check for skill Markdown structure (Task 1); real schema validation in checks 2 and 4 (Task 2); stale-doc-count check wiring (Task 5/6)
- `scripts/validate-schema.py` — **new**, shared YAML+JSON-Schema validation helper used by both `verify-port.sh` and its test (Task 2)
- `schemas/stack.schema.json` — add `source_plugin` property; fix `$id` is already correct here, no change (Task 2)
- `schemas/workflow.schema.json` — fix stale `$id` (Task 6)
- `scripts/test-fixtures/workflows/*.yaml`, `scripts/test-fixtures/stacks/*.md` — **new**, negative fixtures (Task 2)
- `scripts/test-schema-validation.sh` — **new**, exercises `validate-schema.py` against fixtures + real repo files (Task 2)
- `scripts/test-install.sh` — **new**, isolated installer test (Task 3)
- `.github/workflows/ci.yml` — **new** (Task 4)
- `scripts/check-verification-counts.sh` — **new**, drift detector (Task 5/6)
- `README.md` — fix stale check count; add new scripts to "Verifying a change" (Task 6)
- `agents/document_writer.toml` — fix stale `claude-sdlc` string in generated template (Task 6)

## Self-Review (spec coverage)

| Proposal item | Task |
|---|---|
| P0 Repair Doctor contract | Task 1 |
| P0 Validate workflows/stacks semantically | Task 2 |
| P1 CI | Task 4 |
| P1 Isolated installer test | Task 3 |
| P1 Prevent contract drift | Task 5 (scoped to an automated staleness detector for the concrete drift-prone facts identified — see Task 5 note on scope) |
| P2 Port-hygiene/doc consistency | Task 6 |

Suggested delivery order from the doc (Doctor → schema validation → installer tests → CI → drift/hygiene) is followed, except CI is moved to Task 4 (before the drift/hygiene work) since the doc's own "Suggested Delivery Order" section lists it fourth — this plan's task numbering matches that order exactly.

---

### Task 1: Repair the Doctor skill contract

**Files:**
- Modify: `skills/sdlc-doctor/SKILL.md:12-20`, `:24`, `:101-114`
- Modify: `scripts/verify-port.sh` (new section)
- Test: run `scripts/verify-port.sh` itself (bash, no separate test file — this repo's convention is to fold structural regression checks into `verify-port.sh`, as sections 1-8 already do)

- [ ] **Step 1: Reproduce the defects**

Run: `sed -n '12,24p;99,116p' skills/sdlc-doctor/SKILL.md`
Expected (current, broken):
```
12:   - `{SDLC_HOME}/
13:   - `{SDLC_HOME}/runtime-dependencies.json`
...
18: ... FS fallback to `{SDLC_HOME}/ then compute per-dependency status). ...
...
20: ... Reuse Step 0b logic from the orchestrator: `Glob {SDLC_HOME}/ parse frontmatter, ...
...
101: 8. **Check the git branching model.** ...
...
114: 8. **Render output.** ...
```
Two bugs confirmed: unterminated inline-code spans on lines 12/13 (a stray duplicate bullet plus a dangling backtick), 18, and 20; and step numbers 8 and 8 both used (should be 8 and 9).

- [ ] **Step 2: Fix Step 1 (dependency file location)**

Replace lines 12-16:
```markdown
1. **Locate the runtime dependencies file.** Try these paths in order, take the first that exists:
   - `{SDLC_HOME}/
   - `{SDLC_HOME}/runtime-dependencies.json`

   If neither exists, print `🔌 Dependency preflight: no runtime-dependencies.json found.` and skip step 2.
```
with:
```markdown
1. **Locate the runtime dependencies file.** Read `{SDLC_HOME}/runtime-dependencies.json` —
   there is exactly one such file (per-plugin declarations were merged at port time, see
   `pipeline-orchestrator/SKILL.md` Step 0a-1, ADR-02).

   If it does not exist, print `🔌 Dependency preflight: no runtime-dependencies.json found.` and skip step 2.
```
(This also corrects a factual mismatch: the orchestrator's own Step 0a-1 says "there is exactly one such file... nothing to glob for", so the doctor's original "try these paths in order" framing was never accurate, independent of the truncation.)

- [ ] **Step 3: Fix Step 2 (preflight algorithm reference)**

Replace line 18:
```markdown
2. **Run the same preflight algorithm as Step 0a in `pipeline-orchestrator/SKILL.md`** (Step 0a-2 through 0a-3 — enumerate available skills via `mcp__skills__list_skills` with FS fallback to `{SDLC_HOME}/ then compute per-dependency status). DO NOT enforce policy in `$sdlc-doctor` — `block` does NOT exit here. Just collect status.
```
with:
```markdown
2. **Run the same preflight algorithm as Step 0a in `pipeline-orchestrator/SKILL.md`** (Step 0a-2 through 0a-3 — enumerate available skills by globbing `{SDLC_HOME}/skills/{skill_name}/SKILL.md` for each dependency's declared `skills_used`, then compute per-dependency status). DO NOT enforce policy in `$sdlc-doctor` — `block` does NOT exit here. Just collect status.
```
(Matches the actual algorithm in `pipeline-orchestrator/SKILL.md:134-141` — a Glob-based FS enumeration, not an `mcp__skills__list_skills` call with a separate fallback.)

- [ ] **Step 4: Fix Step 3 (stack profile discovery)**

Replace line 20:
```markdown
3. **Locate active stack profiles.** Reuse Step 0b logic from the orchestrator: `Glob {SDLC_HOME}/ parse frontmatter, evaluate detect rules against the current project. Identify the primary profile that would be selected.
```
with:
```markdown
3. **Locate active stack profiles.** Reuse Step 0b logic from the orchestrator: `Glob {SDLC_HOME}/stacks/*.md`, parse frontmatter, evaluate detect rules against the current project. Identify the primary profile that would be selected.
```

- [ ] **Step 5: Fix the unopened code span in Step 4 (token baseline template path)**

Replace line 24:
```markdown
   If the file is absent, seed it by copying the template shipped with this plugin — {SDLC_HOME}/templates/token-baseline.md` — to `<repo>/docs/token-baseline.md`, then report the "not yet baselined" state it contains. This is the one write `$sdlc-doctor` performs; it creates a scaffold and never overwrites an existing file. If the template cannot be located, fall back to reporting "no baseline file and no template found" and continue.
```
with:
```markdown
   If the file is absent, seed it by copying the template shipped with this plugin — `{SDLC_HOME}/templates/token-baseline.md` — to `<repo>/docs/token-baseline.md`, then report the "not yet baselined" state it contains. This is the one write `$sdlc-doctor` performs; it creates a scaffold and never overwrites an existing file. If the template cannot be located, fall back to reporting "no baseline file and no template found" and continue.
```
(Adds the missing opening backtick before `{SDLC_HOME}`.)

- [ ] **Step 6: Fix the duplicate step number**

Replace line 114:
```markdown
8. **Render output.** Default = human-readable table. With `--json` flag, emit a single valid JSON object to stdout and exit.
```
with:
```markdown
9. **Render output.** Default = human-readable table. With `--json` flag, emit a single valid JSON object to stdout and exit.
```

- [ ] **Step 7: Add the regression check to `scripts/verify-port.sh`**

Insert a new section between the existing section 3 ("skills") and section 4 ("workflow recipes") — i.e. right after the `[ "$skill_bad" = "0" ] && pass "$skill_count skill(s) valid"` line and before the `# ── 4. workflows ──` comment block:

```bash
# ── 3b. first-party command skill markdown structure ───────────────────────
# The generic frontmatter check above (section 3) would not have caught the
# sdlc-doctor truncation bug: malformed inline-code spans and duplicate step
# numbers are valid frontmatter, just broken prose. Scoped to the small set of
# first-party orchestration commands, where a truncation silently sends an
# agent to the wrong path or skips a diagnostic step.
section "3b. first-party command skill structure"
COMMAND_SKILLS="pipeline-orchestrator sdlc-doctor sdlc-start sdlc-list-stacks sdlc-batch sdlc-security-init"
structure_bad=0
for name in $COMMAND_SKILLS; do
    f="skills/$name/SKILL.md"
    [ -e "$f" ] || { fail "$f: first-party command skill is missing"; structure_bad=$((structure_bad + 1)); continue; }
    out=$(python3 - "$f" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
problems = []

in_fence = False
for lineno, line in enumerate(text.splitlines(), start=1):
    if line.strip().startswith("```"):
        in_fence = not in_fence
        continue
    if in_fence:
        continue
    if line.count("`") % 2 != 0:
        problems.append(f"{path}:{lineno}: odd number of backticks (unterminated inline code span)")
    if re.search(r'`\{SDLC_HOME\}/`', line) or re.search(r'`\{SDLC_HOME\}/$', line):
        problems.append(f"{path}:{lineno}: truncated path reference (code span ends right after '{{SDLC_HOME}}/')")

numbered = re.findall(r'^(\d+)\.\s+\*\*', text, re.M)
seen = set()
for n in numbered:
    if n in seen:
        problems.append(f"{path}: duplicate top-level step number '{n}.'")
    seen.add(n)

for p in problems:
    print(f"BAD {p}")
if not problems:
    print(f"OK {path}")
PY
)
    printf '%s\n' "$out" | grep '^BAD' | sed 's/^BAD /       /'
    if printf '%s\n' "$out" | grep -q '^BAD'; then
        structure_bad=$((structure_bad + 1))
        fail "$f has malformed inline code spans or duplicate step numbers"
    fi
done
[ "$structure_bad" = "0" ] && pass "${#COMMAND_SKILLS[@]:-6} first-party command skill(s) structurally clean"
```

Note: `${#COMMAND_SKILLS[@]:-6}` is a plain space-separated string, not a bash array, so use a literal count instead — replace that last line with:
```bash
[ "$structure_bad" = "0" ] && pass "6 first-party command skill(s) structurally clean"
```

- [ ] **Step 8: Verify the check fails on the pre-fix file and passes after the fix**

Run: `git stash` (stashes the Step 2-6 edits), then `bash scripts/verify-port.sh 2>&1 | grep -A3 '3b\.'`
Expected: `FAIL skills/sdlc-doctor/SKILL.md has malformed inline code spans or duplicate step numbers` plus the three/four `BAD` lines.
Run: `git stash pop` to restore the fixes, then `bash scripts/verify-port.sh 2>&1 | grep -A1 '3b\.'`
Expected: `ok   6 first-party command skill(s) structurally clean`

- [ ] **Step 9: Full suite + commit**

Run: `bash scripts/verify-port.sh`
Expected: `All checks passed.` (now 9 sections instead of 8 — see Task 6 for updating the header comment/README count, which happens after Task 2 changes the count again)

```bash
git add skills/sdlc-doctor/SKILL.md scripts/verify-port.sh
git commit -m "fix(doctor): repair truncated paths and duplicate step number; add structure regression check"
```

---

### Task 2: Validate workflows and stack profiles semantically

**Files:**
- Create: `scripts/validate-schema.py`
- Modify: `schemas/stack.schema.json` (add `source_plugin`)
- Modify: `scripts/verify-port.sh` (checks 2 and 4)
- Create: `scripts/test-fixtures/workflows/malformed-yaml.yaml`, `unknown-property.yaml`, `wrong-type.yaml`, `invalid-phase.yaml`
- Create: `scripts/test-fixtures/stacks/malformed-yaml.md`, `unknown-property.md`, `wrong-type.md`, `invalid-detect.md`
- Test: `scripts/test-schema-validation.sh`

- [ ] **Step 1: Fix the schema gap that would break every real stack profile**

`schemas/stack.schema.json` has `additionalProperties: false` but does not declare `source_plugin`, while every `stacks/*.md` frontmatter includes it. Confirmed by:
```bash
for f in stacks/*.md; do awk '/^---$/{c++; next} c==1' "$f" | python3 -c "import sys,yaml; print(sorted(yaml.safe_load(sys.stdin).keys()))"; done | sort -u
```
Output: `['aspects', 'detect', 'priority', 'source_plugin', 'stack']` and `['detect', 'priority', 'source_plugin', 'stack']` — both include `source_plugin`.

Edit `schemas/stack.schema.json`, adding a `source_plugin` property. In the `"properties"` object, after the `"aspects"` block and before `"detect"`, insert:
```json
    "source_plugin": {
      "type": "string",
      "description": "Name of the plugin this profile shipped from, for provenance/debugging. Not used by detection or resolution logic."
    },
```

- [ ] **Step 2: Write `scripts/validate-schema.py`**

```python
#!/usr/bin/env python3
"""Shared YAML + JSON-Schema validation for codex-sdlc workflow recipes and stack
profiles, used by scripts/verify-port.sh and scripts/test-schema-validation.sh.

Usage:
    validate-schema.py workflow <file.yaml> [<file.yaml> ...]
    validate-schema.py stack <file.md> [<file.md> ...]

For each file, prints one line: "OK <path>" or "BAD <path>: <error>" (one BAD
line per error). For `stack`, a successful OK line also carries the parsed
agent names from the "## Agents per phase" section as OK <path> agents=[...],
so callers can cross-reference them against agents/*.toml without re-parsing.

Exit codes: 0 = all files valid, 1 = at least one invalid, 2 = PyYAML or
jsonschema is not installed (distinct from 1 so callers can render it as a
skip rather than a failure, matching the tomllib-unavailable handling already
used elsewhere in verify-port.sh).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

try:
    import yaml
except ModuleNotFoundError:
    print("SKIP PyYAML (yaml) is not installed", file=sys.stderr)
    sys.exit(2)

try:
    import jsonschema
except ModuleNotFoundError:
    print("SKIP jsonschema is not installed", file=sys.stderr)
    sys.exit(2)

SCHEMA_DIR = Path(__file__).resolve().parent.parent / "schemas"
FRONTMATTER_RE = re.compile(r'^---\n(.*?\n)---\n', re.S)
AGENTS_SECTION_RE = re.compile(r'^## Agents per phase\s*\n(.*?)(?=\n## |\Z)', re.S | re.M)
FENCE_RE = re.compile(r'```ya?ml\n(.*?)\n```', re.S)
AGENT_NAME_RE = re.compile(r'^[a-z][a-z0-9_]*$')


def load_schema(name: str) -> dict:
    return json.loads((SCHEMA_DIR / name).read_text(encoding="utf-8"))


def schema_errors(instance, schema) -> list[str]:
    validator = jsonschema.Draft202012Validator(schema)
    errors = sorted(validator.iter_errors(instance), key=lambda e: list(e.path))
    return [f"{'/'.join(str(p) for p in e.path) or '<root>'}: {e.message}" for e in errors]


def validate_workflow(path: str) -> list[str]:
    try:
        data = yaml.safe_load(Path(path).read_text(encoding="utf-8"))
    except yaml.YAMLError as exc:
        return [f"invalid YAML: {exc}"]
    if not isinstance(data, dict):
        return ["top-level document is not a mapping"]
    return schema_errors(data, load_schema("workflow.schema.json"))


def _strip_comment(line: str) -> str:
    return re.sub(r'\s+#.*$', '', line)


def _leaves(obj, acc: list[str]) -> list[str]:
    if isinstance(obj, dict):
        for v in obj.values():
            _leaves(v, acc)
    elif isinstance(obj, list):
        for v in obj:
            _leaves(v, acc)
    elif isinstance(obj, str):
        acc.append(obj)
    return acc


def validate_stack(path: str) -> tuple[list[str], list[str]]:
    text = Path(path).read_text(encoding="utf-8")
    errors: list[str] = []

    fm_match = FRONTMATTER_RE.match(text)
    if fm_match is None:
        return (["no YAML frontmatter found (expected a leading --- ... --- block)"], [])
    try:
        frontmatter = yaml.safe_load(fm_match.group(1))
    except yaml.YAMLError as exc:
        return ([f"invalid frontmatter YAML: {exc}"], [])
    if not isinstance(frontmatter, dict):
        errors.append("frontmatter is not a mapping")
    else:
        errors.extend(schema_errors(frontmatter, load_schema("stack.schema.json")))

    section_match = AGENTS_SECTION_RE.search(text)
    agents: list[str] = []
    if section_match is None:
        errors.append("no '## Agents per phase' section found")
        return (errors, agents)

    section = section_match.group(1)
    fence_match = FENCE_RE.search(section)
    raw = fence_match.group(1) if fence_match else section
    cleaned = "\n".join(_strip_comment(line) for line in raw.splitlines())
    try:
        agent_data = yaml.safe_load(cleaned)
    except yaml.YAMLError as exc:
        errors.append(f"invalid 'Agents per phase' YAML: {exc}")
        return (errors, agents)

    agents = [a for a in _leaves(agent_data, []) if AGENT_NAME_RE.match(a)]
    return (errors, agents)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("kind", choices=["workflow", "stack"])
    parser.add_argument("files", nargs="+")
    args = parser.parse_args()

    all_ok = True
    for f in args.files:
        if args.kind == "workflow":
            errors = validate_workflow(f)
            if errors:
                all_ok = False
                for e in errors:
                    print(f"BAD {f}: {e}")
            else:
                print(f"OK {f}")
        else:
            errors, agents = validate_stack(f)
            if errors:
                all_ok = False
                for e in errors:
                    print(f"BAD {f}: {e}")
            else:
                print(f"OK {f} agents={json.dumps(agents)}")

    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
```

- [ ] **Step 3: Verify it works against the real repo before wiring it in**

Run:
```bash
python3 scripts/validate-schema.py workflow workflows/*.yaml
python3 scripts/validate-schema.py stack stacks/*.md
```
Expected: every line starts with `OK`; the `workflows/test-fixtures/cyclic.yaml` fixture is not included in the glob path here (it's a separate directory from `workflows/*.yaml`, so this is fine as-is — no exclusion logic needed for real files).

- [ ] **Step 4: Replace check 4 (workflow recipes) in `scripts/verify-port.sh`**

Replace lines 96-106 (the whole `# ── 4. workflows ──` block):
```bash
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
```
with:
```bash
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
```

- [ ] **Step 5: Replace check 2 (stack profile agent cross-reference) in `scripts/verify-port.sh`**

Replace lines 62-80 (the whole `# ── 2. stack profile -> agent cross-reference ──` block):
```bash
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
```
with:
```bash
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
```

- [ ] **Step 6: Run full suite, confirm green**

Run: `bash scripts/verify-port.sh`
Expected: `All checks passed.` — sections now: 1, 2 (renamed), 3, 3b (Task 1), 4 (rewritten), 5, 6, 7, 8. 9 sections total.

- [ ] **Step 7: Create negative workflow fixtures**

Create `scripts/test-fixtures/workflows/malformed-yaml.yaml`:
```yaml
name: broken
phases: [ba, dev
```

Create `scripts/test-fixtures/workflows/unknown-property.yaml`:
```yaml
name: has-unknown-key
phases:
  - ba
  - dev
not_a_real_field: true
```

Create `scripts/test-fixtures/workflows/wrong-type.yaml`:
```yaml
name: 12345
phases: "ba,dev"
```

Create `scripts/test-fixtures/workflows/invalid-phase.yaml`:
```yaml
name: bad-phase-object
phases:
  - name: ba
  - name: dev
    unexpected_key: true
```

- [ ] **Step 8: Create negative stack fixtures**

Create `scripts/test-fixtures/stacks/malformed-yaml.md`:
```markdown
---
stack: broken
priority: 100
detect:
  any: [file_exists: pyproject.toml
---

## Agents per phase

- business_analysis: business_analyst
```

Create `scripts/test-fixtures/stacks/unknown-property.md`:
```markdown
---
stack: has-unknown-key
priority: 100
detect:
  any:
    - file_exists: pyproject.toml
not_a_real_field: true
---

## Agents per phase

- business_analysis: business_analyst
```

Create `scripts/test-fixtures/stacks/wrong-type.md`:
```markdown
---
stack: wrong-types
priority: "not-a-number"
detect:
  any:
    - file_exists: pyproject.toml
---

## Agents per phase

- business_analysis: business_analyst
```

Create `scripts/test-fixtures/stacks/invalid-detect.md`:
```markdown
---
stack: invalid-detect
priority: 100
detect:
  neither_any_nor_all: true
---

## Agents per phase

- business_analysis: business_analyst
```

- [ ] **Step 9: Write `scripts/test-schema-validation.sh`**

```bash
#!/usr/bin/env bash
# Exercises scripts/validate-schema.py: negative fixtures must fail, real repo
# files must pass. Run: bash scripts/test-schema-validation.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

pass_count=0
fail_count=0

assert_invalid() {
    local kind="$1" file="$2"
    out=$(python3 scripts/validate-schema.py "$kind" "$file" 2>&1)
    status=$?
    if [ "$status" = "1" ]; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %-45s rejected as expected\n' "$file"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %-45s expected exit 1, got %s\n%s\n' "$file" "$status" "$out"
    fi
}

assert_valid() {
    local kind="$1" file="$2"
    out=$(python3 scripts/validate-schema.py "$kind" "$file" 2>&1)
    status=$?
    if [ "$status" = "0" ]; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %-45s accepted as expected\n' "$file"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %-45s expected exit 0, got %s\n%s\n' "$file" "$status" "$out"
    fi
}

echo "=== negative workflow fixtures ==="
for f in scripts/test-fixtures/workflows/*.yaml; do
    assert_invalid workflow "$f"
done

echo "=== negative stack fixtures ==="
for f in scripts/test-fixtures/stacks/*.md; do
    assert_invalid stack "$f"
done

echo "=== positive controls (real repo files) ==="
assert_valid workflow workflows/default.yaml
assert_valid stack stacks/python.md
assert_valid stack stacks/laravel.md

echo
printf '%d passed, %d failed\n' "$pass_count" "$fail_count"
[ "$fail_count" = "0" ]
```

Run: `chmod +x scripts/test-schema-validation.sh`

- [ ] **Step 10: Run the new test, confirm all 9 cases pass**

Run: `bash scripts/test-schema-validation.sh`
Expected: `9 passed, 0 failed` (4 workflow fixtures + 4 stack fixtures + 3 positive controls = 11 — count and adjust the expected number to match actual fixture count: 4 + 4 + 3 = 11 assertions, so expect `11 passed, 0 failed`).

- [ ] **Step 11: Commit**

```bash
git add scripts/validate-schema.py scripts/verify-port.sh scripts/test-schema-validation.sh \
        scripts/test-fixtures/workflows scripts/test-fixtures/stacks schemas/stack.schema.json
chmod +x scripts/test-schema-validation.sh
git add scripts/test-schema-validation.sh
git commit -m "feat(verify-port): validate workflows and stack profiles against JSON schemas"
```

---

### Task 3: Test the installer in an isolated environment

**Files:**
- Create: `scripts/test-install.sh`

- [ ] **Step 1: Inspect `install.sh`'s observable side effects to assert on**

Already read in full during planning (`scripts/install.sh`). Side effects to verify: symlinks under `$CODEX_HOME/agents/*.toml`; `$SKILLS_ROOT/<name>` (symlink in `link` mode, real directory in `copy` mode); a merged `$CODEX_HOME/hooks.json` with exactly 3 `_codex_sdlc`-marked groups; a single `# >>> codex-sdlc managed block >>>` section in `$CODEX_HOME/config.toml` (not duplicated on re-run); `$CODEX_HOME/sdlc-home` containing the repo path; `$CODEX_HOME/sdlc-mcp/*.toml` snippet files.

- [ ] **Step 2: Write `scripts/test-install.sh`**

```bash
#!/usr/bin/env bash
# Isolated end-to-end test for scripts/install.sh. Never touches the operator's
# real $HOME/.codex or $HOME/.agents/skills — every case gets its own throwaway
# CODEX_HOME/SKILLS_ROOT under mktemp -d.
# Run: bash scripts/test-install.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL="$ROOT/scripts/install.sh"

pass_count=0
fail_count=0

assert() {
    local desc="$1" cond="$2"
    if eval "$cond"; then
        pass_count=$((pass_count + 1))
        printf 'PASS  %s\n' "$desc"
    else
        fail_count=$((fail_count + 1))
        printf 'FAIL  %s\n' "$desc"
    fi
}

run_case() {
    local case_name="$1" install_mode="$2"
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-install-test.XXXXXX")
    local codex_home="$tmp/codex-home"
    local skills_root="$tmp/skills-root"

    echo "=== $case_name (INSTALL_MODE=$install_mode) ==="

    # First install.
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" INSTALL_MODE="$install_mode" \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    local status=$?
    assert "$case_name: install.sh exits 0" "[ '$status' = '0' ]"

    assert "$case_name: agent roles linked" \
        "[ -e '$codex_home/agents/business_analyst.toml' ]"

    if [ "$install_mode" = "copy" ]; then
        assert "$case_name: skill materialized as a real directory" \
            "[ -f '$skills_root/sdlc-start/SKILL.md' ] && [ ! -L '$skills_root/sdlc-start' ]"
    else
        assert "$case_name: skill symlinked" \
            "[ -L '$skills_root/sdlc-start' ]"
    fi
    assert "$case_name: discovery root readable" \
        "[ -r '$skills_root/sdlc-start/SKILL.md' ]"

    assert "$case_name: hooks.json has 3 codex-sdlc groups" \
        "[ \"\$(python3 -c \"import json; d=json.load(open('$codex_home/hooks.json')); print(sum(1 for v in d.get('hooks', {}).values() for g in v if g.get('_codex_sdlc')))\")\" = '3' ]"

    assert "$case_name: config.toml has exactly one managed block" \
        "[ \"\$(grep -cF '# >>> codex-sdlc managed block >>>' '$codex_home/config.toml')\" = '1' ]"

    assert "$case_name: sdlc-home pointer written" \
        "[ -s '$codex_home/sdlc-home' ]"

    local first_agent_count
    first_agent_count=$(find "$codex_home/agents" -name '*.toml' | wc -l | tr -d ' ')

    # Re-run: idempotency.
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" INSTALL_MODE="$install_mode" \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    status=$?
    assert "$case_name: second install.sh exits 0" "[ '$status' = '0' ]"

    local second_agent_count
    second_agent_count=$(find "$codex_home/agents" -name '*.toml' | wc -l | tr -d ' ')
    assert "$case_name: re-run does not duplicate agent roles" \
        "[ '$first_agent_count' = '$second_agent_count' ]"

    assert "$case_name: re-run does not duplicate managed block" \
        "[ \"\$(grep -cF '# >>> codex-sdlc managed block >>>' '$codex_home/config.toml')\" = '1' ]"

    assert "$case_name: re-run hooks.json still has exactly 3 codex-sdlc groups" \
        "[ \"\$(python3 -c \"import json; d=json.load(open('$codex_home/hooks.json')); print(sum(1 for v in d.get('hooks', {}).values() for g in v if g.get('_codex_sdlc')))\")\" = '3' ]"

    rm -rf "$tmp"
}

run_dry_run_case() {
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-install-test.XXXXXX")
    local codex_home="$tmp/codex-home"
    local skills_root="$tmp/skills-root"

    echo "=== dry run ==="
    CODEX_HOME="$codex_home" SKILLS_ROOT="$skills_root" DRY_RUN=1 \
        bash "$INSTALL" >/tmp/sdlc-install-test-out.log 2>&1
    local status=$?
    assert "dry-run: install.sh exits 0" "[ '$status' = '0' ]"
    assert "dry-run: does not create CODEX_HOME" "[ ! -e '$codex_home' ]"
    assert "dry-run: does not create SKILLS_ROOT" "[ ! -e '$skills_root' ]"

    rm -rf "$tmp"
}

run_case "first install" "link"
run_case "first install" "copy"
run_dry_run_case

echo
printf '%d passed, %d failed\n' "$pass_count" "$fail_count"
[ "$fail_count" = "0" ]
```

- [ ] **Step 3: Run it**

Run: `chmod +x scripts/test-install.sh && bash scripts/test-install.sh`
Expected: all `PASS`, ending in `N passed, 0 failed` with no non-zero exit. If any case fails, inspect `/tmp/sdlc-install-test-out.log` for `install.sh`'s stderr from that run before changing the test — the bug is more likely in a wrong assumption about `install.sh`'s output paths than in `install.sh` itself, since it already exists and works interactively.

- [ ] **Step 4: Commit**

```bash
git add scripts/test-install.sh
git commit -m "test(install): add isolated end-to-end installer test"
```

---

### Task 4: Add Continuous Integration

**Files:**
- Create: `.github/workflows/ci.yml`

- [ ] **Step 1: Write the workflow**

Create `.github/workflows/ci.yml`:
```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  verify:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Set up Python
        uses: actions/setup-python@v5
        with:
          python-version: "3.12"

      - name: Install Python dependencies
        run: pip install pyyaml jsonschema

      - name: Structural port verification
        run: bash scripts/verify-port.sh

      - name: Schema validation fixtures
        run: bash scripts/test-schema-validation.sh

      - name: Hook model-enforcement tests
        run: bash hooks/test-enforce-agent-model.sh

      - name: Git-flow detection tests
        run: bash scripts/test-detect-git-flow.sh

      - name: Laravel Boost launcher tests
        run: bash scripts/test-laravel-boost-launcher.sh

      - name: Task-type classification tests
        run: bash scripts/test-task-typing.sh

      - name: Installer end-to-end tests
        run: bash scripts/test-install.sh

      - name: Documented verification counts stay in sync
        run: bash scripts/check-verification-counts.sh

      - name: ShellCheck
        uses: ludeeus/action-shellcheck@master
        with:
          scandir: '.'
          ignore_paths: >-
            docs
          severity: warning

  markdown-lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: DavidAnson/markdownlint-cli2-action@v18
        with:
          globs: |
            **/*.md
            !docs/port-notes/**
        continue-on-error: true
```

`scripts/check-verification-counts.sh` is created in Task 5/6 — this step references it in advance since CI should run the full strengthened suite the doc's Done-when criterion asks for; Task 5/6's own commit will make this step pass. `markdown-lint` runs as a separate job with `continue-on-error: true`: this repo's Markdown (skill files with embedded fenced JSON/YAML examples, mid-sentence backtick spans) was not written against a linter's ruleset, so a hard-fail here would create noisy false positives on day one; it still surfaces findings in the PR UI for a human to triage, which is the "lightweight static check when the tool is available" the proposal asks for without blocking merges on an un-tuned ruleset.

- [ ] **Step 2: Validate the YAML syntax locally**

Run:
```bash
python3 -c "import yaml; yaml.safe_load(open('.github/workflows/ci.yml'))" && echo "YAML OK"
```
Expected: `YAML OK`

- [ ] **Step 3: Document pinned versions**

Add to `README.md` right after the "Verifying a change" code block (see Task 6 for the exact surrounding edit — insert this paragraph once, when doing that edit, not twice):
```markdown
CI (`.github/workflows/ci.yml`) runs this same suite on Ubuntu with Python 3.12,
plus ShellCheck and a non-blocking Markdown lint pass.
```

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/ci.yml
git commit -m "ci: run the local verification suite on push and pull_request"
```

Note: this commit's `check-verification-counts.sh` step and installer-test step will only go green once Tasks 3 and 5/6 are also committed — commit Task 4 after Tasks 3 and 5/6, or accept a red CI run on this commit alone until the branch has all tasks. Since this plan executes tasks in order and Task 4 is task 4 of 6, by the time this is pushed Task 3 is already committed; Task 5/6 lands next, so push CI to a branch/PR rather than expecting a standalone green run on `main` until the full branch merges.

---

### Task 5/6: Contract-drift detection + concrete port-hygiene fixes

**Scope note:** The proposal's P1 item asks to "move stable, machine-readable data into one canonical source where feasible" across all skills, README, and schemas. A full single-source regeneration pipeline for the ~60 prose skill files is a large, high-risk rewrite of documentation content and is out of scope for this pass. This task delivers the part of the Done-when criterion that is concrete and machine-checkable — "Automated checks detect stale references in user-facing instructions" — by building a static detector for the specific drift-prone facts the investigation found duplicated (verification command counts), and then fixing every stale reference that detector and the investigation surfaced.

**Files:**
- Create: `scripts/check-verification-counts.sh`
- Modify: `README.md` (check count, new script line, CI paragraph)
- Modify: `scripts/verify-port.sh` (header comment, now 9 checks)
- Modify: `schemas/workflow.schema.json` (stale `$id`)
- Modify: `agents/document_writer.toml` (stale `claude-sdlc` string)

- [ ] **Step 1: Confirm current counts (baseline before fixing)**

Run:
```bash
grep -cE '^section "[0-9]+\.' scripts/verify-port.sh
grep -n '# 6 structural checks' README.md
```
Expected: `8` (soon to be `9` after Task 1/2's new section 3b — recount after those tasks land) and one match on the README line claiming `6`.

- [ ] **Step 2: Write `scripts/check-verification-counts.sh`**

```bash
#!/usr/bin/env bash
# Detects drift between README.md's stated verification-suite sizes and the
# actual counts in the scripts it describes. This is the automated check the
# "contract drift" proposal calls for, scoped to the concrete facts found
# duplicated during the August 2026 review: verify-port.sh's check count and
# each test script's case count.
# Run: bash scripts/check-verification-counts.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FAILURES=0

check() {
    local label="$1" expected="$2" actual="$3"
    if [ -z "$expected" ]; then
        printf '  FAIL %-45s could not find a stated count in README.md\n' "$label"
        FAILURES=$((FAILURES + 1))
    elif [ -z "$actual" ]; then
        printf '  FAIL %-45s could not compute the actual count\n' "$label"
        FAILURES=$((FAILURES + 1))
    elif [ "$expected" = "$actual" ]; then
        printf '  ok   %-45s %s\n' "$label" "$actual"
    else
        printf '  FAIL %-45s README says %s, actual is %s\n' "$label" "$expected" "$actual"
        FAILURES=$((FAILURES + 1))
    fi
}

readme_count() {
    grep -F "$1" README.md | grep -oE '[0-9]+' | head -1
}

actual_verify_port=$(grep -cE '^section "[0-9]+\.' scripts/verify-port.sh)
check "verify-port.sh structural checks" "$(readme_count 'bash scripts/verify-port.sh')" "$actual_verify_port"

actual_hook=$(bash hooks/test-enforce-agent-model.sh 2>&1 | grep -oE '^[0-9]+ passed,' | grep -oE '^[0-9]+')
check "test-enforce-agent-model.sh tests" "$(readme_count 'test-enforce-agent-model.sh')" "$actual_hook"

actual_gitflow=$(bash scripts/test-detect-git-flow.sh 2>&1 | grep -oE '=== [0-9]+ passed' | grep -oE '[0-9]+')
check "test-detect-git-flow.sh tests" "$(readme_count 'test-detect-git-flow.sh')" "$actual_gitflow"

actual_laravel=$(bash scripts/test-laravel-boost-launcher.sh 2>&1 | grep -oE '^[0-9]+ passed,' | grep -oE '^[0-9]+')
check "test-laravel-boost-launcher.sh tests" "$(readme_count 'test-laravel-boost-launcher.sh')" "$actual_laravel"

actual_typing=$(bash scripts/test-task-typing.sh 2>&1 | grep -oE 'Passed: [0-9]+' | grep -oE '[0-9]+')
check "test-task-typing.sh tests" "$(readme_count 'test-task-typing.sh')" "$actual_typing"

echo
if [ "$FAILURES" = "0" ]; then
    echo "All documented verification counts match reality."
    exit 0
fi
printf '%d count(s) out of sync with README.md — update the "Verifying a change" block.\n' "$FAILURES"
exit 1
```

- [ ] **Step 2: Run it before fixing anything — expect it to fail on the known drift**

Run: `chmod +x scripts/check-verification-counts.sh && bash scripts/check-verification-counts.sh`
Expected: `FAIL verify-port.sh structural checks   README says 6, actual is 9` (or `8` if run before Task 1/2 land), all other lines `ok`, exit 1. This is the regression test for Step 3.

- [ ] **Step 3: Fix `README.md`'s stale check count**

Run: `grep -n '6 structural checks' README.md` to find the exact line, then replace `6 structural checks` with `9 structural checks` (or whatever `grep -cE '^section "[0-9]+\.' scripts/verify-port.sh` currently reports — recompute after Task 1/2 are committed, do not hardcode 9 blindly).

Also add two lines to the same "Verifying a change" fenced block, immediately after the `test-task-typing.sh` line:
```bash
bash scripts/test-schema-validation.sh    # workflow/stack schema validation tests
bash scripts/test-install.sh              # isolated installer end-to-end tests
bash scripts/check-verification-counts.sh # README/script count drift detector
```
And insert the CI paragraph from Task 4 Step 3 right after this code block.

- [ ] **Step 4: Fix `scripts/verify-port.sh`'s header comment**

Replace lines 4-10:
```bash
# Checks, in order:
#   1. every agents/*.toml parses and carries the required keys
#   2. every agent named in stacks/*.md has a matching role file
#   3. every skills/*/SKILL.md has name + description frontmatter
#   4. every workflows/*.yaml parses and has a phases list
#   5. hooks are executable and contain no Claude-Code-only tokens
#   6. no Claude-Code identifiers survive anywhere in the tree
```
with:
```bash
# Checks, in order:
#   1. every agents/*.toml parses and carries the required keys
#   2. every stacks/*.md frontmatter validates against schemas/stack.schema.json,
#      and every agent it names in "## Agents per phase" has a matching role file
#   3. every skills/*/SKILL.md has name + description frontmatter
#  3b. first-party command skills have no truncated code spans or duplicate step numbers
#   4. every workflows/*.yaml validates against schemas/workflow.schema.json
#   5. hooks are executable and contain no Claude-Code-only tokens
#   6. no Claude-Code identifiers survive anywhere in the tree
#   7. every skills/ directory is reachable from $SKILLS_ROOT (discovery root)
#   8. codex-sdlc hooks are registered in $CODEX_HOME/hooks.json
```

- [ ] **Step 5: Fix `schemas/workflow.schema.json`'s stale `$id`**

Replace:
```json
  "$id": "https://github.com/AratKruglik/claude-sdlc/schemas/workflow.schema.json",
```
with:
```json
  "$id": "https://github.com/AratKruglik/codex-sdlc/schemas/workflow.schema.json",
```
(Matches `schemas/stack.schema.json`'s already-correct `$id`, which points at `codex-sdlc`.)

- [ ] **Step 6: Fix `agents/document_writer.toml`'s stale template string**

Replace:
```
🤖 Generated by claude-sdlc pipeline. Telemetry: `docs/plans/{task_slug}/_telemetry.json`.
```
with:
```
🤖 Generated by codex-sdlc pipeline. Telemetry: `docs/plans/{task_slug}/_telemetry.json`.
```
Note in the commit message that `agents/*.toml` is normally generated by `scripts/convert-agents.py` from an upstream source tree not present in this repo (per `README.md`'s "generated — do not hand-edit" note); this is a direct hand-edit of the generated output because the source is unavailable, and should be re-applied if `convert-agents.py` is ever re-run against a refreshed upstream checkout.

- [ ] **Step 7: Add a port-hygiene grep check to `scripts/verify-port.sh` for this specific string class**

Section 6 ("leftover Claude Code identifiers") already greps for Claude-Code-only tokens but not for stale `claude-sdlc` self-references. Add `claude-sdlc` (case-sensitive, to avoid matching the intentional `codex-sdlc`) to the existing pattern. Replace line 127:
```bash
LEFTOVER_PATTERN='CLAUDE_PLUGIN_ROOT|CLAUDE_CODE_SUBAGENT_MODEL|\.claude/plugins/cache|subagent_type|CLAUDE\.md|claude-plugin'
```
with:
```bash
LEFTOVER_PATTERN='CLAUDE_PLUGIN_ROOT|CLAUDE_CODE_SUBAGENT_MODEL|\.claude/plugins/cache|subagent_type|CLAUDE\.md|claude-plugin|AratKruglik/claude-sdlc|Generated by claude-sdlc'
```
This deliberately does not match the bare word `claude-sdlc` (which appears legitimately in comparison tables and attribution lines per the investigation) — only the two concrete unintentional forms just fixed, so it acts as a regression guard for exactly this class of bug without producing false positives on `README.md`, `AGENTS.md`, `CHANGELOG.md`, or `references/GIT-FLOW.md`'s intentional references.

- [ ] **Step 8: Run everything and confirm green**

Run:
```bash
bash scripts/verify-port.sh
bash scripts/check-verification-counts.sh
```
Expected: both `All checks passed.` / `All documented verification counts match reality.`, both exit 0.

- [ ] **Step 9: Commit**

```bash
git add scripts/check-verification-counts.sh README.md scripts/verify-port.sh \
        schemas/workflow.schema.json agents/document_writer.toml
git commit -m "fix(hygiene): sync documented check counts, fix stale claude-sdlc references, add drift detector"
```

- [ ] **Step 10: Re-run Task 4's CI workflow validation now that its referenced scripts exist**

Run: `bash scripts/verify-port.sh && bash scripts/test-schema-validation.sh && bash hooks/test-enforce-agent-model.sh && bash scripts/test-detect-git-flow.sh && bash scripts/test-laravel-boost-launcher.sh && bash scripts/test-task-typing.sh && bash scripts/test-install.sh && bash scripts/check-verification-counts.sh && echo "ALL GREEN"`
Expected: `ALL GREEN`. This is the exact command sequence CI will run; confirming it passes locally before relying on CI is the final integration check for the whole plan.
