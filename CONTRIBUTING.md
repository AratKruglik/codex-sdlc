# Contributing a Stack Plugin to `codex-sdlc`

`codex-sdlc` uses the **Stack Provider Pattern**: adding support for a new framework never requires modifying `plugins/sdlc/`.

## 1. Plugin Directory Layout

```text
plugins/<stack>-plugin/
├── .codex-plugin/
│   └── plugin.json              # Strict Codex manifest (no `hooks` key!)
├── stack.md                     # Auto-detection rules, priority, aspects, agents, post-checks
├── agents/
│   └── <stack>-architect.toml   # Codex custom agent TOML (# sdlc:* routing headers)
├── skills/
│   └── <stack>-conventions/
│       └── SKILL.md             # YAML frontmatter with `name` + `description`
├── hooks/
│   └── hooks.json               # Auto-discovered by Codex (apply_patch|Edit|Write + SubagentStop)
├── security-patterns.yaml       # Stack-specific security rules for $sdlc:security-init
├── runtime-dependencies.json    # Optional external dependencies
└── README.md
```

## 2. Manifest Contract (`.codex-plugin/plugin.json`)

- `name` must match the folder name (kebab-case).
- `version` must be strict semver (e.g. `"3.0.0"`).
- Include `author`, `interface` (`displayName`, `shortDescription`, `longDescription`, `developerName`, `category`, `capabilities`, `defaultPrompt`), and `skills: "./skills/"` (only when `skills/` contains at least one `SKILL.md`).
- **Do not** include a `hooks` key inside `.codex-plugin/plugin.json` — Codex auto-discovers `hooks/hooks.json` from the plugin root, and OpenAI's plugin validator rejects unknown manifest keys.

## 3. Agent TOML Contract (`agents/*.toml`)

- **Two-tier development architects** omit bare `model` and `model_reasoning_effort` and declare routing headers so `spawn_agent` + `enforce-agent-model.sh` vary both across `[pass:plan]` and `[pass:implement]`:
  ```toml
  # sdlc:plugin = my-stack-plugin
  # sdlc:tier_mode = two-tier
  # sdlc:model = gpt-6.2-sol
  # sdlc:model_plan = gpt-6.3-astra
  # sdlc:effort = medium
  # sdlc:effort_plan = high
  # sdlc:max_turns = 120

  name = "my-stack-architect"
  description = """..."""
  developer_instructions = """..."""
  ```
- **Single-tier specialists** (e.g. database migration specialists) set `model = "gpt-6.2-sol"` and `model_reasoning_effort = "low"` directly in TOML alongside `# sdlc:*` headers.

## 4. Register in `.agents/plugins/marketplace.json`

Add your plugin entry with `source.source: "local"`, `source.path: "./plugins/<stack>-plugin"`, `policy.installation: "AVAILABLE"`, `policy.authentication: "ON_USE"`, and `category: "Developer Tools"`.

## 5. Validate Before Opening a PR

```bash
bash scripts/ci/validate-schemas.sh
bash scripts/ci/check-readme-drift.sh
bash scripts/ci/check-links.sh
bash scripts/ci/check-skill-refs.sh
find plugins scripts -name '*.sh' -print0 | xargs -0 -n1 bash -n
```
