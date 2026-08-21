#!/usr/bin/env python3
"""Merge codex-sdlc hook entries into an existing Codex hooks.json.

Codex reads a single $CODEX_HOME/hooks.json, and other tools install themselves
there too. Overwriting it breaks them; refusing to touch it leaves this pipeline
without model enforcement or phase telemetry while the install still reports
success. So: merge, and make our entries identifiable so a re-run replaces them
instead of duplicating.

Ours are tagged with a marker key. Anything without the marker is left exactly
as-is, including its position in the event array.

Stdlib only. Python 3.9+.

Usage:
    merge-hooks.py --ours hooks/hooks.json --into ~/.codex/hooks.json --sdlc-home /path
    merge-hooks.py --into ~/.codex/hooks.json --remove          # uninstall our entries
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

MARKER = "_codex_sdlc"


def strip_ours(doc: dict) -> tuple[dict, int]:
    removed = 0
    hooks = doc.get("hooks", {})
    for event, groups in list(hooks.items()):
        kept = [g for g in groups if not g.get(MARKER)]
        removed += len(groups) - len(kept)
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]
    return doc, removed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--into", required=True, type=Path)
    ap.add_argument("--ours", type=Path)
    ap.add_argument("--sdlc-home", default="")
    ap.add_argument("--remove", action="store_true")
    args = ap.parse_args()

    target: Path = args.into
    existing: dict = {"hooks": {}}
    if target.exists():
        try:
            existing = json.loads(target.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            print(f"error: {target} is not valid JSON ({exc}); refusing to touch it",
                  file=sys.stderr)
            return 1
        shutil.copy2(target, target.with_suffix(".json.bak"))
    existing.setdefault("hooks", {})

    existing, removed = strip_ours(existing)

    if args.remove:
        target.write_text(json.dumps(existing, indent=2) + "\n", encoding="utf-8")
        print(f"removed {removed} codex-sdlc hook group(s) from {target}")
        return 0

    if not args.ours:
        print("error: --ours is required unless --remove is given", file=sys.stderr)
        return 1

    ours = json.loads(args.ours.read_text(encoding="utf-8").replace(
        "__SDLC_HOME__", str(args.sdlc_home)))

    added = 0
    foreign = 0
    for event, groups in ours.get("hooks", {}).items():
        bucket = existing["hooks"].setdefault(event, [])
        foreign += len(bucket)
        for g in groups:
            g = dict(g)
            g[MARKER] = True
            bucket.append(g)
            added += 1

    target.write_text(json.dumps(existing, indent=2) + "\n", encoding="utf-8")
    print(f"merged {added} codex-sdlc hook group(s) into {target} "
          f"(replaced {removed}, preserved {foreign} third-party)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
