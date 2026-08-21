# codex-sdlc

Universal SDLC orchestrator for Codex. The pipeline lives in
`skills/pipeline-orchestrator/SKILL.md`; stack profiles in `stacks/` register
frameworks; agent roles in `agents/` are generated — never edit them by hand.

## Rules for anyone working in this repo

- `agents/*.toml` is generated output. Edit the source agent in the upstream
  claude-sdlc repo and re-run `scripts/convert-agents.py`.
- Documentation is written in English.
- Every change must leave `bash scripts/verify-port.sh` passing.
- Hooks must exit 0 on every path. A hook that blocks the pipeline is a bug.
- Model tiers are decided in `docs/port-notes/01-DECISIONS.md` ADR-03. Do not
  introduce a new model name without updating that ADR.
- The planning pass of the development phase runs with `workspace-write` and is
  restricted to writing its plan file by instruction only (ADR-04). If you see it
  touch project source, that is a bug in the gate, not a style issue.

> **Do not re-run the skills migration over a ported core skill.** `pipeline-orchestrator`,
> `batch-pipeline` and `sdlc-architect-conventions` exist in the upstream `plugins/sdlc/skills/`
> tree too. A migration loop that globs `plugins/*/skills/*/SKILL.md` and writes to
> `skills/<name>/` will silently restore the upstream copy over the ported one. Exclude
> those three names, or copy them first and never again.
