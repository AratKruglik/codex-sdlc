#!/usr/bin/env python3
"""Contract tests for the Codex runtime dependency resolver."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import tempfile


ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("preflight", ROOT / "scripts" / "check-runtime-dependencies.py")
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader
SPEC.loader.exec_module(MODULE)


def main() -> None:
    declarations = {
        "dependencies": [
            {"name": "enabled", "skills_used": ["alpha"], "policy": "warn"},
            {"name": "standalone", "skills_used": ["beta"], "policy": "warn"},
            {"name": "missing", "skills_used": ["gamma"], "policy": "warn"},
        ]
    }
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        codex_home = root / "codex"
        agents = root / "agents"
        snapshot = codex_home / "plugins/cache/market/enabled/1.0.0"
        (snapshot / "skills/alpha").mkdir(parents=True)
        (snapshot / "skills/alpha/SKILL.md").write_text("# alpha\n")
        (agents / "beta").mkdir(parents=True)
        (agents / "beta/SKILL.md").write_text("# beta\n")
        installed = [{"name": "enabled", "marketplaceName": "market", "version": "1.0.0",
                      "installed": True, "enabled": True, "source": {"source": "git"}}]
        result = MODULE.resolve(declarations, installed, codex_home, agents, None)
        assert result["results"]["enabled"]["source"] == "codex-plugin"
        assert result["results"]["enabled"]["version_satisfied"] is True
        assert result["results"]["standalone"]["source"] == "standalone-skills"
        assert result["results"]["missing"]["missing_skills"] == ["gamma"]
        assert result["all_satisfied"] is False
        json.dumps(result)
        assert MODULE.version_satisfies("0.9.0", ">=1.0.0") is False
        assert MODULE.version_satisfies("local", ">=1.0.0") is None
    print("runtime-dependencies: all contract tests passed")


if __name__ == "__main__":
    main()
