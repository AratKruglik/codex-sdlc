# codex-sdlc

Universal SDLC orchestrator for OpenAI Codex. One command takes a feature from
requirements to Pull Request, dispatching a specialist subagent per phase and picking
the right framework conventions automatically.

```
$sdlc-start "add subscription billing with Stripe"

  BA ──▶ Dev (plan ▸ approve ▸ implement) ──▶ [database] ──▶ QA ──▶ Security ──▶ PR
  sol        sol            human          terra    terra    terra     sol      luna
```

Ported from [AratKruglik/claude-sdlc](https://github.com/AratKruglik/claude-sdlc) v1.4.1
(a Claude Code plugin marketplace). See `docs/port-notes/` for what changed and why.

## Install

```bash
git clone <this repo> ~/codex-sdlc
cd ~/codex-sdlc
bash scripts/install.sh          # links roles, skills and hooks into $CODEX_HOME
codex                            # then, in the session:
$sdlc-start add a health-check endpoint
```

`install.sh` is idempotent. It writes a managed block into `$CODEX_HOME/config.toml`
between `# >>> codex-sdlc managed block >>>` markers and never touches anything outside it.

## Commands

| Skill | Purpose |
|---|---|
| `$sdlc-start <feature>` | Run the full pipeline |
| `$sdlc-batch` | Run several pipelines in parallel, one git worktree each |
| `$sdlc-doctor` | Diagnose install, agent registration, model-routing integrity |
| `$sdlc-list-stacks` | Show all stack profiles and which would win here |
| `$sdlc-security-init` | Materialize stack security rules into the current project |

## Supported stacks

Detection is per **aspect** — a Laravel + Inertia/Vue project gets `laravel` for backend
and database, `inertia-vue` for frontend, and one QA pass per aspect.

| Stack | Priority | Aspects | Origin |
|---|---:|---|---|
| `react-native` | 300 | [frontend] | react-native-plugin |
| `nextjs` | 250 | [backend, frontend] | nextjs-plugin |
| `angular` | 200 | [frontend] | angular-plugin |
| `nestjs` | 200 | [backend, database] | nestjs-plugin |
| `inertia-react` | 175 | [frontend] | inertia-react-plugin |
| `inertia-vue` | 175 | [frontend] | inertia-vue-plugin |
| `django` | 150 | [backend, database] | django-plugin |
| `fastapi` | 150 | [backend, database] | fastapi-plugin |
| `flask` | 150 | [backend, database] | flask-plugin |
| `react` | 150 | [frontend] | react-plugin |
| `spring-boot` | 150 | [backend] | spring-boot-plugin |
| `vue` | 150 | [frontend] | vue-plugin |
| `aspnet-core` | 100 | [backend, database] | aspnet-core-plugin |
| `java` | 100 | [backend] | java-plugin |
| `laravel` | 100 | [backend, database] | laravel-plugin |
| `nodejs` | 100 | [backend] | nodejs-plugin |
| `python` | 100 | [backend] | python-plugin |
| `symfony` | 100 | [backend, database] | symfony-plugin |
| `vanilla` | 0 | — | sdlc |

Adding a stack is a file, not a plugin: drop a profile in `stacks/<name>.md` with
`stack`, `priority`, `aspects` and `detect` frontmatter. See ADR-07 for why.

## Model tiers

| Role | Model | Effort | Why |
|---|---|---|---|
| business_analyst | `gpt-5.6-sol` | high | Ambiguous input, highest leverage on everything downstream |
| *_plan (19 roles) | `gpt-5.6-sol` | high | Small output, governs the whole implementation, passes a human gate |
| architects, qa_engineer | `gpt-5.6-terra` | medium | High-volume execution against an approved spec |
| security_analyst | `gpt-5.6-sol` | xhigh | Silent-failure risk — a missed vulnerability looks identical to none |
| document_writer | `gpt-5.6-luna` | low | Structured output from finished artifacts |

The role file is the authority; `hooks/enforce-agent-model.sh` pins it at spawn time and
Step 5-reconcile compares declared tiers against what the runtime actually ran.

## How it differs from the Claude Code version

| | claude-sdlc | codex-sdlc |
|---|---|---|
| Distribution | 24-plugin marketplace | one flat repository (ADR-02) |
| Entry points | `/sdlc:start` slash commands | `$sdlc-start` skills (ADR-08) |
| Stack discovery | glob over the plugin cache | `stacks/` registry (ADR-07) |
| Accounting | USD from a price table | output tokens (ADR-11) |
| Batch isolation | `isolation: "worktree"` tool param | `scripts/batch-run.sh` (ADR-13) |
| Batch branch names | tool-chosen, ignored convention | follow the project convention |
| Phase output validation | prose check | JSON Schema under `codex exec` (ADR-12) |

Full reasoning: `docs/port-notes/01-DECISIONS.md`.

## Repository layout

```
agents/              48 subagent roles (generated — do not hand-edit)
skills/              orchestrator, entry points, 64 convention skills
stacks/              19 stack profiles — the discovery root
hooks/               model enforcement, formatter dispatch, telemetry
workflows/           5 pipeline recipes + RESOLVER.md
schemas/             stack + workflow + phase-output contracts
security-patterns/   21 per-stack rule sets
references/          GIT-FLOW.md, task-type-patterns.json
scripts/             converters, install, verify, batch runner
```

## Verifying a change

```bash
bash scripts/verify-port.sh              # 6 structural checks, must stay green
bash hooks/test-enforce-agent-model.sh   # 8 hook behaviour tests
bash scripts/test-detect-git-flow.sh     # 48 git-flow detection tests
bash scripts/test-task-typing.sh         # 13 task-type classification tests
```
