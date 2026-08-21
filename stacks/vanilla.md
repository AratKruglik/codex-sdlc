---
stack: vanilla
priority: 0
detect:
  any: ["*"]
source_plugin: sdlc
---

# Vanilla Stack Profile

Fallback profile. Always matches. Loses to any framework profile with higher `priority`.

## Agents per phase

- business_analysis: business_analyst
- development: developer
- qa: qa_engineer
- security: security_analyst
- documentation: document_writer

## Convention skills to apply

(none)

## Extra phases

(none)

## Phase prompts injection

(none — base prompts in pipeline-orchestrator are used as-is)

## Pre-phase commands

(none)

## Post-pipeline checks

(none — vanilla pipeline assumes the project has its own test/lint scripts that the user invokes manually)
