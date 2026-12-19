---
name: sync-agents
description: Sync SDLC custom subagent definitions (agents/*.toml) from all installed SDLC plugins into ~/.codex/agents/ (or .codex/agents/ with --project) so Codex spawns specialized stack architects and phase agents natively.
argument-hint: "[--project] [--prune] [--dry-run]"
---

# $sdlc:sync-agents

Codex discovers custom subagent TOML definitions from `~/.codex/agents/*.toml` (user scope) and `.codex/agents/*.toml` (project scope), rather than inside plugin cache directories.

This command copies all `# sdlc:plugin = ...` agent TOML files from your installed SDLC plugins into `~/.codex/agents/` (or `.codex/agents/` with `--project`), safely skipping any user-authored custom agents with the same name.

## Execution (script-first)

Run one Bash call and print its stdout verbatim:

```bash
r="${PLUGIN_ROOT:-${PLUGIN_ROOT:-}}"
if [ -n "$r" ] && [ -f "$r/scripts/sync-agents.sh" ]; then
  bash "$r/scripts/sync-agents.sh" $ARGUMENTS
else
  bash plugins/sdlc/scripts/sync-agents.sh --dev-root . $ARGUMENTS
fi
```

After syncing, start a new Codex session (or reload) so Codex picks up the updated custom agent definitions.
