#!/usr/bin/env bash
# Validates every declarative artefact in the Codex SDLC marketplace:
#   - plugins/*/stack.md frontmatter          -> schemas/stack.schema.json
#   - plugins/*/.codex-plugin/plugin.json     -> schemas/plugin.schema.json
#   - plugins/sdlc/workflows/*.yaml           -> schemas/workflow.schema.json
#   - .agents/plugins/marketplace.json        -> Codex marketplace contract
#   - plugins/*/agents/*.toml                 -> valid TOML + required Codex fields
#   - plugins/sdlc/references/sdlc-safety.rules -> codex execpolicy check (when codex installed)
set -uo pipefail

# shellcheck source=scripts/ci/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

require_tool jq "Install with: brew install jq | apt-get install jq"
require_tool python3 "Install Python 3.11+ (stdlib tomllib + pyyaml)."

# Validate .agents/plugins/marketplace.json
MARKETPLACE="$REPO_ROOT/.agents/plugins/marketplace.json"
if jq -e '.name and .interface.displayName and (.plugins | type == "array") and (all(.plugins[]; .name and .source.source == "local" and (.source.path | startswith("./plugins/")) and (.policy.installation | IN("AVAILABLE","INSTALLED_BY_DEFAULT","NOT_AVAILABLE")) and (.policy.authentication | IN("ON_INSTALL","ON_USE")) and .category))' "$MARKETPLACE" >/dev/null 2>&1; then
    count=$(jq '.plugins | length' "$MARKETPLACE")
    report ok "marketplace.json: $count plugins valid against Codex marketplace contract"
else
    report fail "marketplace.json: missing or invalid Codex marketplace fields"
fi

# Validate plugin manifests, skills frontmatter, and agent TOML files with Python
python3 - "$REPO_ROOT" <<'PY'
import json, pathlib, re, sys, tomllib, yaml

repo = pathlib.Path(sys.argv[1])
errors = []

plugin_count = 0
for pdir in sorted((repo / "plugins").iterdir()):
    if not pdir.is_dir():
        continue
    plugin_count += 1
    mf = pdir / ".codex-plugin" / "plugin.json"
    if not mf.is_file():
        errors.append(f"{pdir.name}: missing .codex-plugin/plugin.json")
        continue
    try:
        data = json.loads(mf.read_text(encoding="utf-8"))
    except Exception as e:
        errors.append(f"{pdir.name}: invalid JSON ({e})")
        continue
    if data.get("name") != pdir.name:
        errors.append(f"{pdir.name}: plugin.json name mismatch ({data.get('name')})")
    if "hooks" in data:
        errors.append(f"{pdir.name}: plugin.json must not contain unsupported `hooks` key (Codex auto-discovers hooks/hooks.json)")
    for req in ("name", "version", "description", "author", "interface"):
        if req not in data:
            errors.append(f"{pdir.name}: missing required field `{req}`")
    # Validate skills
    sdir = pdir / "skills"
    if sdir.is_dir():
        for sd in sorted(sdir.iterdir()):
            if not sd.is_dir() or sd.name.startswith("."):
                continue
            smd = sd / "SKILL.md"
            if not smd.is_file():
                errors.append(f"{pdir.name}/skills/{sd.name}: missing SKILL.md")
                continue
            txt = smd.read_text(encoding="utf-8")
            if not txt.startswith("---\n") or "\n---" not in txt[4:]:
                errors.append(f"{pdir.name}/skills/{sd.name}: missing YAML frontmatter")
                continue
            fm = yaml.safe_load(txt[4:txt.find("\n---", 4)]) or {}
            if not fm.get("name") or not fm.get("description"):
                errors.append(f"{pdir.name}/skills/{sd.name}: frontmatter requires name and description")
            if fm.get("disable-model-invocation") not in (None, False):
                errors.append(f"{pdir.name}/skills/{sd.name}: disable-model-invocation must be omitted (use agents/openai.yaml policy.allow_implicit_invocation: false)")

agent_count = 0
for tf in sorted((repo / "plugins").glob("*/agents/*.toml")):
    agent_count += 1
    try:
        t = tomllib.loads(tf.read_text(encoding="utf-8"))
    except Exception as e:
        errors.append(f"{tf.relative_to(repo)}: invalid TOML ({e})")
        continue
    for req in ("name", "description", "developer_instructions"):
        if not isinstance(t.get(req), str) or not t[req].strip():
            errors.append(f"{tf.relative_to(repo)}: missing required TOML field `{req}`")

stack_count = 0
for sf in sorted((repo / "plugins").glob("*/stack.md")):
    stack_count += 1
    txt = sf.read_text(encoding="utf-8")
    if not txt.startswith("---\n") or "\n---" not in txt[4:]:
        errors.append(f"{sf.relative_to(repo)}: missing YAML frontmatter")
        continue
    fm = yaml.safe_load(txt[4:txt.find("\n---", 4)]) or {}
    for req in ("stack", "priority", "detect"):
        if req not in fm:
            errors.append(f"{sf.relative_to(repo)}: missing required field `{req}`")

wf_count = 0
for wf in sorted((repo / "plugins/sdlc/workflows").glob("*.yaml")):
    wf_count += 1
    try:
        d = yaml.safe_load(wf.read_text(encoding="utf-8"))
        if not isinstance(d, dict) or not d.get("name") or not d.get("phases"):
            errors.append(f"{wf.relative_to(repo)}: missing name or phases")
    except Exception as e:
        errors.append(f"{wf.relative_to(repo)}: invalid YAML ({e})")

if errors:
    for e in errors:
        print(f"ERR: {e}", file=sys.stderr)
    sys.exit(1)
print(f"OK: {plugin_count} plugin manifests, {agent_count} agent TOMLs, {stack_count} stack profiles, {wf_count} workflows valid")
PY
if [ $? -eq 0 ]; then
    report ok "plugin manifests, skills, agent TOMLs, stack profiles, and workflows valid"
else
    report fail "schema/manifest validation failed"
fi

# Validate Starlark safety rules if codex CLI is installed
RULES="$REPO_ROOT/plugins/sdlc/references/sdlc-safety.rules"
if command -v codex >/dev/null 2>&1; then
    if codex execpolicy check --rules "$RULES" -- git push --force origin main >/dev/null 2>&1; then
        report ok "sdlc-safety.rules: verified with codex execpolicy check"
    else
        report fail "sdlc-safety.rules: failed codex execpolicy check"
    fi
fi

summary "validate-schemas"
