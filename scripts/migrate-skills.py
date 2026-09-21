#!/usr/bin/env python3
"""Migrate convention skills from the upstream claude-sdlc tree into codex-sdlc.

Reads:  <src>/plugins/*/skills/*/SKILL.md
Writes: <out>/skills/<prefixed-name>/

Naming (ADR-09): Codex has one flat skill namespace and no `plugin:skill` form, so
every skill gets an `sdlc-` prefix. When two plugins ship a skill of the same name
with different content, the `*-foundation` copy keeps the plain prefixed name and the
stack-specific copies are further qualified: `sdlc-<stack>-<skill>`.

⚠️ PROTECTED NAMES. `pipeline-orchestrator`, `batch-pipeline` and
`architect-conventions` also exist in the upstream `plugins/sdlc/skills/` tree, but
their codex-sdlc versions are HAND-PORTED, not generated. A naive glob-and-copy
restores the upstream copy over the ported one and every structural check stays
green, because the file is still present and still valid. This actually happened
during the port (see docs/port-notes/e2e-results.md, deviation 3). This script
refuses to write them.

Stdlib only. Python 3.9+.

Usage:
    python3 migrate-skills.py --src /path/to/claude-sdlc --out /path/to/codex-sdlc
    python3 migrate-skills.py --src . --out ../codex-sdlc --dry-run
"""

from __future__ import annotations

import argparse
import collections
import re
import shutil
import sys
from pathlib import Path

# Hand-ported skills. Never regenerate these from upstream.
PROTECTED = {"pipeline-orchestrator", "batch-pipeline", "architect-conventions",
             "sdlc-architect-conventions"}


def build_name_map(sources: list[Path]) -> dict[Path, str]:
    owners = collections.defaultdict(list)
    for s in sources:
        owners[s.parent.name].append(s.parents[2].name)
    contested = {n for n, o in owners.items() if len(o) > 1}

    mapping: dict[Path, str] = {}
    for s in sources:
        skill, plugin = s.parent.name, s.parents[2].name
        if skill in contested and not plugin.endswith("-foundation"):
            stack = plugin[: -len("-plugin")] if plugin.endswith("-plugin") else plugin
            mapping[s] = f"sdlc-{stack}-{skill}"
        else:
            mapping[s] = f"sdlc-{skill}"
    return mapping


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--src", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    src_root = args.src.resolve()
    out_root = args.out.resolve()

    sources = sorted(src_root.glob("plugins/*/skills/*/SKILL.md"))
    if not sources:
        print(f"error: no skills under {src_root}/plugins/*/skills/", file=sys.stderr)
        return 1

    mapping = build_name_map(sources)
    written = skipped = 0

    for s in sources:
        if s.parent.name in PROTECTED:
            print(f"PROTECTED {s.parent.name}: hand-ported, refusing to overwrite")
            skipped += 1
            continue

        name = mapping[s]
        dest = out_root / "skills" / name

        text = s.read_text(encoding="utf-8")
        text = text.replace("CLAUDE.md", "AGENTS.md")  # port-ok: upstream source token
        text = text.replace("architect-conventions", "sdlc-architect-conventions")
        text = text.replace("sdlc-sdlc-architect-conventions", "sdlc-architect-conventions")
        # The frontmatter name must equal the directory name or `$name` invocation fails.
        text = re.sub(r"^name:.*$", f"name: {name}", text, count=1, flags=re.M)
        # Claude path activation is not a Codex contract. Keep the paths as scope
        # guidance and use Codex invocation metadata for explicit pipeline loading.
        text = re.sub(r'^user-invocable:.*\n', '', text, flags=re.M)

        if args.dry_run:
            print(f"would write skills/{name}/SKILL.md")
        else:
            dest.mkdir(parents=True, exist_ok=True)
            (dest / "SKILL.md").write_text(text, encoding="utf-8")
            (dest / 'agents').mkdir(exist_ok=True)
            (dest / 'agents/openai.yaml').write_text(
                'policy:\n  allow_implicit_invocation: false\n', encoding='utf-8')
            for extra in s.parent.iterdir():
                if extra.name == "SKILL.md":
                    continue
                target = dest / extra.name
                if extra.is_dir():
                    shutil.copytree(extra, target, dirs_exist_ok=True)
                else:
                    shutil.copy2(extra, target)
            print(f"wrote skills/{name}/SKILL.md")
        written += 1

    print(f"\n{written} skill(s) migrated, {skipped} protected skill(s) left untouched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
