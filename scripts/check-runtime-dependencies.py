#!/usr/bin/env python3
"""Resolve optional SDLC runtime dependencies against the Codex plugin inventory.

The Codex CLI is the authority for installed/enabled plugins. Skill files are
checked in the installed snapshot when it is addressable, then in the shared
Codex/Agents skill roots so standalone skill installations remain usable. Every
failure becomes structured `unknown`/`missing` output; this helper never installs
anything and never blocks the pipeline by crashing.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
from typing import Any
import re


ROOT = Path(__file__).resolve().parent.parent


def read_object(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def plugin_inventory(path: Path | None) -> tuple[list[dict[str, Any]], str | None]:
    if path:
        value = read_object(path)
        return value.get("installed", []) if isinstance(value.get("installed"), list) else [], None
    try:
        completed = subprocess.run(
            ["codex", "plugin", "list", "--json"],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=20,
            check=False,
        )
        if completed.returncode != 0:
            return [], f"codex plugin list exited {completed.returncode}"
        value = json.loads(completed.stdout)
        installed = value.get("installed", []) if isinstance(value, dict) else []
        return installed if isinstance(installed, list) else [], None
    except (OSError, subprocess.TimeoutExpired, json.JSONDecodeError) as exc:
        return [], str(exc)


def snapshot_roots(plugin: dict[str, Any], codex_home: Path) -> list[Path]:
    roots: list[Path] = []
    source = plugin.get("source")
    if isinstance(source, dict) and isinstance(source.get("path"), str):
        roots.append(Path(source["path"]))
    marketplace = plugin.get("marketplaceName")
    name = plugin.get("name")
    version = plugin.get("version")
    if all(isinstance(item, str) and item for item in (marketplace, name, version)):
        roots.append(codex_home / "plugins" / "cache" / marketplace / name / version)
    return roots


def skill_exists(skill: str, plugin: dict[str, Any] | None, codex_home: Path,
                 agents_skills: Path) -> bool:
    candidates = [codex_home / "skills" / skill / "SKILL.md", agents_skills / skill / "SKILL.md"]
    if plugin:
        candidates.extend(root / "skills" / skill / "SKILL.md" for root in snapshot_roots(plugin, codex_home))
    return any(path.is_file() for path in candidates)


def version_satisfies(installed: Any, required: Any) -> bool | None:
    """Check the simple exact/>= constraints used by this repository.

    Local or non-numeric plugin versions are intentionally unknown rather than
    failed: Codex can install development snapshots without a semantic version.
    """
    if not isinstance(required, str) or not required:
        return True
    if not isinstance(installed, str):
        return None
    match = re.fullmatch(r"(>=)?\s*(\d+(?:\.\d+){0,2})", required)
    actual = re.fullmatch(r"v?(\d+(?:\.\d+){0,2})(?:[-+].*)?", installed)
    if not match or not actual:
        return None
    want = tuple(int(part) for part in match.group(2).split("."))
    got = tuple(int(part) for part in actual.group(1).split("."))
    length = max(len(want), len(got))
    want += (0,) * (length - len(want))
    got += (0,) * (length - len(got))
    return got >= want if match.group(1) else got == want


def resolve(declarations: dict[str, Any], installed: list[dict[str, Any]],
            codex_home: Path, agents_skills: Path, inventory_error: str | None) -> dict[str, Any]:
    enabled = {
        str(item.get("name")): item
        for item in installed
        if isinstance(item, dict) and item.get("installed") is True and item.get("enabled") is True
    }
    rows: dict[str, Any] = {}
    for dependency in declarations.get("dependencies", []):
        if not isinstance(dependency, dict) or not isinstance(dependency.get("name"), str):
            continue
        name = dependency["name"]
        plugin = enabled.get(name)
        skills = [str(item) for item in dependency.get("skills_used", [])]
        missing = [skill for skill in skills if not skill_exists(skill, plugin, codex_home, agents_skills)]
        version_ok = version_satisfies(plugin.get("version") if plugin else None, dependency.get("version"))
        available = not missing and (plugin is not None or bool(skills)) and version_ok is not False
        rows[name] = {
            "status": "available" if available else "missing",
            "plugin_enabled": plugin is not None,
            "installed_version": plugin.get("version") if plugin else None,
            "required_version": dependency.get("version"),
            "version_satisfied": version_ok,
            "missing_skills": missing,
            "policy": dependency.get("policy", "graceful-degrade"),
            "install_command": dependency.get("install_command", []),
            "fallback_note": dependency.get("fallback_note"),
            "source": "codex-plugin" if plugin is not None else ("standalone-skills" if available else "unavailable"),
        }
    return {
        "schema_version": 1,
        "checked_at": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "inventory_source": "codex plugin list --json",
        "inventory_error": inventory_error,
        "results": rows,
        "all_satisfied": all(row["status"] == "available" for row in rows.values()),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--declarations", type=Path, default=ROOT / "runtime-dependencies.json")
    parser.add_argument("--plugin-list-json", type=Path, help="test/diagnostic inventory instead of invoking Codex")
    parser.add_argument("--codex-home", type=Path, default=Path(os.environ.get("CODEX_HOME", Path.home() / ".codex")))
    parser.add_argument("--agents-skills-root", type=Path, default=Path.home() / ".agents" / "skills")
    parser.add_argument("--write-cache", action="store_true")
    parser.add_argument("--cache-file", type=Path)
    args = parser.parse_args()

    declarations = read_object(args.declarations)
    installed, error = plugin_inventory(args.plugin_list_json)
    result = resolve(declarations, installed, args.codex_home, args.agents_skills_root, error)
    if args.write_cache:
        cache = args.cache_file or Path(os.environ.get("PLUGIN_DATA", args.codex_home / "codex-sdlc-data")) / "deps-preflight.json"
        try:
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
            result["cache_file"] = str(cache)
        except OSError as exc:
            result["cache_error"] = str(exc)
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
