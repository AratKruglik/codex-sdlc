<p align="center">
  <img src="assets/banner.svg" width="100%" alt="codex-sdlc: one SDLC pipeline for every stack on OpenAI Codex, from a feature request to a reviewed pull request">
</p>

<p align="center">
  <b>A feature request in, a reviewed pull request out — natively built for OpenAI Codex.</b><br>
  One orchestrator runs BA → Plan → Tests → Code → QA ∥ Security → Docs → Checks on Codex,<br>
  with an approval gate before any code is written, failing acceptance tests before the code,<br>
  Starlark safety rules for what cannot be undone, checks a run cannot skip, and the right GPT-6 model &amp; reasoning effort for each phase.
</p>

<p align="center">
  <a href="https://github.com/AratKruglik/codex-sdlc/releases/latest"><img src="https://img.shields.io/badge/release-v3.0.0-10A37F" alt="Release v3.0.0"></a>
  <img src="https://img.shields.io/badge/OpenAI%20Codex-plugin%20marketplace-10A37F" alt="OpenAI Codex plugin marketplace">
  <img src="https://img.shields.io/badge/plugins-35-4A8BF5" alt="35 plugins">
  <img src="https://img.shields.io/badge/stacks-25-4A8BF5" alt="25 stack plugins">
  <img src="https://img.shields.io/badge/agents-37-2BB3A6" alt="37 custom TOML agents">
  <img src="https://img.shields.io/badge/models-Astra%20%C2%B7%20Sol%20%C2%B7%20Luna-9B7BF0" alt="GPT-6.3 Astra, GPT-6.2 Sol, GPT-6 Luna">
  <a href="#safety-setup-for-unattended-runs"><img src="https://img.shields.io/badge/safety-Starlark%20rules%20%C2%B7%20tests%20first%20%C2%B7%20checks-E5534B" alt="Starlark safety rules, tests first, enforced checks"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3DBE6B" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#installation"><b>Installation</b></a> ·
  <a href="#quickstart"><b>Quickstart</b></a> ·
  <a href="#how-it-works-stack-provider-pattern"><b>How it works</b></a> ·
  <a href="#pipeline-phases"><b>Pipeline</b></a> ·
  <a href="#safety-setup-for-unattended-runs">Safety</a> ·
  <a href="#available-plugins">Plugins</a> ·
  <a href="#cost-optimization-model--reasoning-effort">Costs</a> ·
  <a href="#differences-from-claude-sdlc">Claude vs Codex</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

Multi-stack AI-assisted SDLC pipelines for **OpenAI Codex** (CLI & Desktop App), ported from [`AratKruglik/claude-sdlc`](https://github.com/AratKruglik/claude-sdlc) **v3.0.0** and engineered specifically around the **Codex harness** (`.agents/plugins/marketplace.json`, `.codex-plugin/plugin.json`, custom `.toml` subagents, per-dispatch `model` + `reasoning_effort` + `fork_turns: "none"`, `PostModelRequest` full-pipeline token telemetry, `apply_patch`-aware hooks, and Starlark `execpolicy` safety rules).

Built on the **Stack Provider Pattern**: a single core orchestrator runs the pipeline while framework plugins register themselves via declarative `stack.md` profiles. No core overrides, no slot registries, no copy-paste between stacks.

**v3.0.0** — **35 native Codex plugins**: 1 core (`sdlc`) + 9 shared foundation libraries + 25 framework stack providers (7 JS/TS + 4 PHP/Laravel/Symfony/Inertia + 2 Laravel for Rust/Go + 4 JVM/.NET + 4 Python + 2 Dart/Flutter + 2 Swift/Apple), shipping **37 TOML custom agents** and **117 Codex skills**.

**Safe to leave running:** irreversible commands (`git reset --hard`, force-push, `gh pr merge`, direct `.env` reads) are blocked pre-spawn by native Codex **Starlark `prefix_rule`** files (`.codex/rules/sdlc-safety.rules`) verified with `codex execpolicy check`; QA writes failing acceptance tests from the spec before the architect writes code; a `Stop` hook will not let a run end without post-pipeline checks (`05-post-checks.md`); the PR records decisions, risk and a revert plan, and a human merges it. `$sdlc:doctor` audits the entire setup — see [Safety Setup for Unattended Runs](#safety-setup-for-unattended-runs).

**Cost & quota optimized for Codex:** routes every phase across **GPT-6.3 Astra**, **GPT-6.2 Sol**, and **GPT-6 Luna** — and leverages Codex's ability to vary **both `model` AND `reasoning_effort` per dispatch** (`gpt-6.3-astra`/`high` for Dev Planning, `gpt-6.2-sol`/`medium` for Dev Implementation, `gpt-6.3-astra`/`xhigh` for OWASP Security, `gpt-6-luna`/`low` for PR/Docs). Native `PostModelRequest` hooks meter **both subagents and the orchestrator itself** in USD and Codex credits. See [MODEL-ROUTING.md](MODEL-ROUTING.md) and [ARCHITECTURE.md](ARCHITECTURE.md).

---

## Installation

### Prerequisites

- **OpenAI Codex CLI** (`codex --version` — `npm install -g @openai/codex` or Homebrew) or **ChatGPT / Codex Desktop App**
- **`jq`** (`brew install jq` / `apt-get install jq`) — used by the zero-LLM-call hooks and preflight scripts (scripts fail open without it)
- **`gh` CLI** (authenticated via `gh auth login`) — used by Phase 4 (`document-writer`) to open Pull Requests
- **`git`**

### Option A — One-Command Installer (Recommended)

Clone the repository once and run `scripts/install.sh` with the stack plugin(s) you use. It automatically adds the marketplace, installs `sdlc` core + required language foundation libraries + your stack plugin(s), and syncs custom `.toml` agents into `~/.codex/agents/`:

```bash
git clone https://github.com/AratKruglik/codex-sdlc.git
cd codex-sdlc

# Install for your stack(s) — core `sdlc` and foundation libs are added automatically:
bash scripts/install.sh laravel-plugin inertia-react-plugin
# or:
bash scripts/install.sh nextjs-plugin
bash scripts/install.sh django-plugin react-plugin
bash scripts/install.sh fastapi-plugin
bash scripts/install.sh spring-boot-plugin
bash scripts/install.sh flutter-plugin
bash scripts/install.sh apple-plugin

# Or install all 35 plugins at once:
bash scripts/install.sh --all
```

> Use `--local` (`bash scripts/install.sh --local laravel-plugin`) if you are developing/testing from a local checkout instead of GitHub.

### Option B — Native Codex CLI Commands (Manual Step-by-Step)

Codex does not resolve inter-plugin dependencies automatically, so install `sdlc` core + your language foundation + your stack plugin(s), then sync custom agents:

```bash
# 1. Add the Codex SDLC marketplace from GitHub
codex plugin marketplace add AratKruglik/codex-sdlc

# 2. Verify all 35 plugins are visible
codex plugin list --marketplace sdlc-marketplace --available

# 3. Install core orchestrator (required for all stacks)
codex plugin add sdlc@sdlc-marketplace

# 4. Install the foundation library + stack plugin(s) for your project:

# --- JavaScript / TypeScript ---
codex plugin add js-foundation@sdlc-marketplace
codex plugin add nodejs-plugin@sdlc-marketplace         # Express / Fastify / Koa / Hapi / Hono
codex plugin add nestjs-plugin@sdlc-marketplace         # NestJS
codex plugin add nextjs-plugin@sdlc-marketplace         # Next.js (full-stack)
codex plugin add react-plugin@sdlc-marketplace          # React SPA
codex plugin add vue-plugin@sdlc-marketplace            # Vue 3 SPA
codex plugin add angular-plugin@sdlc-marketplace        # Angular 18-22
codex plugin add react-native-plugin@sdlc-marketplace   # React Native / Expo

# --- PHP / Laravel / Symfony / Inertia ---
codex plugin add php-foundation@sdlc-marketplace
codex plugin add laravel-plugin@sdlc-marketplace        # Laravel (backend + database)
codex plugin add symfony-plugin@sdlc-marketplace        # Symfony (backend + database)
codex plugin add inertia-vue-plugin@sdlc-marketplace    # Inertia + Vue 3 (needs js-foundation too)
codex plugin add inertia-react-plugin@sdlc-marketplace  # Inertia + React (needs js-foundation too)

# --- Laravel for Rust / Go ---
codex plugin add rust-foundation@sdlc-marketplace
codex plugin add laravel-rust-plugin@sdlc-marketplace   # Laravel for Rust
codex plugin add go-foundation@sdlc-marketplace
codex plugin add laravel-go-plugin@sdlc-marketplace     # Laravel for Go

# --- Python ---
codex plugin add python-foundation@sdlc-marketplace
codex plugin add django-plugin@sdlc-marketplace         # Django + DRF
codex plugin add fastapi-plugin@sdlc-marketplace        # FastAPI + SQLAlchemy 2.0 + Alembic
codex plugin add flask-plugin@sdlc-marketplace          # Flask + Flask-Migrate
codex plugin add python-plugin@sdlc-marketplace         # Plain Python (CLI/library/scripts)

# --- JVM / .NET ---
codex plugin add java-foundation@sdlc-marketplace
codex plugin add spring-boot-plugin@sdlc-marketplace    # Spring Boot
codex plugin add kotlin-plugin@sdlc-marketplace         # Kotlin (Ktor/CLI/library)
codex plugin add java-plugin@sdlc-marketplace           # Plain Java
codex plugin add csharp-foundation@sdlc-marketplace
codex plugin add aspnet-core-plugin@sdlc-marketplace    # ASP.NET Core + EF Core

# --- Dart / Flutter ---
codex plugin add dart-foundation@sdlc-marketplace
codex plugin add flutter-plugin@sdlc-marketplace        # Flutter (mobile/web/desktop)
codex plugin add dart-plugin@sdlc-marketplace           # Plain Dart

# --- Swift / Apple ---
codex plugin add swift-foundation@sdlc-marketplace
codex plugin add apple-plugin@sdlc-marketplace          # iOS / iPadOS / macOS / watchOS (SwiftUI)
codex plugin add swift-plugin@sdlc-marketplace          # Plain Swift (SwiftPM/Vapor/Hummingbird)
```

### Step 5 — Sync Custom Agents (Required After Installing or Adding Plugins)

Codex loads custom subagent `.toml` files from `~/.codex/agents/` (or `.codex/agents/`). Start a new Codex session and run:

```text
$sdlc:sync-agents
```

Or run the script directly from your terminal:

```bash
bash ~/.codex/plugins/cache/sdlc-marketplace/sdlc/*/scripts/sync-agents.sh
```

> Safe by design: `sync-agents.sh` only creates/updates files carrying `# sdlc:plugin = ...` and never overwrites your own custom agents. Start a **new Codex session** after syncing so Codex loads the newly registered agent roles.

### Step 6 — Review & Trust Plugin Hooks (Required by Codex Security)

Unlike Claude Code, Codex requires explicit hash-based review and trust before any non-managed plugin hook can execute:

- **In Codex CLI:** launch `codex`, run **`/hooks`**, inspect the SDLC plugin hooks, and approve/trust them.
- **In ChatGPT / Codex Desktop App:** open **Settings → Hooks** (or click **Review hooks** in the composer) and trust the SDLC hooks.
- **In CI / Headless Automation:** pass `codex exec --dangerously-bypass-hook-trust ...` after vetting the pinned repository revision.

### Option C — ChatGPT / Codex Desktop App & Team Repo Marketplace

- **Desktop App:** After running `codex plugin marketplace add AratKruglik/codex-sdlc`, restart the ChatGPT Desktop App, open **Plugins**, switch to **Codex SDLC Marketplace**, and install `sdlc` + your stack plugins.
- **Workspace Admins:** Import `https://github.com/AratKruglik/codex-sdlc` via **Admin → Plugins → Import from GitHub** for automatic daily sync across your team.
- **Per-Repository Enablement:** In any project's trusted `.codex/config.toml`, you can pin active plugins and concurrency slots:
  ```toml
  sandbox_mode = "workspace-write"

  [agents]
  enabled = true
  max_concurrent_threads_per_session = 6

  [plugins."sdlc@sdlc-marketplace"]
  enabled = true

  [plugins."laravel-plugin@sdlc-marketplace"]
  enabled = true
  ```

### Updating Plugins

```bash
codex plugin marketplace upgrade sdlc-marketplace
codex plugin add sdlc@sdlc-marketplace
# Re-add your stack plugins, then re-sync agents & re-trust changed hooks:
bash ~/.codex/plugins/cache/sdlc-marketplace/sdlc/*/scripts/sync-agents.sh
# In Codex CLI: run /hooks if any hook scripts changed
```

---

## Quickstart

Once installed, synced, and hooks trusted, open `codex` inside your project repository:

```text
# 1. Set up the project safety net (recommended, once per project)
$sdlc:security-init   # Starlark rules (.codex/rules/sdlc-safety.rules) + stack security patterns
$sdlc:check-init      # .codex/sdlc-check.sh: every post-pipeline check in one script for CI

# 2. Verify everything is wired cleanly
$sdlc:doctor          # dependencies, stack, custom agents sync, model routing, git flow & safety
$sdlc:list-stacks

# 3. Run your first pipeline
$sdlc:start "Add subscription billing with Stripe"
```

> **Execution model:** `$sdlc:start` runs synchronously in your current Codex session. You stay engaged through the branch confirmation gate and the development plan approval gate (`approve`, a pick such as `3b`, free-text changes, or `abort`) before any code is written. After approval, QA writes failing acceptance tests before the architect implements. The final phase opens a Pull Request via `gh pr create`; merging it stays with you (after `$sdlc:security-init`, `gh pr merge` is `forbidden` by `.codex/rules/sdlc-safety.rules`).

---

## How It Works: Stack Provider Pattern

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                              sdlc (core)                                │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │ pipeline-orchestrator (skill) — pipeline logic lives only here    │  │
│  │                                                                   │  │
│  │ 1  BA                 -> business-analyst (GPT-6.3 Astra / high)  │  │
│  │ 2  Dev  plan          => stack architect  (GPT-6.3 Astra / high)  │  │
│  │         approval gate    you approve, pick or change proposals    │  │
│  │         tests first   -> qa-engineer [pass:acceptance] (Sol/med)  │  │
│  │         implement     => stack architect  (GPT-6.2 Sol / medium)  │  │
│  │ X  extra phases       => stack-specific (e.g. database, Sol/low)  │  │
│  │ 3  QA ∥ Security      -> qa-engineer (Sol) ∥ security (Astra/xh)  │  │
│  │ 4  Docs / PR          -> document-writer (GPT-6 Luna / low)       │  │
│  │    post-checks        -> stack checks; Stop hook enforces         │  │
│  └───────────────────────────────────────────────────────────────────┘  │
│  hooks: model+effort routing · PostModelRequest telemetry · guards      │
│  rules: .codex/rules/sdlc-safety.rules · .codex/sdlc-check.sh           │
│                                  ▲                                      │
│                                  │ reads stack.md profiles              │
└──────────────────────────────────┬──────────────────────────────────────┘
                                   │
     ┌──────────────┬──────────────┼──────────────┬──────────────┐
     │              │              │              │              │
┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐
│ laravel  │   │  nodejs  │   │  nestjs  │   │  nextjs  │   │  react   │
│  plugin  │   │  plugin  │   │  plugin  │   │  plugin  │   │  plugin  │
│ stack.md │   │ stack.md │   │ stack.md │   │ stack.md │   │ stack.md │
└──────────┘   └──────────┘   └──────────┘   └──────────┘   └──────────┘
   … and 20 more stack plugins, each with its own stack.md + agents/*.toml
```

**Key principles:**

1. **Core never changes.** Pipeline logic lives exclusively in `plugins/sdlc/skills/pipeline-orchestrator/SKILL.md`.
2. **Plugins register themselves** via `stack.md` frontmatter — declaring auto-detection rules, priority, agents per phase, and convention skills.
3. **Per-aspect dispatch.** Multi-stack projects (e.g. Laravel backend + Inertia React frontend) resolve a winner per aspect (`database → backend → frontend → testing`).
4. **Priority wins.** Higher priority numbers represent narrower specializations (e.g. `inertia-react` 175 beats `react` 150; `nextjs` 250 beats `react` 150; `spring-boot` 150 beats `java` 100).
5. **Enforced by the harness, not hoped for in a prompt.** Irreversible commands are blocked by Starlark `prefix_rule`s, protected configs by `PreToolUse(apply_patch)`, handoffs by `SubagentStop`, and post-checks by a `Stop` hook.

### Stack Priority Table

| Priority | Plugin | Aspects | Detect |
|---|---|---|---|
| 0 | `vanilla` (`sdlc`) | — | `*` (always matches) |
| 100 | `nodejs-plugin` | backend | `package.json` + express/fastify/koa/hapi/hono |
| 100 | `laravel-plugin` | backend, database | `composer.json` + `laravel/framework` |
| 100 | `symfony-plugin` | backend, database | `composer.json` + `symfony/framework-bundle` |
| 100 | `java-plugin` | backend | `pom.xml` or `build.gradle(.kts)` |
| 100 | `aspnet-core-plugin` | backend, database | `appsettings.json` (root or up to 4 levels deep) |
| 100 | `python-plugin` | backend | `pyproject.toml`, `requirements.txt`, `setup.py`, or `Pipfile` |
| 100 | `dart-plugin` | backend | `pubspec.yaml` |
| 100 | `swift-plugin` | backend | `Package.swift` |
| 100 | `laravel-rust-plugin` | backend | `Cargo.toml` + `laravel-rust` crate |
| 100 | `laravel-go-plugin` | backend | `go.mod` + `go.laravel.com` |
| 120 | `kotlin-plugin` | backend | Kotlin JVM plugin in Gradle / `libs.versions.toml` / `pom.xml` |
| 150 | `react-plugin` | frontend | `package.json` + `react` (without `next`, `react-native`) |
| 150 | `vue-plugin` | frontend | `package.json` + `vue` |
| 150 | `spring-boot-plugin` | backend | Gradle/Maven build file + `spring-boot` |
| 150 | `django-plugin` | backend, database | `manage.py` or Django in Python manifest |
| 150 | `fastapi-plugin` | backend, database | `fastapi` in Python manifest |
| 150 | `flask-plugin` | backend, database | `Flask` in Python manifest |
| 175 | `inertia-vue-plugin` | frontend | `package.json` + `@inertiajs/vue3` |
| 175 | `inertia-react-plugin` | frontend | `package.json` + `@inertiajs/react` |
| 200 | `nestjs-plugin` | backend, database | `package.json` + `@nestjs/core` |
| 200 | `angular-plugin` | frontend | `package.json` + `@angular/core` |
| 250 | `nextjs-plugin` | backend, frontend | `package.json` + `next` |
| 300 | `react-native-plugin` | frontend | `package.json` + `react-native` |
| 300 | `flutter-plugin` | backend, frontend | `pubspec.yaml` + `sdk: flutter` |
| 300 | `apple-plugin` | backend, frontend | `*.xcodeproj` / `*.xcworkspace` / Tuist / XcodeGen |

---

## Pipeline Phases

```text
Phase 1: BA          -> business-analyst (gpt-6.3-astra / high, shell_tool=false)
          ↓ output: docs/plans/{slug}/01-business-analysis.md
Phase 2: Dev Plan    -> [stack architect] (gpt-6.3-astra / high) → approval gate
          ↓ between gate and code:
            qa [pass:acceptance] -> failing acceptance tests per BA criterion
          ↓ Dev Impl -> [stack architect] (gpt-6.2-sol / medium)
          ↓ output: 02-development-plan.md, 03-qa-acceptance.md, 02-development.md
Extra:   Database    -> [DB specialist] (gpt-6.2-sol / low) when stack declares one
Phase 3: QA ∥ Sec    -> qa-engineer (gpt-6.2-sol / medium, max 3 attempts)
                      ∥ security-analyst (gpt-6.3-astra / xhigh, report-only, shell_tool=false)
          ↓ output: 03-qa.md, 04-security.md
          ↓ if Critical/High found:
            security [pass:fix] -> stack architect applies minimal-diff fix
            qa [pass:verify]    -> existing test suite re-runs
Phase 4: Docs / PR   -> document-writer (gpt-6-luna / low) -> gh pr create (human merges)
Step 4:  Post-checks -> stack checks -> 05-post-checks.md (Stop hook enforces)
```

- **Tests come before the code.** After plan approval, `qa-engineer [pass:acceptance]` writes one failing test per BA acceptance criterion from the user's side before the architect writes code.
- **Short-answer approval gate.** Reply `approve`, a pick like `3b` (keep 1–2, take alternative 3b, re-plan the rest), multiple picks (`2a 5c`), free text, or `abort`.
- **Report-only Security.** `security-analyst` runs with `[features] shell_tool = false` and never modifies source code; Critical/High findings are applied by the development architect in `[pass:fix]` and verified by `qa-engineer [pass:verify]`.
- **OpenSpec support.** Projects with an `openspec/` directory automatically get proposal/spec-delta generation in BA, task checklists in Dev, and strict validation/archival in Docs.

---

## Commands (Codex Skills)

Invoke any command with `$sdlc:<command>` in Codex CLI or `@sdlc` in the Desktop App (the `UserPromptSubmit` hook also recognizes `/sdlc:start` for Claude Code muscle memory):

| Skill | Invocation Policy | Purpose |
|---|---|---|
| `$sdlc:start "<feature>"` | implicit + explicit | Run the full SDLC pipeline (`--stack=`, `--type=`, `--workflow=`, `--redetect-git-flow`, `--redetect-stack`, `--force-preflight`, `--resume`) |
| `$sdlc:sync-agents` | explicit only | Sync all installed SDLC plugin custom agents (`agents/*.toml`) into `~/.codex/agents/` (or `.codex/agents/` with `--project`) |
| `$sdlc:plan "<feature>"` | explicit only | BA spec + stack architect plan with numbered proposals in `docs/plans/{slug}/`. No code, no branch, no PR |
| `$sdlc:audit [path ...]` | explicit only | Report-only OWASP Top 10 review on branch diff or paths (`docs/plans/audit-…/04-security.md`) |
| `$sdlc:discover "<idea>"` | explicit only | Desk research on a new-service idea (`docs/discovery/{slug}/discovery.md`) |
| `$sdlc:batch "t1" "t2"` | explicit only | Run multiple independent SDLC pipelines concurrently |
| `$sdlc:doctor` | implicit + explicit | Audit dependencies, stack detection, agent sync, model routing, git flow, telemetry, and safety rules |
| `$sdlc:list-stacks` | implicit + explicit | Show all installed stack profiles, priorities, and active matches |
| `$sdlc:status` | implicit + explicit | Active run progress, branch, phase statuses, and measured cost so far |
| `$sdlc:security-init` | explicit only | Write `.codex/rules/sdlc-safety.rules` (Starlark `forbidden` rules), `.codex/security-patterns.yaml`, and `.codex/codex-security-guidance.md` |
| `$sdlc:check-init` | explicit only | Write `.codex/sdlc-check.sh` combining all active stacks' post-pipeline checks for pre-push, CI, and Codex Cloud |

---

## Dynamic Workflow Recipes

| Recipe | Phases | Auto-selects when |
|---|---|---|
| `default` | BA → Dev → (QA ∥ Security) → Docs | any task |
| `bugfix` | Dev → (QA ∥ Security) → Docs | task type is `fix` or `bugfix`; ≤500 LOC |
| `hotfix` | Dev → (QA ∥ Security) → Docs | task type is `hotfix`; ≤200 LOC; $2.50 cost cap |
| `refactor` | Dev → (QA ∥ Security) → Docs | task type is `refactor` |
| `docs-only` | Docs | task type is `docs`; config-only diff; $0.20 cost cap |

Override anytime with `$sdlc:start --workflow=hotfix "Fix null pointer in payment handler"` or set `active_workflow` in `.codex/sdlc.local.yaml`.

---

## Git Flow Awareness

Before writing any files, `$sdlc:start` inspects `.codex/sdlc.local.yaml` (`git:` block), documented conventions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, PR templates), and branch history via `scripts/detect-git-flow.sh`:

- Distinguishes `git-flow` (separate `develop`/`main`, `fix` → `develop`, `bugfix`/`hotfix` → `release/*` or `main` with back-merge reminder), `github-flow`, and `custom` policies.
- Learns your exact branch separator (`/` vs `-`), word separator (`-` vs `_`), ticket-key regex, and prefix vocabulary.
- Caches confirmed detection in `.codex/.sdlc-git-flow.json` (excluded via `git info/exclude`). Full spec: [`plugins/sdlc/references/GIT-FLOW.md`](plugins/sdlc/references/GIT-FLOW.md).

---

## Safety Setup for Unattended Runs

Codex gives you **three independent enforcement layers** so unattended runs cannot perform irreversible damage:

1. **Starlark Execpolicy Rules (`.codex/rules/sdlc-safety.rules`)** — written by `$sdlc:security-init` and enforced **pre-spawn** by Codex:
   - `forbidden`: `git reset --hard`, `git checkout --`, `git checkout .`, `git stash drop`, `git clean`, `git restore`, `git push --force`, `git push -f`, `git push --force-with-lease`, `gh pr merge`, and direct shell `.env` reads (`cat`/`head`/`tail`/`sed`/`awk` `.env*`, keeping `.env.example` readable).
   - Verified directly with `codex execpolicy check --rules .codex/rules/sdlc-safety.rules -- <cmd>`.
2. **Run-Scoped Lifecycle Hooks** (inert outside an active `.codex/.sdlc-run-active.json` run):
   - `pre-commit-guard.sh` (`PreToolUse(Bash)`): blocks `git commit --no-verify`, blocks staged secrets (`file:line`), blocks shell `.env` reads, warns on debug leftovers.
   - `config-protection.sh` (`PreToolUse(apply_patch|Edit|Write)`): parses multi-file `apply_patch` diffs and blocks edits to `.codex/config.toml`, `.codex/hooks.json`, `.codex/rules/*`, `.codex/sdlc-check.sh`, `.codex/sdlc.local.yaml`, and every active stack's linter/typecheck config (stands down on `chore` tasks).
   - `phase-output-guard.sh` (`SubagentStop`): validates deliverable files, required summary lines, security fact-forcing, and compact handoff budget in-place.
   - `post-implement-check.sh` (`SubagentStop`): runs each stack's typecheck/linter once after an architect finishes (local binary → Docker Compose → skip).
   - `post-check-guard.sh` (`Stop`): blocks run completion until `05-post-checks.md` is written.
3. **OS Sandbox + CI Check Script:**
   - Keep `sandbox_mode = "workspace-write"` in `.codex/config.toml` for OS-level Seatbelt/Landlock protection.
   - Run `$sdlc:check-init` to generate `.codex/sdlc-check.sh` and wire it as a required PR check in CI.
   - Templates included: [`plugins/sdlc/templates/REVIEW.md`](plugins/sdlc/templates/REVIEW.md) and [`plugins/sdlc/templates/CODEOWNERS`](plugins/sdlc/templates/CODEOWNERS).

---

## Measured Telemetry (Including Orchestrator)

Unlike Claude Code — where only subagent JSONL transcripts could be scraped and orchestrator cost was invisible — Codex's native **`PostModelRequest`** hook (`hooks/model-usage.sh`) receives exact `token_usage` (`input_tokens`, `cached_input_tokens`, `output_tokens`, `reasoning_output_tokens`) on **every** API call:

- Meters **phase subagents**, **nested dispatches**, **AND the orchestrator main thread** (`cost_scope: "full_pipeline_including_orchestrator"`).
- Prices every call in both **USD** and **Codex credits** from [`plugins/sdlc/references/pricing.json`](plugins/sdlc/references/pricing.json).
- `PostToolUse(Agent)` (`hooks/agent-result-context.sh`) injects running totals and enforces workflow `caps.max_total_cost_usd` after each phase.
- Runs are resumable across crashes or compaction via `.codex/.sdlc-run-active.json` + `$sdlc:start --resume`.

---

## Cost Optimization: Model + Reasoning Effort

Codex lets `spawn_agent` override **both `model` and `reasoning_effort` per dispatch** (when `fork_turns: "none"`). `codex-sdlc` uses this to run development planning on `gpt-6.3-astra`/`high` and bulk implementation on `gpt-6.2-sol`/`medium` (~54–65% cheaper than uniform flagship Astra, while preserving flagship reasoning where mistakes compound). See [MODEL-ROUTING.md](MODEL-ROUTING.md) for the full economic breakdown and `SDLC_MODEL_*` env overrides.

### Complete Agent Routing Table (All 37 Agents)

| Agent | Plugin | model | model_plan | effort | effort_plan | Rationale |
|---|---|---|---|---|---|---|
| `business-analyst` | sdlc | `gpt-6.3-astra` | — | `high` | — | Requirements errors compound across every downstream phase (`shell_tool=false`) |
| `product-researcher` | sdlc | `gpt-6.3-astra` | — | `high` | — | New-service desk research & kill-level hypothesis verdicts (`shell_tool=false`) |
| `security-analyst` | sdlc | `gpt-6.3-astra` | — | `xhigh` | — | Silent-failure OWASP risk; report-only (`shell_tool=false`), architect applies fixes |
| `developer` | sdlc | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Vanilla fallback; Astra/high plans, Sol/medium implements |
| `qa-engineer` | sdlc | `gpt-6.2-sol` | — | `medium` | — | Acceptance tests before code + full test suite (hard 3-attempt cap) |
| `document-writer` | sdlc | `gpt-6-luna` | — | `low` | — | Structured PR assembly & release notes (80× cheaper than Astra) |
| `angular-architect` | angular | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Angular 18–22 frontend; Astra/high plan, Sol/medium implement |
| `apple-architect` | apple | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | SwiftUI iOS/iPadOS/macOS/watchOS; Astra/high plan, Sol/medium implement |
| `aspnet-core-architect` | aspnet-core | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | ASP.NET Core backend; Astra/high plan, Sol/medium implement |
| `efcore-specialist` | aspnet-core | `gpt-6.2-sol` | — | `low` | — | EF Core migrations, indexes & constraints (extra `database` phase) |
| `dart-architect` | dart | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Plain Dart packages/CLI/servers; Astra/high plan, Sol/medium implement |
| `django-architect` | django | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Django + DRF backend; Astra/high plan, Sol/medium implement |
| `django-migrations-specialist` | django | `gpt-6.2-sol` | — | `low` | — | Django migrations & SQL review (extra `database` phase) |
| `alembic-specialist` | fastapi | `gpt-6.2-sol` | — | `low` | — | SQLAlchemy 2.0 & Alembic migrations (extra `database` phase) |
| `fastapi-architect` | fastapi | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | FastAPI + Pydantic v2 backend; Astra/high plan, Sol/medium implement |
| `flask-architect` | flask | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Flask blueprints & API backend; Astra/high plan, Sol/medium implement |
| `flask-migrate-specialist` | flask | `gpt-6.2-sol` | — | `low` | — | Flask-Migrate schema revisions (extra `database` phase) |
| `flutter-architect` | flutter | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Flutter multi-platform app; Astra/high plan, Sol/medium implement |
| `inertia-react-architect` | inertia-react | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Inertia.js + React frontend; Astra/high plan, Sol/medium implement |
| `inertia-vue-architect` | inertia-vue | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Inertia.js + Vue 3 frontend; Astra/high plan, Sol/medium implement |
| `java-architect` | java | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Plain Java Maven/Gradle; Astra/high plan, Sol/medium implement |
| `kotlin-architect` | kotlin | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Kotlin/JVM Ktor & CLI; Astra/high plan, Sol/medium implement |
| `laravel-go-architect` | laravel-go | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Laravel for Go backend; Astra/high plan, Sol/medium implement |
| `artisan-specialist` | laravel | `gpt-6.2-sol` | — | `low` | — | Laravel migrations, factories & seeders (extra `database` phase) |
| `laravel-architect` | laravel | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Laravel PHP backend; Astra/high plan, Sol/medium implement |
| `laravel-rust-architect` | laravel-rust | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Laravel for Rust backend; Astra/high plan, Sol/medium implement |
| `nest-architect` | nestjs | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | NestJS backend; Astra/high plan, Sol/medium implement |
| `nextjs-architect` | nextjs | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Next.js full-stack; Astra/high plan, Sol/medium implement |
| `node-architect` | nodejs | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Node.js Express/Fastify/Hono; Astra/high plan, Sol/medium implement |
| `python-architect` | python | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Plain Python libraries/CLIs; Astra/high plan, Sol/medium implement |
| `rn-architect` | react-native | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | React Native / Expo mobile; Astra/high plan, Sol/medium implement |
| `react-architect` | react | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | React SPA frontend; Astra/high plan, Sol/medium implement |
| `spring-boot-architect` | spring-boot | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Spring Boot backend; Astra/high plan, Sol/medium implement |
| `swift-architect` | swift | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Plain Swift SwiftPM/Vapor; Astra/high plan, Sol/medium implement |
| `doctrine-specialist` | symfony | `gpt-6.2-sol` | — | `low` | — | Doctrine ORM entities & migrations (extra `database` phase) |
| `symfony-architect` | symfony | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Symfony PHP backend; Astra/high plan, Sol/medium implement |
| `vue-architect` | vue | `gpt-6.2-sol` | `gpt-6.3-astra` | `medium` | `high` | Vue 3 SPA frontend; Astra/high plan, Sol/medium implement |

---

## Available Plugins

All **35 plugins** are registered in [`.agents/plugins/marketplace.json`](.agents/plugins/marketplace.json):

- **Core (1):** `sdlc`
- **Shared Foundations (9):** `js-foundation`, `php-foundation`, `csharp-foundation`, `java-foundation`, `python-foundation`, `dart-foundation`, `swift-foundation`, `rust-foundation`, `go-foundation`
- **JS/TS Stacks (7):** `nodejs-plugin`, `nestjs-plugin`, `nextjs-plugin`, `react-plugin`, `vue-plugin`, `angular-plugin`, `react-native-plugin`
- **PHP / Laravel / Symfony / Inertia (4):** `laravel-plugin`, `symfony-plugin`, `inertia-vue-plugin`, `inertia-react-plugin`
- **Laravel for Rust & Go (2):** `laravel-rust-plugin`, `laravel-go-plugin`
- **Python (4):** `python-plugin`, `django-plugin`, `fastapi-plugin`, `flask-plugin`
- **JVM & .NET (4):** `java-plugin`, `spring-boot-plugin`, `kotlin-plugin`, `aspnet-core-plugin`
- **Dart & Flutter (2):** `dart-plugin`, `flutter-plugin`
- **Swift & Apple (2):** `swift-plugin`, `apple-plugin`

---

## Differences from `claude-sdlc`

| Area | `claude-sdlc` v3.0.0 | `codex-sdlc` v3.0.0 |
|---|---|---|
| **Marketplace & Manifests** | `.claude-plugin/marketplace.json`, `.claude-plugin/plugin.json` | `.agents/plugins/marketplace.json`, `.codex-plugin/plugin.json` (passes OpenAI `validate_plugin.py`) |
| **Custom Agents** | `agents/*.md` auto-loaded by plugin | `agents/*.toml` synced to `~/.codex/agents/` via `$sdlc:sync-agents` |
| **Per-Pass Reasoning Effort** | Static `effort` in frontmatter only | **Dynamic `model` + `reasoning_effort` per dispatch** (`fork_turns="none"`): Dev Plan `Astra/high` → Impl `Sol/medium` |
| **Telemetry Coverage** | Subagent transcripts only (orchestrator unmeasured) | **Full pipeline via `PostModelRequest`** (subagents + orchestrator, USD + Codex credits) |
| **Safety Deny Rules** | `.claude/settings.json` `permissions.deny` | **Starlark `.codex/rules/sdlc-safety.rules`** verified via `codex execpolicy check` + `PreToolUse(Bash)` guard |
| **File Edit Hooks** | `Edit\|Write` (`tool_input.file_path`) | **`apply_patch\|Edit\|Write`** via `extract-edited-files.sh` (multi-file patch parsing) |
| **Explicit-Only Skills** | `disable-model-invocation: true` in `SKILL.md` | `agents/openai.yaml` `policy.allow_implicit_invocation: false` |
| **Hook Trust** | Auto-enabled on install | Explicit `/hooks` review & trust (or `--dangerously-bypass-hook-trust` in CI) |
| **TUI Band Mod** | Custom Ink composer band (`/sdlc:band`) | Native Codex `/subagents` TUI, Desktop App agent panel, and `$sdlc:status` |

Full architectural comparison: [`ARCHITECTURE.md`](ARCHITECTURE.md) · Model economics: [`MODEL-ROUTING.md`](MODEL-ROUTING.md).

---

## Contributing & License

- Adding a new stack plugin: [`CONTRIBUTING.md`](CONTRIBUTING.md)
- Release history: [`CHANGELOG.md`](CHANGELOG.md)
- License: [MIT](LICENSE)
