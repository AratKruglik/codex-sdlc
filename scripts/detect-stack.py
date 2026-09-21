#!/usr/bin/env python3
"""Detect Codex SDLC stack providers and compose their dependency closure.

The detector is deliberately independent of Codex's skill catalog. A catalog can
be truncated, while the stack decision must remain deterministic. Profiles come
from this distribution's ``stacks/`` directory or another explicitly supplied
root. The result is JSON so skills, hooks, CI and humans all consume one contract.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys
from typing import Any

try:
    import yaml
except ImportError:  # pragma: no cover - exercised by the CLI failure path
    yaml = None


ASPECTS = ("backend", "frontend", "database", "infra", "testing", "messaging")
ROOT = Path(__file__).resolve().parent.parent


def frontmatter(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    if not text.startswith("---\n"):
        raise ValueError("no frontmatter block")
    try:
        block = text.split("---\n", 2)[1]
    except IndexError as exc:
        raise ValueError("unterminated frontmatter block") from exc
    value = yaml.safe_load(block) if yaml is not None else parse_frontmatter_subset(block)
    if not isinstance(value, dict):
        raise ValueError("frontmatter is not a mapping")
    return value


def scalar(raw: str) -> str:
    raw = raw.strip()
    if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in "\"'":
        return raw[1:-1]
    return raw


def parse_frontmatter_subset(block: str) -> dict[str, Any]:
    """Parse the deliberately small stack-profile YAML subset without PyYAML."""
    result: dict[str, Any] = {}
    lines = block.splitlines()
    for key in ("stack", "source_plugin"):
        match = re.search(rf"^{key}:\s*(.+)$", block, re.MULTILINE)
        if match:
            result[key] = scalar(match.group(1))
    priority = re.search(r"^priority:\s*(-?\d+)\s*$", block, re.MULTILINE)
    if priority:
        result["priority"] = int(priority.group(1))
    aspects = re.search(r"^aspects:\s*\[([^]]*)\]\s*$", block, re.MULTILINE)
    if aspects:
        result["aspects"] = [scalar(part) for part in aspects.group(1).split(",") if part.strip()]

    mode_index = None
    mode = None
    inline = None
    for index, line in enumerate(lines):
        match = re.match(r"^  (any|all):(?:\s*\[(.*)\])?\s*$", line)
        if match:
            mode_index, mode, inline = index, match.group(1), match.group(2)
            break
    if mode is None:
        return result
    if inline is not None:
        result["detect"] = {mode: [scalar(part) for part in inline.split(",") if part.strip()]}
        return result

    rules: list[dict[str, Any]] = []
    index = mode_index + 1
    while index < len(lines):
        line = lines[index]
        exists = re.match(r"^    - file_exists:\s*(.+)$", line)
        contains = re.match(r"^    - file_contains:\s*$", line)
        if exists:
            rules.append({"file_exists": scalar(exists.group(1))})
            index += 1
            continue
        if contains:
            item: dict[str, str] = {}
            index += 1
            while index < len(lines):
                nested = re.match(r"^        (path|pattern):\s*(.+)$", lines[index])
                if not nested:
                    break
                item[nested.group(1)] = scalar(nested.group(2))
                index += 1
            if set(item) != {"path", "pattern"}:
                raise ValueError("file_contains requires path and pattern")
            rules.append({"file_contains": item})
            continue
        if line and not line.startswith(" "):
            break
        if line.strip():
            raise ValueError(f"unsupported stack frontmatter: {line.strip()}")
        index += 1
    result["detect"] = {mode: rules}
    return result


def matching_paths(repo: Path, pattern: str) -> list[Path]:
    if any(char in pattern for char in "*?["):
        return sorted(path for path in repo.glob(pattern) if path.is_file())
    path = repo / pattern
    return [path] if path.is_file() else []


def rule_matches(repo: Path, rule: Any) -> bool:
    if rule == "*":
        return True
    if not isinstance(rule, dict):
        return False
    if "file_exists" in rule:
        return bool(matching_paths(repo, str(rule["file_exists"])))
    contains = rule.get("file_contains")
    if not isinstance(contains, dict):
        return False
    try:
        pattern = re.compile(str(contains["pattern"]), re.MULTILINE)
    except (KeyError, re.error):
        return False
    return any(pattern.search(path.read_text(encoding="utf-8", errors="ignore"))
               for path in matching_paths(repo, str(contains.get("path", ""))))


def profile_matches(repo: Path, profile: dict[str, Any]) -> bool:
    detect = profile.get("detect")
    if not isinstance(detect, dict):
        return False
    if "all" in detect:
        rules = detect["all"]
        return isinstance(rules, list) and bool(rules) and all(rule_matches(repo, r) for r in rules)
    rules = detect.get("any")
    return isinstance(rules, list) and bool(rules) and any(rule_matches(repo, r) for r in rules)


def load_providers(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    providers = value.get("providers", {})
    return providers if isinstance(providers, dict) else {}


def dependency_closure(names: set[str], providers: dict[str, Any]) -> tuple[list[str], list[str]]:
    resolved: set[str] = set()
    missing: set[str] = set()

    def visit(name: str) -> None:
        if name in resolved:
            return
        provider = providers.get(name)
        if not isinstance(provider, dict):
            missing.add(name)
            return
        resolved.add(name)
        for dependency in provider.get("dependencies", []):
            visit(str(dependency))

    for name in sorted(names):
        visit(name)
    return sorted(resolved), sorted(missing)


def cache_fingerprint(repo: Path, profile_files: list[Path], providers_file: Path) -> str:
    digest = hashlib.sha256(str(repo.resolve()).encode())
    for path in sorted(profile_files + [providers_file]):
        digest.update(str(path.resolve()).encode())
        try:
            digest.update(path.read_bytes())
        except OSError:
            digest.update(b"<missing>")
    return digest.hexdigest()


def detect(repo: Path, profiles_root: Path, providers_file: Path,
           forced_stack: str | None = None) -> dict[str, Any]:
    profile_files = sorted(profiles_root.rglob("*.md"))
    matched: list[dict[str, Any]] = []
    errors: list[dict[str, str]] = []
    seen: set[tuple[str, tuple[str, ...], int]] = set()

    for path in profile_files:
        try:
            profile = frontmatter(path)
            stack = str(profile["stack"])
            priority = int(profile.get("priority", 0))
            aspects = tuple(str(item) for item in profile.get("aspects", []))
            unknown = sorted(set(aspects) - set(ASPECTS))
            if unknown:
                raise ValueError(f"unknown aspects: {', '.join(unknown)}")
            signature = (stack, aspects, priority)
            if signature in seen:
                continue
            seen.add(signature)
            is_match = stack == forced_stack if forced_stack else profile_matches(repo, profile)
            if is_match:
                matched.append({
                    "stack": stack,
                    "priority": priority,
                    "aspects": list(aspects),
                    "source_plugin": profile.get("source_plugin"),
                    "source": str(path),
                })
        except (OSError, KeyError, TypeError, ValueError) as exc:
            errors.append({"source": str(path), "reason": str(exc)})

    if forced_stack and not any(p["stack"] == forced_stack for p in matched):
        errors.append({"source": "--stack", "reason": f"unknown stack override: {forced_stack}"})

    active: dict[str, dict[str, Any] | None] = {aspect: None for aspect in ASPECTS}
    ties: dict[str, list[str]] = {}
    for aspect in ASPECTS:
        candidates = [p for p in matched if aspect in p["aspects"]]
        if not candidates:
            continue
        top = max(int(p["priority"]) for p in candidates)
        winners = sorted((p for p in candidates if p["priority"] == top), key=lambda p: p["stack"])
        if len(winners) > 1:
            ties[aspect] = [p["stack"] for p in winners]
        else:
            active[aspect] = winners[0]

    ranked = sorted(matched, key=lambda p: (-int(p["priority"]), p["stack"]))
    primary = ranked[0] if ranked else None
    selected_plugins = {
        str(profile["source_plugin"])
        for profile in active.values()
        if profile and profile.get("source_plugin")
    }
    providers = load_providers(providers_file)
    closure, missing = dependency_closure(selected_plugins | {"sdlc"}, providers)
    agents = sorted({
        str(agent)
        for name in closure
        for agent in providers.get(name, {}).get("agents", [])
    })
    skills = sorted({
        str(skill)
        for name in closure
        for skill in providers.get(name, {}).get("skills", [])
    })

    fingerprint = cache_fingerprint(repo, profile_files, providers_file)
    return {
        "schema_version": 2,
        "repo": str(repo.resolve()),
        "fingerprint": fingerprint,
        "primary_profile": primary,
        "active_profiles": active,
        "aspect_ties": ties,
        "matched_profiles": ranked,
        "providers": closure,
        "missing_providers": missing,
        "agents": agents,
        "skills": skills,
        "profiles_scanned": len(profile_files),
        "parse_errors": errors,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--profiles-root", type=Path, default=ROOT / "stacks")
    parser.add_argument("--providers", type=Path, default=ROOT / "references/providers.json")
    parser.add_argument("--stack", help="force one profile by stack name")
    parser.add_argument("--write-cache", action="store_true")
    parser.add_argument("--cache-dir", type=Path)
    args = parser.parse_args()

    result = detect(args.repo, args.profiles_root, args.providers, args.stack)
    if args.write_cache:
        cache_dir = args.cache_dir or Path(
            os.environ.get("PLUGIN_DATA", Path.home() / ".codex" / "codex-sdlc-data")
        ) / "stack-cache"
        cache_dir.mkdir(parents=True, exist_ok=True)
        cache_file = cache_dir / f"{result['fingerprint'][:20]}.json"
        cache_file.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
        result["cache_file"] = str(cache_file)
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
