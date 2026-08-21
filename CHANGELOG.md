# Changelog

## 0.1.0 — initial Codex port

Ported from AratKruglik/claude-sdlc (Claude Code marketplace, v1.4.1).

### Behaviour preserved
- 5-phase pipeline with per-aspect stack resolution across 19 profiles
- Two-pass development phase with human approval gate
- Git-flow detection, task typing, PR base selection (61 tests still green)
- Skip-rules, workflow recipes, run marker, off-roster agent denial
- Compact handoff contract — full artifacts on disk, summaries in context

### Behaviour changed
- 24 plugins collapsed into one flat repository (ADR-02)
- Entry points are skills, not slash commands (ADR-08)
- Stack discovery reads `stacks/`, not a plugin cache glob (ADR-07)
- Skills carry an `sdlc-` prefix; there is no `plugin:skill` namespacing (ADR-09)
- Accounting is in output tokens, not USD (ADR-11)
- Batch isolation is a git-worktree script, not a tool parameter (ADR-13)
- Batch branches now follow the project's naming convention (was a documented
  limitation upstream)
- 16 per-plugin formatter hooks became one dispatcher + a table (ADR-10)
- `security-init` output is consumed by our own security phase; there is no
  external security-guidance plugin on Codex

### Behaviour gained
- `SubagentStop` telemetry records the model the runtime actually ran, and Step
  5-reconcile prints a loud warning when it disagrees with the declared tier
- JSON Schema validation of phase output under `codex exec` (ADR-12)
- Exact token counts from `turn.completed.usage` instead of `chars / 4` estimates

### Known gaps
- The spawn tool's payload shape is not documented by OpenAI. The model-pinning
  hook matches on five candidate keys and fails open. Observe the real payload
  once and narrow it — `docs/port-notes/PLAN.md` task 1.3 steps 5-7.
- No live verification has been run: `codex` was not installed on the porting
  machine. Everything here is structurally verified, not behaviourally.
