# End-to-end validation — status

## Not yet run

M8 tasks 8.1 and 8.2 require a working `codex` binary. At port time the porting
machine had only a shim in `PATH`, so no live pipeline run was performed.

Everything below is what remains to be executed, in order. Do not treat the port
as validated until all of it passes.

### Blocked on a live Codex install

| Task | What it proves |
|---|---|
| PLAN.md 1.3 step 4 | A subagent spawns at all (`agents.enabled`) |
| PLAN.md 1.3 steps 5-6 | The real spawn payload shape; narrows the hook's key list and matcher |
| PLAN.md 1.3 step 7 | The declared tier is actually pinned, not just declared |
| PLAN.md 8.1 step 2 | Per-aspect stack resolution across 5 project shapes |
| PLAN.md 8.1 step 3 | Full pipeline: artifacts, tiers, branch, no enforcement log |
| PLAN.md 8.2 | The plan/approve/implement gate still stops and still switches roles |
| PLAN.md 7.1 step 3 | `batch-run.sh` end to end with real `codex exec` output |

### Already verified without Codex

| Check | Result |
|---|---|
| `scripts/verify-port.sh` | All 6 checks pass |
| `hooks/test-enforce-agent-model.sh` | 8 passed, 0 failed |
| `scripts/test-detect-git-flow.sh` | 48 passed, 0 failed |
| `scripts/test-task-typing.sh` | 13 passed, 0 failed |
| 48 agent roles | Valid TOML, required keys present, name matches filename |
| 19 stack profiles | Every agent reference resolves to a role file |
| 69 skills | Frontmatter present, `name:` matches directory |
| `batch-run.sh` | Creates convention-named worktrees, summarises on task failure |

## Deviations from PLAN.md taken during execution

1. **`sqlalchemy-patterns` collision.** The plan proposed merging the three
   copies into the `python-foundation` version. They turned out to be three
   genuinely different files, so they were kept and disambiguated instead:
   `sdlc-sqlalchemy-patterns`, `sdlc-fastapi-sqlalchemy-patterns`,
   `sdlc-flask-sqlalchemy-patterns`. Losing content is worse than an extra skill.

2. **`schemas/plugin.schema.json` deleted.** It validated a Claude Code plugin
   manifest, and ADR-02 removes plugins from the port entirely.

3. **Skills migration clobbered the ported orchestrator once.** The upstream
   `plugins/sdlc/skills/` tree contains `pipeline-orchestrator`, `batch-pipeline`
   and `architect-conventions`; a glob-and-copy loop restored the unported copies
   over the ported ones. Recovered from git and documented in `AGENTS.md`. Anyone
   re-running a bulk skills migration must exclude those three names.
