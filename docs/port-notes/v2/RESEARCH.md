# Codex harness and SDLC 2.0 research

Research date: 2026-09-21. Research order: official Codex documentation, then
upstream release, then implementation. No installed-client behavior is treated
as the general product specification.

## Sources and scope

The official [documentation index](https://learn.chatgpt.com/docs/llms.txt) and
[complete documentation export](https://learn.chatgpt.com/docs/llms-full.txt)
were retrieved. The harness-related sections reviewed cover instructions,
skills, plugins, configuration, agents, hooks, MCP, permissions, worktrees,
non-interactive execution, SDKs and App Server. The export also contains unrelated
ChatGPT administration and product guides; retrieving it is not a claim that
every unrelated guide is relevant to this port.

Upstream baseline: `AratKruglik/claude-sdlc`, branch `release/2.0.0`, commit
`4c09bc9658e2672683691ac476368c4a1c696b27`. Local HEAD was verified against
`git ls-remote`. Reviewed release notes, architecture, all provider manifests,
stack contracts, converters, phase agent changes, workflow resolver, orchestration,
guards, telemetry, stack detection and tests. Existing untracked proposal and
superpowers documents in this checkout are user work and are left untouched.

## Capability comparison and port decisions

| Area | Documented Codex capability | Port consequence |
|---|---|---|
| Instructions | Hierarchical AGENTS.md, nearer instructions override earlier guidance; size budget | Preserve project instructions and explicit command overrides |
| Skills | Explicit and implicit matching, progressive disclosure, real paths; catalog can be truncated | Resolve selected conventions to files; absence from a shortened catalog is not proof of absence |
| Plugins | Portable root manifest and compatibility manifest, repo/personal marketplaces, project enablement, installed snapshots | Native marketplace is viable; old ADR-02/06/09 claims are historical |
| Provider discovery | No documented native `stack.md` router | Keep detection, priorities, aspect ownership and dependency composition in SDLC |
| Custom agents | Standalone TOML with name, description, developer instructions, model and effort | Generate roles from upstream; do not invent a plugin-manifest agents field |
| Model resolution | Role file settings win over the previously resolved spawn/default/parent values | Role is authoritative; distinguish declared from observed model |
| Delegation | Explicit user or applicable skill/project instruction can request subagents | The orchestrator explicitly delegates; ordinary skill activation does not start a full pipeline |
| Hooks | Lifecycle events, tool aliases, input rewrite, trusted plugin hooks, plugin root/data variables | Port event payloads; installation does not grant hook trust |
| MCP | STDIO and HTTP, OAuth, plugin servers, per-server/tool controls | Preserve Laravel runtime launcher; availability is checked, never assumed from config |
| Isolation | Subagents inherit sandbox; worktrees isolate files, ordinary subagents share them | Sequential writers by default; parallel QA/report-only security; disjoint plans required for concurrent architects |
| Automation | exec JSONL and final JSON Schema; SDK and App Server | Keep markdown orchestration; use supported output events for exact usage |
| Persistence | Host history/compaction is distinct from workflow state | Persist SDLC decisions and pass outcomes atomically for resume |

Sources: [AGENTS.md](https://learn.chatgpt.com/docs/agent-configuration/agents-md),
[skills](https://learn.chatgpt.com/docs/build-skills),
[plugin packaging](https://developers.openai.com/plugins/build/plugins),
[subagents](https://learn.chatgpt.com/docs/agent-configuration/subagents),
[hooks](https://learn.chatgpt.com/docs/hooks),
[MCP](https://learn.chatgpt.com/docs/extend/mcp),
[worktrees](https://learn.chatgpt.com/docs/environments/git-worktrees),
[exec](https://learn.chatgpt.com/docs/non-interactive-mode),
[App Server](https://learn.chatgpt.com/docs/app-server),
[configuration](https://learn.chatgpt.com/docs/config-file/config-reference).

## Philosophy to preserve

The core coordinates; providers declare capabilities rather than modifying the
core. Foundations supply reusable language knowledge without claiming an aspect.
Highest priority wins separately for backend, frontend and database. An Inertia
provider can beat Vue for frontend ownership while still using Vue conventions.
Next.js owns both application aspects; it should not result in two simultaneous
architects modifying the same project. Equal-priority ambiguity is an error.

Artifacts, not growing chat context, connect phases. Plans are reviewable before
implementation. Backend plans publish the frontend contract. Unknown evidence
never justifies a skip. Failures and retries belong to individual dispatches,
not the entire parallel group. Security findings and security fixes are separate
responsibilities. Telemetry distinguishes actual observations, estimates and
missing information. A resumable run retains decisions rather than reclassifying
the task after a crash.

## Adaptations rather than blind copies

- Native plugin installation, activation, skill selection and agent registration
  are separate operations. Do not claim a package is installed merely because
  its files exist. Keep the explicit installer as a supported all-stack setup.
- Native plugin dependency auto-install and native loading of plugin `agents/`
  are not established by the reviewed packaging specification. Self-contained
  generated bundles and a role bootstrap bridge must cover these gaps.
- Claude `paths`, `user-invocable`, `memory`, `maxTurns` and `Skill` tool allowlists
  are not equivalent Codex contracts. Keep scope/iteration discipline in role
  instructions and map invocation policy to Codex skill metadata.
- Codex `agent_type` and `message` differ from Claude dispatch fields. A human
  phase label belongs in the message and telemetry; do not send unsupported tool
  arguments. Named role collisions must be diagnosed, not silently substituted.
- Transcript format is explicitly unstable. Claude message-id usage summation
  cannot be copied. Read only recognized Codex usage shapes and retain an
  unavailable state; parent-session totals must not be attributed to children.
- Hooks return success on every path, including malformed input. Guard decisions
  can deny a specific supported tool operation using JSON; hook crashes must
  never terminate the pipeline. Hooks are supplementary, not a sandbox boundary.
- Keep token budgets. Do not import Claude dollar pricing or imply token counts
  are a bill. Separate nested work and missing usage from measured totals.
- Project-local recipes are validated identically to bundled recipes. Conditions
  use a tiny grammar, never eval. Unknown complexity runs conservatively.
- A report-only security agent still needs workspace-write to save its report.
  This is instruction-scoped, like the existing planning role (ADR-04).

## Implementation status

1. Generated agents, provider profiles, convention skills and security fragments
   have been refreshed from the pinned release; the three ported core skills are
   explicitly excluded from migration.
2. Deterministic provider/dependency resolution and a content-invalidated cache are
   implemented in `scripts/detect-stack.py`.
3. Parallel workflows, conditional members, resume state, security fix/verify
   passes, post-check repair and backend-plan contracts are in the orchestrator.
4. Codex lifecycle hooks implement stack caching, targeted guards, dispatch
   attribution and conservative usage accounting.
5. The complete all-stack distribution is packaged as a reproducible native Codex
   marketplace plugin. The existing installer remains the named-role bridge.
6. Detector, hook, installer, schema, marketplace and full port checks form the
   verification gate. Runtime behavior that depends on a newly trusted hook session
   remains visible through `$sdlc-doctor` and run telemetry.
