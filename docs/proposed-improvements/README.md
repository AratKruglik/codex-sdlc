# Proposed Improvements

This document records the improvements identified during the August 2026 project review.
They are intentionally ordered by user impact and risk rather than implementation effort.

## P0 — Repair the Doctor Skill Contract

`skills/sdlc-doctor/SKILL.md` contains malformed path references and incomplete prose in
its dependency-preflight and stack-discovery instructions. This can cause an agent to look
in the wrong location or skip a diagnostic step.

### Work

- Restore the complete `{SDLC_HOME}` paths and the intended tool references.
- Review the entire skill for similarly truncated substitutions and malformed Markdown.
- Add a regression check that validates required path fragments and Markdown structure for
  first-party command skills.

### Done when

- `$sdlc-doctor` has an unambiguous, executable dependency and stack-discovery procedure.
- The regression check fails on the previously malformed fragments.

## P0 — Validate Workflows and Stack Profiles Semantically

`scripts/verify-port.sh` currently verifies workflow files by checking only for `name:` and
`phases:`. The repository already ships JSON Schemas, but the verification script does not
parse YAML or validate the schemas. Invalid syntax, unknown keys, and invalid value types can
therefore pass verification.

### Work

- Parse every workflow YAML file and validate it against `schemas/workflow.schema.json`.
- Parse stack-profile frontmatter and validate it against `schemas/stack.schema.json`.
- Keep the existing agent-reference validation, but base it on parsed profile data where
  possible rather than regular-expression extraction.
- Add negative fixtures for malformed YAML, unknown properties, wrong types, and invalid
  phase definitions.

### Done when

- `bash scripts/verify-port.sh` rejects invalid workflows and stack frontmatter.
- Tests cover both valid repository fixtures and representative invalid fixtures.

## P1 — Add Continuous Integration

The repository has no CI configuration, so regressions are only found when a developer runs
the local checks manually.

### Work

- Add a GitHub Actions workflow for pushes and pull requests.
- Run the complete local verification suite:
  - `bash scripts/verify-port.sh`
  - `bash hooks/test-enforce-agent-model.sh`
  - `bash scripts/test-detect-git-flow.sh`
  - `bash scripts/test-laravel-boost-launcher.sh`
  - `bash scripts/test-task-typing.sh`
- Add lightweight static checks when their tools are available, such as ShellCheck and
  Markdown linting.
- Pin the runtime versions used by CI and document them for contributors.

### Done when

- A pull request receives a reproducible pass/fail signal without manual intervention.
- CI failures point to the exact failing command.

## P1 — Test the Installer in an Isolated Environment

The installer changes an operator's Codex home and skill-discovery root, but it has no
dedicated end-to-end test. This is a high-risk boundary because an install can appear to
succeed while leaving stale links, a partial configuration, or an unreadable skill root.

### Work

- Add a shell test that uses temporary `CODEX_HOME` and `SKILLS_ROOT` directories.
- Test a first installation and a repeat installation for idempotency.
- Test both `INSTALL_MODE=link` and `INSTALL_MODE=copy`.
- Verify agent registration, hooks configuration, the `sdlc-home` pointer, and discovery-root
  readability.
- Clearly document that dry-run mode is enabled with `DRY_RUN=1`, or add a supported
  `--dry-run` flag and test it.

### Done when

- The installer can be tested without accessing a real user home directory.
- Re-running the installer is proven not to duplicate or corrupt its managed configuration.

## P1 — Prevent Contract Drift Between Skills

The orchestrator, Doctor command, schemas, README, and test scripts all describe parts of
the same runtime contract. The Doctor-skill defect shows that copied instructions can drift.

### Work

- Identify shared contract data: runtime dependency location, discovery paths, stack registry,
  command names, and verification commands.
- Move stable, machine-readable data into one canonical source where feasible.
- Generate or validate the duplicated references in skills and documentation.
- Keep procedural explanations in skills, but avoid duplicating mutable path and command
  details.

### Done when

- A changed contract has one authoritative source.
- Automated checks detect stale references in user-facing instructions.

## P2 — Complete Port-Hygiene and Documentation Consistency Checks

Several small inconsistencies weaken trust in the port even though core tests pass. For
example, the README says there are six structural checks while `verify-port.sh` contains
seven, and workflow schema metadata still refers to upstream Claude-SDLC paths.

### Work

- Correct the README verification count and keep it synchronized with the script.
- Replace obsolete upstream paths and identifiers in schema metadata, comments, examples,
  and test headers where they are no longer intentional historical references.
- Add a focused port-hygiene check for stale active-path references, while allowing clearly
  labelled historical documentation in `docs/port-notes/`.

### Done when

- Documentation, schemas, and executable checks describe the same current repository layout.
- Remaining upstream references are intentional, clearly labelled historical context.

## Suggested Delivery Order

1. Repair the Doctor contract and add its regression test.
2. Implement YAML/schema validation and negative fixtures.
3. Add isolated installer tests.
4. Add CI to run the strengthened local suite.
5. Consolidate shared contract data and complete port-hygiene cleanup.

This order makes the existing verification reliable before making it mandatory in CI, then
reduces the chance of future documentation and runtime drift.
