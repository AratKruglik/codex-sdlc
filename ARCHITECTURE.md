# Codex SDLC Marketplace — Architecture

> An OpenAI Codex plugin marketplace for a complete AI-assisted SDLC that works on any technology stack (Laravel, Symfony, Next.js, NestJS, React, Vue, Angular, Django, FastAPI, Spring Boot, Kotlin, ASP.NET Core, Flutter, Dart, Swift/Apple, Laravel for Rust/Go, …).
>
> **Principle:** The core owns the pipeline and does not change. Framework plugins **register themselves** as stack providers via a declarative `stack.md` profile and provide specialized custom agents (`.toml`), convention skills (`SKILL.md`), and stack hooks (`hooks/hooks.json`). The core reads the profiles and composes execution.

---

## 1. Stack Provider Pattern on Codex

```
┌─────────────────────────────────────────────────────────────────────────┐
│                             sdlc (core)                                 │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │  pipeline-orchestrator (skill) — DOES NOT CHANGE                  │  │
│  │                                                                   │  │
│  │  Phase 1: BA          -> core's business-analyst (Astra/high)     │  │
│  │  Phase 2: Dev Plan    => stack architect [pass:plan] (Astra/high) │  │
│  │           Gate           human approves numbered proposals        │  │
│  │           Tests first -> qa-engineer [pass:acceptance] (Sol/med)  │  │
│  │           Implement   => stack architect [pass:impl] (Sol/med)    │  │
│  │  Extra:   Database    => stack DB specialist (Sol/low)            │  │
│  │  Phase 3: QA || Sec   -> qa-engineer (Sol) || security (Astra/xh) │  │
│  │  Phase 4: Docs / PR   -> document-writer (Luna/low)               │  │
│  │  Step 4:  Post-checks -> Stop hook enforces 05-post-checks.md     │  │
│  └───────────────────────────────────────────────────────────────────┘  │
│  hooks: model+effort routing · PostModelRequest telemetry · guards      │
│  rules: .codex/rules/sdlc-safety.rules (Starlark prefix_rule)           │
│                                  ▲                                      │
│                                  │ reads stack.md profiles              │
└──────────────────────────────────┼──────────────────────────────────────┘
                                   │
          ┌────────────────────────┼────────────────────────┐
          │                        │                        │
   ┌──────▼──────┐          ┌──────▼──────┐          ┌──────▼──────┐
   │ laravel-    │          │ nextjs-     │          │ django-     │
   │ plugin      │          │ plugin      │          │ plugin      │
   │ stack.md    │          │ stack.md    │          │ stack.md    │
   │ agents/*.toml          │ agents/*.toml          │ agents/*.toml
   │ skills/     │          │ skills/     │          │ skills/     │
   │ hooks/      │          │ hooks/      │          │ hooks/      │
   └─────────────┘          └─────────────┘          └─────────────┘
```

---

## 2. Repository & Packaging Layout (Codex Native)

```text
codex-sdlc/
├── .agents/
│   └── plugins/
│       └── marketplace.json            # Codex marketplace catalog (35 local plugins)
├── schemas/
│   ├── plugin.schema.json              # Codex .codex-plugin/plugin.json schema
│   ├── stack.schema.json               # stack.md YAML frontmatter schema
│   └── workflow.schema.json            # Dynamic workflow YAML schema
├── scripts/
│   ├── install.sh                      # One-command CLI + agent-sync installer
│   └── ci/                             # Schema, TOML, link, skill-ref, README drift checks
└── plugins/
    ├── sdlc/                           # Core orchestrator plugin
    │   ├── .codex-plugin/plugin.json   # Codex plugin manifest (validated by validate_plugin.py)
    │   ├── stack.md                    # Vanilla fallback profile (priority: 0)
    │   ├── agents/*.toml               # 6 core Codex custom agents (TOML)
    │   ├── skills/<cmd>/
    │   │   ├── SKILL.md                # $sdlc:<cmd> skill instructions
    │   │   └── agents/openai.yaml      # Explicit-invocation policy for typed-only skills
    │   ├── hooks/
    │   │   ├── hooks.json              # Auto-discovered by Codex from plugin root
    │   │   ├── enforce-agent-model.sh  # PreToolUse(Agent): enforces model + reasoning_effort + fork_turns
    │   │   ├── model-usage.sh          # PostModelRequest: exact subagent + orchestrator token telemetry
    │   │   ├── dispatch-log.sh         # PreToolUse(Agent) + SubagentStart
    │   │   ├── subagent-usage.sh       # SubagentStop aggregator (PostModelRequest-first)
    │   │   ├── agent-result-context.sh # PostToolUse(Agent): telemetry + cost-cap context
    │   │   ├── extract-edited-files.sh # Parses Codex apply_patch AND Edit|Write file paths
    │   │   ├── config-protection.sh    # PreToolUse(apply_patch|Edit|Write)
    │   │   ├── pre-commit-guard.sh     # PreToolUse(Bash): .env reads + --no-verify + staged secrets
    │   │   ├── phase-output-guard.sh   # SubagentStop handoff validator
    │   │   ├── post-implement-check.sh # SubagentStop batched typecheck/lint runner
    │   │   ├── post-check-guard.sh     # Stop guard requiring 05-post-checks.md
    │   │   ├── user-prompt-run-plan.sh # UserPromptSubmit fast path ($sdlc:start & /sdlc:start)
    │   │   └── session-start-*.sh      # SessionStart stack cache + resume reminder
    │   ├── scripts/
    │   │   ├── sync-agents.sh          # Syncs plugins/*/agents/*.toml -> ~/.codex/agents/
    │   │   ├── security-init.sh        # Writes .codex/rules/sdlc-safety.rules + patterns
    │   │   ├── check-init.sh           # Writes .codex/sdlc-check.sh
    │   │   ├── doctor.sh               # Full Codex health & safety diagnostic
    │   │   └── ...                     # detect-stack, run-plan, usage-report, finalize-telemetry, etc.
    │   ├── references/
    │   │   ├── pricing.json            # GPT-6 Astra / Sol / Terra / Luna USD + credit rates
    │   │   ├── sdlc-safety.rules       # Starlark prefix_rule template (execpolicy-verified)
    │   │   └── GIT-FLOW.md
    │   └── workflows/*.yaml            # default, bugfix, hotfix, refactor, docs-only
    ├── *-foundation/                   # 9 shared language foundation skill libraries
    └── *-plugin/                       # 25 framework stack providers
```

---

## 3. Key Harness Adaptations: Claude Code → Codex

| Subsystem | Claude Code (`claude-sdlc` v3.0.0) | OpenAI Codex (`codex-sdlc` v2.0.0) |
|---|---|---|
| **Marketplace** | `.claude-plugin/marketplace.json`, `/plugin marketplace add` | `.agents/plugins/marketplace.json`, `codex plugin marketplace add` |
| **Plugin Manifest** | `.claude-plugin/plugin.json` (with `hooks`, `dependencies`, `userConfig`) | `.codex-plugin/plugin.json` (strict OpenAI ingestion schema; `hooks/hooks.json` auto-discovered) |
| **Plugin Cache** | `~/.claude/plugins/cache/<mp>/<plugin>/<ver>/` | `${CODEX_HOME:-~/.codex}/plugins/cache/<mp>/<plugin>/<ver>/` |
| **Skill Invocation** | `/sdlc:start`, `disable-model-invocation: true` in `SKILL.md` | `$sdlc:start` (hook also accepts `/sdlc:start`), `policy.allow_implicit_invocation: false` in `agents/openai.yaml` |
| **Custom Agents** | `plugins/*/agents/*.md` auto-registered as `plugin:agent` | `plugins/*/agents/*.toml` synced to `~/.codex/agents/` via `$sdlc:sync-agents` (`# sdlc:plugin` managed header) |
| **Subagent Spawn** | `Agent(subagent_type, model, description, prompt)` (`effort` static) | `spawn_agent(agent_type, model, reasoning_effort, fork_turns="none", message)` (**both model & effort per pass!**) |
| **Read-only Isolation** | `tools:` allowlist in frontmatter | `[features] shell_tool = false` in `.toml` + `developer_instructions` + `PreToolUse` guards |
| **File-Edit Hooks** | `PreToolUse`/`PostToolUse` on `Edit\|Write` (`tool_input.file_path`) | `apply_patch\|Edit\|Write` (`extract-edited-files.sh` parses `apply_patch` multi-file diffs + `file_path`) |
| **Token Telemetry** | Transcript JSONL scraping on `SubagentStop`; orchestrator unmeasured | Native **`PostModelRequest`** (`model-usage.sh`) meters **subagents AND orchestrator** directly in USD + credits |
| **Irreversible Action Safety** | `.claude/settings.json` `permissions.deny` | Native Starlark **`.codex/rules/sdlc-safety.rules`** (`prefix_rule(..., decision="forbidden")`) verified via `codex execpolicy check` + `PreToolUse(Bash)` `.env` guard |
| **Hook Trust** | Auto-enabled on plugin install | Explicit hash-based review & trust via `/hooks` (CLI) or Settings > Hooks (Desktop App); `--dangerously-bypass-hook-trust` in CI |
| **Project Files** | `CLAUDE.md`, `.claude/` | `AGENTS.md`, `.codex/` (still reads `CLAUDE.md` as secondary git-flow convention source) |
| **UI Status** | Custom Ink composer band (`band/`, `/sdlc:band`) | Native Codex `/subagents` TUI, Desktop App background-agent panel, and `$sdlc:status` |

---

## 4. Custom Agent Synchronization Model

Codex discovers standalone custom agents from `~/.codex/agents/*.toml` (user scope) and `.codex/agents/*.toml` (trusted project scope). It does not auto-load `.toml` files from inside plugin cache directories.

To preserve the Stack Provider Pattern without forcing users to hand-copy files:

1. Every plugin keeps its canonical agents in `plugins/<name>/agents/<agent>.toml`, tagged with `# sdlc:plugin = <name>`.
2. Running `$sdlc:sync-agents` (or `scripts/install.sh`) invokes `plugins/sdlc/scripts/sync-agents.sh`, which copies all `# sdlc:plugin` TOMLs from installed plugins into `${CODEX_HOME:-~/.codex}/agents/`.
3. User-authored agents in `~/.codex/agents/` (without `# sdlc:plugin = `) are **never overwritten**.
4. `$sdlc:doctor` verifies sync status on every check and alerts you if any newly installed stack plugin's agents have not been synced yet.
5. `enforce-agent-model.sh` blocks off-roster unmanaged local `.codex/agents/*.toml` files during an active pipeline run so local agents cannot silently shadow pipeline specialists.

---

## 5. Adding a New Stack Plugin

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the step-by-step guide to authoring a Codex stack provider (`stack.md`, `.codex-plugin/plugin.json`, `agents/*.toml`, `skills/*/SKILL.md`, `hooks/hooks.json`, and registering it in `.agents/plugins/marketplace.json`).
