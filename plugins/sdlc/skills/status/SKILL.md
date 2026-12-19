---
name: status
description: Show the active SDLC pipeline run — task, branch, one line per phase and the cost so far. Read-only; works in Codex CLI, IDE, and desktop app.
---

# $sdlc:status

Plain-text snapshot of the run recorded in `.codex/.sdlc-run-active.json`, using phase markers: `·` pending, `▶` running, `⏸` waiting, `✓` completed, `✗` failed, `–` skipped.

## Execution (script-first)

Run one Bash call and print its stdout verbatim:

```bash
bash "${PLUGIN_ROOT}/scripts/run-status.sh" --project-root .
```

Development checkout fallback: `bash plugins/sdlc/scripts/run-status.sh --project-root .`. With no active run it prints `SDLC: no active run`. Costs come from `scripts/usage-report.sh`; the script exits 3 when `jq` is missing — report that and stop.
