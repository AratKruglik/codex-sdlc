# Model Routing & Reasoning Effort Analysis (Codex)

How all 37 subagents in `codex-sdlc` are routed across OpenAI Codex's GPT-6 model tiers and reasoning-effort levels, why model tiering delivers an even larger efficiency win on Codex than on Claude Code, and how Codex's harness unlocks two capabilities that Claude Code could not implement.

---

## 1. Summary

`codex-sdlc` routes 37 specialist agents across three OpenAI GPT-6 model tiers (`gpt-6.3-astra`, `gpt-6.2-sol`, `gpt-6-luna`) and four reasoning-effort levels (`xhigh`, `high`, `medium`, `low`).

Two Codex-native harness capabilities make this routing strictly stronger than the `claude-sdlc` v3.0.0 original:

1. **Per-dispatch `reasoning_effort` (closes Claude Code's §6 API constraint).** In Claude Code, `effort` could only be read from agent frontmatter — so a development architect's planning pass and implementation pass were forced to share `effort: medium`. In Codex, `spawn_agent` accepts **both** `model` and `reasoning_effort` per invocation (when `fork_turns: "none"`). Development architects now run **`gpt-6.3-astra` / `high`** for planning and **`gpt-6.2-sol` / `medium`** for implementation — zero duplicated agent files.
2. **Full-pipeline telemetry via `PostModelRequest` (closes Claude Code's D7 blind spot).** In Claude Code, only subagent transcripts could be metered; the orchestrator's own consumption was invisible (`cost_scope: "subagent_phases_only"`). Codex's `PostModelRequest` hook reports exact `token_usage` (`input_tokens`, `cached_input_tokens`, `output_tokens`, `reasoning_output_tokens`) for **every** model request — both subagents and the orchestrator main thread (`cost_scope: "full_pipeline_including_orchestrator"`).

---

## 2. Codex Model Economics (December 2026)

Verified against official OpenAI Codex Pricing (`developers.openai.com/codex/codex-manual.md`, Standard speed):

| Tier | Model ID | Input / MTok | Cached Input / MTok | Output / MTok | Credits (In / Cached / Out) | ChatGPT Plus 5h Allowance |
|---|---|---|---|---|---|---|
| **Flagship** | `gpt-6.3-astra` | $8.00 | $0.40 (5%) | $40.00 | 200 / 10 / 1,000 | 18–150 msgs |
| **Balanced** | `gpt-6.2-sol` | $2.00 | $0.10 (5%) | $10.00 | 50 / 2.5 / 250 | 17–180 msgs |
| **Mid-Fast** *(optional)* | `gpt-6.1-terra` | $1.00 | $0.05 (5%) | $5.00 | 25 / 1.25 / 125 | 35–285 msgs |
| **Fast** | `gpt-6-luna` | $0.10 | $0.01 (10%) | $0.50 | 2.5 / 0.25 / 12.5 | 350–3,000 msgs |

### Why tiering matters *more* on Codex

| Ratio | Claude Code (`claude-sdlc` v3.0.0) | OpenAI Codex (`codex-sdlc` v3.0.0) |
|---|---|---|
| Flagship : Balanced | Opus $5 : Sonnet $2 = **2.5×** | Astra $8 : Sol $2 = **4.0×** |
| Balanced : Fast | Sonnet $2 : Haiku $1 = **2.0×** | Sol $2 : Luna $0.10 = **20.0×** |
| Flagship : Fast | Opus $5 : Haiku $1 = **5.0×** | Astra $8 : Luna $0.10 = **80.0×** |
| Cache write surcharge | 1.25× input | **None (1.0×)** |
| Cache read discount | 90% off (0.10×) | **95% off (0.05×)** on Astra/Sol/Terra |

Because `gpt-6.3-astra` costs **4×** `gpt-6.2-sol` and **80×** `gpt-6-luna`, leaving an entire pipeline on a single flagship session model burns 3× more USD and exhausts Plus/Business 5-hour allowances rapidly. Routing each phase to its exact capability tier preserves flagship reasoning where mistakes compound (BA, Dev Plan, Security) while moving bulk implementation, QA, and PR assembly onto Sol and Luna.

---

## 3. Two-Layer Model & Effort Enforcement

Codex resolves a subagent's model and reasoning effort in this precedence order:

1. Custom agent `.toml` `model` and `model_reasoning_effort` (highest priority)
2. Explicit `spawn_agent` parameters (`model`, `reasoning_effort`) — **only honored when `fork_turns` is `"none"` or a positive integer**
3. `[agents]` defaults in `config.toml` (`default_subagent_model`, `default_subagent_reasoning_effort`)
4. Parent session model & reasoning effort

Because `.toml` values override explicit spawn parameters, `codex-sdlc` uses a clean split:

- **Single-tier agents (11 agents)** — `business-analyst`, `product-researcher`, `security-analyst`, `qa-engineer`, `document-writer`, and all 6 database specialists (`artisan-specialist`, `doctrine-specialist`, `efcore-specialist`, `django-migrations-specialist`, `alembic-specialist`, `flask-migrate-specialist`) — pin `model` and `model_reasoning_effort` directly inside their `.toml` file.
- **Two-tier development architects (26 agents)** — `developer` + 25 stack architects — omit bare `model` / `model_reasoning_effort` in `.toml` and declare structured headers:
  ```toml
  # sdlc:tier_mode = two-tier
  # sdlc:model = gpt-6.2-sol
  # sdlc:model_plan = gpt-6.3-astra
  # sdlc:effort = medium
  # sdlc:effort_plan = high
  ```
- **Layer 1 (Orchestrator, Step 3b-3 / 3c):** Reads the `.toml` headers and calls `spawn_agent(agent_type=..., model=..., reasoning_effort=..., fork_turns="none", message="Phase N/M: ... [pass:plan|implement]\n\n...")`.
- **Layer 2 (`PreToolUse(Agent)` hook `hooks/enforce-agent-model.sh`):** Intercepts every `spawn_agent` call, inspects the pass marker (`[pass:plan]` vs `[pass:implement]`), and rewrites `model`, `reasoning_effort`, and `fork_turns: "none"` via `updatedInput` if any parameter drifts.

### Overriding Tiers Without Editing Plugins

Users on ChatGPT Free/Go, older CLI builds, or custom API budgets can remap any logical tier via environment variables:

```bash
export SDLC_MODEL_FLAGSHIP=gpt-6.2-sol    # default: gpt-6.3-astra
export SDLC_MODEL_BALANCED=gpt-6.1-terra  # default: gpt-6.2-sol
export SDLC_MODEL_FAST=gpt-6-luna         # default: gpt-6-luna
```

`$sdlc:doctor` surfaces active overrides clearly.

---

## 4. Estimated Cost for a Medium Feature

Estimated standard-speed USD cost and Codex credits before prompt-cache savings (with 95% cache-read discount on Astra/Sol, real cached runs are typically 40–55% lower):

| Phase | Agent | Model / Effort | Est. Tokens (in / out) | Est. USD (uncached) | Est. Credits |
|---|---|---|---|---|---|
| 1. BA | `business-analyst` | `gpt-6.3-astra` / `high` | 40K / 3K | ~$0.44 | ~11.0 |
| 2a. Dev — Plan | stack architect | `gpt-6.3-astra` / `high` | 70K / 4K | ~$0.72 | ~18.0 |
| 2b. Acceptance Tests | `qa-engineer` | `gpt-6.2-sol` / `medium` | 50K / 4K | ~$0.14 | ~3.5 |
| 2c. Dev — Implement | stack architect | `gpt-6.2-sol` / `medium` | 220K / 12K | ~$0.56 | ~14.0 |
| 3a. QA | `qa-engineer` | `gpt-6.2-sol` / `medium` | 100K / 6K | ~$0.26 | ~6.5 |
| 3b. Security (∥ QA) | `security-analyst` | `gpt-6.3-astra` / `xhigh` | 40K / 5K | ~$0.52 | ~13.0 |
| 4. Docs / PR | `document-writer` | `gpt-6-luna` / `low` | 20K / 2K | ~$0.003 | ~0.08 |
| **Total (Tiered)** | | **Astra · Sol · Luna** | **540K / 36K** | **~$2.64** | **~66 cr** |
| **Total (Uniform Astra)** | | `gpt-6.3-astra` everywhere | 540K / 36K | **~$5.76** | **~144 cr** |
| **Total (Tiered + ~60% cache)** | | **Real typical run** | | **~$1.45** | **~36 cr** |

**Savings:** ~54% uncached (~65% on heavy implementation/QA runs) vs uniform flagship Astra, while preserving flagship `gpt-6.3-astra` reasoning for BA (`high`), Dev Planning (`high`), and OWASP Security (`xhigh`).

---

## 5. Measured Telemetry & Calibration

Every run writes exact per-request measurements to `docs/plans/{slug}/_usage.jsonl` via `PostModelRequest` (`hooks/model-usage.sh`) and aggregates them into `docs/plans/{slug}/_telemetry.json` via `scripts/finalize-telemetry.sh`.

Run `$sdlc:doctor` to seed and track `<repo>/docs/cost-baseline.md` from your own measured runs.
