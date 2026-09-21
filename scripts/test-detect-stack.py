#!/usr/bin/env python3
"""Focused contract tests for detect-stack.py."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import tempfile


ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("detect_stack", ROOT / "scripts/detect-stack.py")
module = importlib.util.module_from_spec(SPEC)
assert SPEC.loader
SPEC.loader.exec_module(module)


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


with tempfile.TemporaryDirectory(prefix="codex-sdlc-detect-") as tmp:
    temp = Path(tmp)

    laravel = temp / "laravel"
    write(laravel / "composer.json", '{"require":{"laravel/framework":"^12"}}')
    result = module.detect(laravel, ROOT / "stacks", ROOT / "references/providers.json")
    assert result["active_profiles"]["backend"]["stack"] == "laravel"
    assert result["active_profiles"]["database"]["stack"] == "laravel"
    assert "laravel-plugin" in result["providers"]
    assert "php-foundation" in result["providers"]
    assert "laravel_architect" in result["agents"]
    assert "sdlc-php-conventions" in result["skills"]

    inertia = temp / "inertia"
    write(inertia / "composer.json", '{"require":{"laravel/framework":"^12"}}')
    write(inertia / "package.json", '{"dependencies":{"@inertiajs/vue3":"^2"}}')
    result = module.detect(inertia, ROOT / "stacks", ROOT / "references/providers.json")
    assert result["active_profiles"]["backend"]["stack"] == "laravel"
    assert result["active_profiles"]["frontend"]["stack"] == "inertia-vue"
    assert "vue-plugin" in result["providers"]

    tie_root = temp / "ties"
    profile = "---\nstack: {name}\npriority: 100\naspects: [backend]\ndetect:\n  any: ['*']\nsource_plugin: sdlc\n---\n"
    write(tie_root / "a.md", profile.format(name="alpha"))
    write(tie_root / "b.md", profile.format(name="beta"))
    result = module.detect(temp, tie_root, ROOT / "references/providers.json")
    assert result["active_profiles"]["backend"] is None
    assert result["aspect_ties"]["backend"] == ["alpha", "beta"]

    result = module.detect(temp, ROOT / "stacks", ROOT / "references/providers.json", "react")
    assert result["primary_profile"]["stack"] == "react"
    json.dumps(result)

    original_yaml = module.yaml
    try:
        module.yaml = None
        fallback = module.frontmatter(ROOT / "stacks" / "nextjs.md")
        assert fallback["stack"] == "nextjs"
        assert fallback["aspects"] == ["backend", "frontend"]
        assert fallback["detect"]["all"][1]["file_contains"]["pattern"] == '"next"\\s*:'
        vanilla = module.frontmatter(ROOT / "stacks" / "vanilla.md")
        assert vanilla["detect"] == {"any": ["*"]}
    finally:
        module.yaml = original_yaml

print("detect-stack: all contract tests passed")
