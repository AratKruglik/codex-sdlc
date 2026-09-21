# SDLC 2.0 port decisions

These decisions supersede the assumptions in the initial v0.1 port where the
current Codex documentation or the upstream 2.0 architecture provides a stronger
contract. The historical decisions remain in `docs/port-notes/01-DECISIONS.md`.

## V2-ADR-01: ship one native all-stack plugin

Codex supports repository and personal plugin marketplaces, portable plugin
manifests, bundled skills and trusted plugin hooks. The distribution therefore
ships a native `codex-sdlc` plugin and a local marketplace manifest.

The upstream project has 24 separately installable providers. Codex does not
document automatic plugin dependency installation or a plugin manifest field for
custom agent TOMLs. This port packages the complete provider graph in one installed
snapshot while retaining all 24 provider boundaries in `references/providers.json`.
That preserves composition and automatic selection without depending on an
undocumented installation mechanism.

## V2-ADR-02: detect stacks independently of the skill catalog

The skill catalog is a discovery surface and may be shortened. It is not a reliable
provider inventory. `scripts/detect-stack.py` reads every stack profile, evaluates
its file rules, chooses the highest-priority owner independently for each aspect,
and resolves the selected providers' dependency closure.

An equal-priority tie for one aspect is an error. Foundations contribute skills but
never claim an aspect. The result includes selected profiles, providers, roles,
skills, missing dependencies and parse errors. Cache keys include the repository
path and the contents of every profile and the provider registry.

## V2-ADR-03: preserve provider roles through two delivery modes

The compatibility installer registers generated TOML roles under Codex's custom
agent directory. In that mode the named role file supplies its developer
instructions, model and reasoning effort.

Native plugin packaging does not document automatic registration of bundled custom
agent TOMLs. A native-only installation therefore dispatches a `default` subagent,
prepends the selected generated role instructions, and supplies the model and effort
declared by that role. This bundled-role mode is an explicit compatibility layer,
not silent substitution. Stack detection chooses the role in both modes.

`agents/*.toml` remains generated output. Upstream role sources and
`scripts/convert-agents.py` are the only inputs that may change it.

## V2-ADR-04: hooks reinforce orchestration and always fail open

Hooks cache detection, protect provider-owned configuration during an active run,
guard commits, dispatch formatters, check explicit model mismatches and record
lifecycle events. They return success on malformed input and on internal errors.
They may deny one supported tool call through a valid hook response, but a hook
process must never terminate the pipeline.

Codex asks the user to trust bundled hooks. Installation alone is not treated as
permission to execute them. Core correctness remains in the orchestrator and its
artifacts; hooks add timely checks.

## V2-ADR-05: use artifacts as the phase protocol

Each phase writes its complete deliverable under `docs/plans/{task_slug}/` and
returns a compact summary. The durable state file records resolved providers,
workflow selection, approvals, attempts and phase outcomes. Resume reuses those
decisions unless the user explicitly requests re-detection.

The development phase keeps the upstream two-pass gate: a planning role writes a
plan, the user reviews it, and an implementation role executes the accepted plan.
Backend plans publish frontend contracts. Concurrent implementation is allowed only
for disjoint declared paths. QA and report-only security can run in parallel because
their responsibilities do not overlap.

## V2-ADR-06: security reports, development fixes, QA verifies

The security role is report-only. Critical and high findings return to the selected
development role for remediation, after which QA verifies the fix. This keeps code
ownership with the framework specialist and prevents a reviewer from silently
changing the implementation it just assessed.

Provider security fragments are composed from the active provider dependency
closure. Unknown evidence never justifies skipping the security phase.

## V2-ADR-07: report only recognized usage

Codex transcript shapes are not a stable accounting API. Telemetry reads only a
recognized `turn.completed.usage` object and labels it `measured`. If that event is
absent, usage remains `unavailable`. A compact-summary character estimate is stored
separately and is never added to measured totals.

Budgets are token caps, not currency estimates. Parent-session usage is not assigned
to child phases, and missing data is not converted to zero-cost work.

## V2-ADR-08: synchronize from a pinned upstream release

The upstream baseline is branch `release/2.0.0`, commit
`4c09bc9658e2672683691ac476368c4a1c696b27`. `scripts/sync-upstream.py` refreshes
generated agents, profiles, convention skills, provider metadata and security
fragments. It must never overwrite the hand-ported core skills
`pipeline-orchestrator`, `batch-pipeline` and `sdlc-architect-conventions`.

`bash scripts/verify-port.sh` is the release gate for every synchronization or
manual port change.
