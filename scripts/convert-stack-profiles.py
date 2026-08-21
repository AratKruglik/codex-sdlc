#!/usr/bin/env python3
"""Copy Claude Code stack profiles into the Codex stack registry and rewrite
agent names to the underscore form used by Codex agent role files.

Reads:  <src>/plugins/*/stack.md
Writes: <out>/stacks/<stack>.md

The frontmatter contract (stack / priority / aspects / detect) is unchanged —
it is read by our own orchestrator skill, not by the host, so it ports as-is.
Only two things are rewritten:

  1. agent identifiers  `laravel-architect` -> `laravel_architect`
     (Codex agent role `name` keys are the spawn identifier; dashes are legal
     but the converter normalises so profiles and role files cannot drift.)
  2. a generated `source_plugin:` key, so /sdlc:list-stacks can still report
     which plugin a profile came from now that there is no plugin cache path.

Stdlib only. Python 3.9+.

Usage:
    python3 convert-stack-profiles.py --src . --out ../codex-sdlc
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# Phase keys whose values are agent names (possibly per-aspect maps).
# Phase / aspect keys appear both as YAML list items ("- qa: qa-engineer") and as
# plain mapping keys inside fenced yaml blocks ("  backend: laravel-architect").
# The leading dash is therefore optional; the fixed key list is what keeps this
# from rewriting unrelated YAML.
_PHASE_KEYS = (
    "business_analysis|development|database|qa|security|documentation"
    "|testing|infra|messaging|backend|frontend"
)
AGENT_LINE = re.compile(
    r"^(\s*(?:-\s*)?(?:" + _PHASE_KEYS + r")\s*:\s*)"
    r"([A-Za-z0-9_-]+)(\s*(?:#.*)?)$"
)
EXTRA_PHASE_AGENT = re.compile(r"^(\s*(?:-\s*)?agent\s*:\s*)([A-Za-z0-9_-]+)(\s*(?:#.*)?)$")


def rewrite_agent_names(text: str) -> tuple[str, int]:
    out_lines = []
    count = 0
    for line in text.split("\n"):
        m = AGENT_LINE.match(line) or EXTRA_PHASE_AGENT.match(line)
        if m:
            canonical = m.group(2).replace("-", "_")
            if canonical != m.group(2):
                count += 1
            out_lines.append(f"{m.group(1)}{canonical}{m.group(3)}")
        else:
            out_lines.append(line)
    return "\n".join(out_lines), count


def inject_source_plugin(text: str, plugin: str) -> str:
    if not text.startswith("---"):
        raise SystemExit("stack.md does not start with frontmatter")
    end = text.find("\n---", 3)
    if end == -1:
        raise SystemExit("unterminated frontmatter")
    fm = text[3:end]
    if re.search(r"^source_plugin:", fm, re.M):
        return text
    fm = fm.rstrip("\n") + f"\nsource_plugin: {plugin}\n"
    return "---" + fm + text[end + 1 :]


def stack_name(text: str) -> str:
    m = re.search(r"^stack:\s*(\S+)", text, re.M)
    if not m:
        raise SystemExit("stack.md frontmatter has no `stack:` key")
    return m.group(1)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--src", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    src_root = args.src.resolve()
    out_dir = args.out.resolve() / "stacks"

    profiles = sorted(src_root.glob("plugins/*/stack.md"))
    if not profiles:
        print(f"error: no stack.md under {src_root}/plugins/*/", file=sys.stderr)
        return 1

    if not args.dry_run:
        out_dir.mkdir(parents=True, exist_ok=True)

    total_rewrites = 0
    for path in profiles:
        plugin = path.parent.name
        text = path.read_text(encoding="utf-8")
        name = stack_name(text)
        text = inject_source_plugin(text, plugin)
        text, n = rewrite_agent_names(text)
        total_rewrites += n
        target = out_dir / f"{name}.md"
        if args.dry_run:
            print(f"would write {target} (from {plugin}, {n} agent name(s) rewritten)")
        else:
            target.write_text(text, encoding="utf-8")
            print(f"wrote stacks/{name}.md (from {plugin}, {n} agent name(s) rewritten)")

    print(f"\n{len(profiles)} profile(s), {total_rewrites} agent name(s) normalised")
    return 0


if __name__ == "__main__":
    sys.exit(main())
