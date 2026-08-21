# codex-sdlc

Universal SDLC orchestrator for OpenAI Codex. One command takes a feature from
requirements to Pull Request, dispatching a specialist subagent per phase and picking
the right framework conventions automatically.

```
$sdlc-start "add subscription billing with Stripe"

  detect stack ─▶ detect git flow ─▶ classify task ─▶ pick recipe ─▶ apply skip rules
       │                 │                                  │
       │                 └─ branch gate: create/continue/rename/abort
       │
       ▼
  BA ──▶ Dev (plan ▸ approve ▸ implement) ──▶ [database] ──▶ QA ──▶ Security ──▶ PR
  sol      sol       human       terra           terra       terra     sol      luna
```

Which phases run is decided per task, not fixed: a `docs` change runs one phase, a `hotfix`
skips business analysis, a full-stack feature fans development and QA out across aspects.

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

## What the pipeline decides before it spawns anything

A run is not a fixed script. Four decisions are made up front, each printed verbatim so you
can see what was chosen and why:

1. **Stack profiles** — per aspect, highest priority wins (see above).
2. **Branching model and task type** — how this repo branches, what kind of change this is,
   what branch to work on, what the PR should target.
3. **Workflow recipe** — which phases actually run.
4. **Skip rules** — which of those phases the measured diff makes pointless.

### Workflow recipes

The task description is classified into a `task_type` against
`references/task-type-patterns.json`, and the type selects a recipe:

| `task_type` | Recipe | Phases | Output-token cap |
|---|---|---|---:|
| feature, release, chore | `default` | business_analysis → development → qa → security → documentation | — |
| fix, bugfix | `bugfix` | development → qa → security → documentation | — |
| hotfix | `hotfix` | development → qa → security → documentation | 70000 |
| refactor | `refactor` | development → qa → security → documentation | — |
| docs | `docs-only` | documentation | 12000 |

Recipes live in `workflows/*.yaml` and are validated against
`schemas/workflow.schema.json`. Selection follows five rules in order
(`workflows/RESOLVER.md`), and the deciding rule is recorded in telemetry as
`workflow_selection_reason` — the choice must always be explainable:

| # | Rule | Reason recorded |
|---|---|---|
| 1 | `--workflow=NAME` in the prompt | `flag` |
| 2 | `active_workflow` in `.codex/sdlc.local.yaml` | `config` |
| 3 | The `task_type` mapping above | `task_type={type}` |
| 4 | Match scan over remaining recipes, alphabetical | `match:{name}` |
| 5 | Fall back to `default` | `fallback` |

Two subtleties that exist because they were bugs once:

- **Rule 3 vetoes, rule 4 selects.** A `match:` constraint under rule 3 only fires when the
  diff *contradicts* the classified type (a 600-LOC change described as a "fix" falls
  through to rule 5). A constraint that cannot be measured has nothing to contradict.
- **An unmeasurable diff is unknown, not small.** On a freshly created branch `LOC_TOUCHED`
  is 0, which would satisfy every ceiling in the recipe set and hand a brand-new feature the
  `hotfix` pipeline. `loc_touched_*` constraints are therefore never satisfied while
  `diff_scope == "prospective"`.

Classification is language-aware. `терміново виправити продакшн` → `hotfix`,
`оновити документацію` → `docs`, `refactoring done` → `refactor`, while `суперрефакторинг`
and `newsletter` correctly match nothing (patterns use `(?<![\p{L}\p{N}])` rather than
`\b`, which cannot assert a boundary next to a non-Latin character). When several types
match, a fixed precedence decides: `urgently refactor the broken payment fix` → `hotfix`.

Override with `--type=NAME` or `--workflow=NAME`. An explicitly named recipe is never
second-guessed.

### Git flow and branching

`scripts/detect-git-flow.sh` infers the branching model from topology, git config and
documented conventions, then the run stops at a gate before writing anything:

```
🌿 Git flow: git-flow (confidence: high, from topology:develop-branch)
   Task type: hotfix   Branch: hotfix/null-pointer-in-payment-handler
   Base: main → PR targets main, back-merge into develop
   create / continue / rename / change type / abort?
```

The PR base comes from the task type and the detected model, never from the repository
default — on a git-flow project that difference silently retargets a feature PR from
`develop` to `main`. When a hotfix or release requires a back-merge, the final summary says
so explicitly; the pipeline does not open that second PR for you.

The decision is cached in `.codex/.sdlc-git-flow.json`. Re-detect with `--redetect-git-flow`.
Full algorithm: `references/GIT-FLOW.md`.

### Skip rules

Measured against the detected base branch, conservative by design — when in doubt, the phase
runs:

| Rule | Fires when | Skips |
|---|---|---|
| `typo-fix` | description matches `^(typo\|fix typo\|rename .* to\|format)` and < 30 LOC | business_analysis |
| `whitespace-only` | diff is empty under `git diff -w` | business_analysis, qa |
| `config-only` | every changed path is `.env`/`.ya?ml`/`.json`/`.toml`/`.ini` and < 200 LOC | qa |
| `lightweight-no-db` | < 50 LOC, no migrations, no auth/secret/token paths | security (an inline secret scan is injected into development instead) |

Every rule that fires is printed and recorded in telemetry with its reason.

## What a run produces

```
docs/plans/{task_slug}/
├── _brief.md                     original request
├── 01-business-analysis.md       requirements, Gherkin, data model, edge cases
├── 02-development-plan*.md       the plan you approved (per aspect)
├── 02-development*.md            implementation report (per aspect)
├── 03-qa*.md                     tests added, pass/fail, coverage
├── 04-security.md                OWASP findings, fixes applied
├── 05-pr.md                      PR description
├── _subagent-events.jsonl        what the runtime actually ran (SubagentStop hook)
└── _telemetry.json               per-phase model, tokens, timings, decisions
```

Phase agents hand each other **files**, not context: every phase writes its full deliverable
to disk and returns a ≤2-3K-token summary. The orchestrator's context does not grow with the
size of the work.

`_telemetry.json` records `input_tokens`, `cached_input_tokens`, `output_tokens` and
`usage_source` per phase, plus the resolved stack, workflow, git-flow decision and every
skip rule that fired. Under `codex exec --json` the token counts are exact; interactively
they fall back to estimation and say so.

**No currency figures anywhere.** OpenAI publishes no per-token price for the Codex model
family — usage is billed as ChatGPT Credits — so budgets, caps and baselines are all in
output tokens. If prices appear, add `pricing.toml` and derive cost from the counts already
recorded; the telemetry shape does not change. See ADR-11.

## MCP servers and project runtimes

One stack ships an MCP server: Laravel Boost (`mcp/laravel-boost.toml`). Its command is a
launcher, not a fixed runtime, because Codex MCP config is static TOML while *how you run
artisan* is a property of the project:

| Setup | Resolves to |
|---|---|
| Laravel Sail | `vendor/bin/sail php artisan boost:mcp` |
| docker compose | `docker compose exec -T <service> php <artisan> boost:mcp` — service and in-container path are probed, not assumed |
| Laravel Herd | `herd php artisan boost:mcp` |
| System PHP | `php artisan boost:mcp` |
| Anything else | `mcp.laravel_boost.command` in `.codex/sdlc.local.yaml`, or `$SDLC_ARTISAN_RUNNER` |

A compose file that only carries postgres and redis while PHP runs on the host is
explicitly handled: the launcher requires a service that actually bears PHP before
choosing Docker.

Inspect the decision for any project:

```bash
bash scripts/laravel-boost-launcher.sh --explain
# command: herd php artisan boost:mcp
# reason:  Laravel Herd (herd on PATH)
```

`$sdlc-doctor` reports the same thing, plus whether `laravel/boost` is actually installed.
When nothing resolves the pipeline still runs — agents fall back to artisan through Bash;
only the Artisan-aware tools are lost.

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

Everything else — recipe selection, task typing, git-flow detection, skip rules, the
two-pass approval gate, the file-based handoff — behaves as it does upstream. The
`references/`, `workflows/` and `schemas/` trees are byte-identical to their originals apart
from paths and the token-vs-currency change.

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
bash scripts/verify-port.sh              # 8 structural checks, must stay green
bash hooks/test-enforce-agent-model.sh   # 8 hook behaviour tests
bash scripts/test-detect-git-flow.sh     # 48 git-flow detection tests
bash scripts/test-laravel-boost-launcher.sh  # 8 MCP runtime detection tests
bash scripts/test-task-typing.sh         # 13 task-type classification tests
bash scripts/test-schema-validation.sh    # workflow/stack schema validation tests
bash scripts/test-install.sh              # isolated installer end-to-end tests
bash scripts/check-verification-counts.sh # README/script count drift detector
```

CI (`.github/workflows/ci.yml`) runs this same suite on Ubuntu with Python 3.12,
plus ShellCheck and a non-blocking Markdown lint pass.
