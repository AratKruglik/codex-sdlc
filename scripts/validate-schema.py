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
