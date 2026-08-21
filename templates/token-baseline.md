# Token Baseline

Measured output-token volume of SDLC pipeline runs. Read by `$sdlc-doctor` (step 4) and
used to detect regressions after a model, prompt, or routing change.

> **Why tokens and not money.** OpenAI publishes no per-token price for the Codex model
> family — usage is billed as ChatGPT Credits — so this pipeline never reports currency.
> See `docs/port-notes/01-DECISIONS.md` ADR-11.

**Status: not yet baselined.** Every token figure elsewhere in this repo — the batch
budget estimate in `skills/batch-pipeline/SKILL.md` step 3, the caps in `workflows/*.yaml` —
is an *estimate* derived from assumed volumes. Nothing below is measured yet. Treat the
estimates accordingly until this file carries real numbers.

## How to populate

Each `$sdlc-start` run writes `docs/plans/{task_slug}/_telemetry.json`. Aggregate across runs
of comparable size and update the `summary` block below.

Classify runs by size before averaging — a typo-fix and a billing module do not belong in the
same mean:

| Class | Rough shape |
|---|---|
| `small` | < 50 LOC touched, skip-rules usually trim phases |
| `medium` | one feature, a few files per aspect, full 5-phase pipeline |
| `large` | multi-aspect fan-out, migrations, > 500 LOC touched |

## What is and isn't counted

The token totals in telemetry carry `token_scope: "subagent_phases_only"`. They sum the
per-phase subagent spawns and **excludes the orchestrator's own consumption** — the
pipeline-orchestrator skill body, stack-profile globbing and parsing, workflow resolution and
schema validation, and the development-phase approval-gate exchanges, all of which run on the
session model.

So the numbers here are a floor, not a bill. When comparing against an Anthropic Console
invoice, expect the invoice to be higher; that gap is the orchestrator, not a metering bug.

## Summary

Replace the block below once at least 20 runs have been aggregated. `$sdlc-doctor` parses this
exact fenced block, tagged `json summary`.

```json summary
{
  "runs_aggregated": 0,
  "avg_output_tokens_per_medium_run": null,
  "p90_output_tokens_per_medium_run": null,
  "cache_hit_ratio": null,
  "token_scope": "subagent_phases_only",
  "last_updated": null
}
```

## Run log

One row per aggregated batch. Keep the newest at the top.

| Date | Runs | Class | Stack | Avg out-tok | p90 out-tok | Cache hit | Notes |
|---|---|---|---|---|---|---|---|
| — | 0 | — | — | — | — | — | No runs aggregated yet |
