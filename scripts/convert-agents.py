#!/usr/bin/env python3
"""Convert Claude Code agent definitions (.md + YAML frontmatter) into Codex
agent role files (.toml).

Reads:  <src>/plugins/*/agents/*.md
Writes: <out>/agents/<agent_name>.toml
        <out>/agents/<agent_name>_plan.toml   (only when `model_plan:` is present)

Why two files for one agent: a Claude Code agent carries both `model:` and
`model_plan:`, and the orchestrator picks between them per pass. A Codex agent
role file has a single `model` key, so the two-pass development phase needs two
roles. The `_plan` role is spawned for Pass 1 and the base role for Pass 2.

Stdlib only. Python 3.9+.

Usage:
    python3 convert-agents.py --src /path/to/claude-sdlc --out /path/to/codex-sdlc
    python3 convert-agents.py --src . --out ../codex-sdlc --dry-run
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# Claude Code tier -> Codex model. See 01-DECISIONS.md (ADR-03).
MODEL_MAP = {
    "opus": "gpt-5.6-sol",
    "sonnet": "gpt-5.6-terra",
    "haiku": "gpt-5.6-luna",
    "fable": "gpt-5.6-terra",
}

# Claude Code effort -> Codex model_reasoning_effort. Codex accepts
# minimal | low | medium | high | xhigh.
EFFORT_MAP = {
    "low": "low",
    "medium": "medium",
    "high": "high",
    "xhigh": "xhigh",
    "minimal": "minimal",
}

WRITE_TOOLS = {"Edit", "Write", "NotebookEdit"}
EXEC_TOOLS = {"Bash"}


class ConversionError(Exception):
    pass


def split_frontmatter(text: str) -> tuple[str, str]:
    """Return (frontmatter_block, body). Raises if no frontmatter."""
    if not text.startswith("---"):
        raise ConversionError("file does not start with '---'")
    end = text.find("\n---", 3)
    if end == -1:
        raise ConversionError("unterminated frontmatter block")
    fm = text[3:end]
    body = text[end + 4 :].lstrip("\n")
    return fm, body


def parse_frontmatter(fm: str) -> dict:
    """Minimal YAML subset parser: scalar keys plus one block scalar (`key: |`).

    Sufficient for this repo's agent frontmatter, which uses only
    `key: value`, `key: [a, b]`, and `description: |` block scalars.
    """
    out: dict = {}
    lines = fm.split("\n")
    i = 0
    while i < len(lines):
        line = lines[i]
        if not line.strip() or line.lstrip().startswith("#"):
            i += 1
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$", line)
        if not m:
            i += 1
            continue
        key, value = m.group(1), m.group(2).strip()
        if value in ("|", "|-", ">", ">-"):
            block: list[str] = []
            i += 1
            while i < len(lines):
                nxt = lines[i]
                if nxt.strip() and not nxt.startswith(("  ", "\t")):
                    break
                block.append(nxt[2:] if nxt.startswith("  ") else nxt)
                i += 1
            out[key] = "\n".join(block).strip("\n")
            continue
        out[key] = value
        i += 1
    return out


def parse_tools(raw: str) -> list[str]:
    if not raw:
        return []
    raw = raw.strip()
    if raw.startswith("[") and raw.endswith("]"):
        raw = raw[1:-1]
    return [t.strip() for t in raw.split(",") if t.strip()]


def derive_sandbox_mode(tools: list[str]) -> str:
    """Codex has no per-tool allowlist; sandbox_mode is the closest control.

    read-only      -> agent never edits or executes
    workspace-write-> agent edits files (and may run commands)
    """
    if any(t in WRITE_TOOLS for t in tools) or any(t in EXEC_TOOLS for t in tools):
        return "workspace-write"
    return "read-only"


def mcp_servers_from_tools(tools: list[str]) -> list[str]:
    """`mcp__laravel-boost__artisan` -> `laravel-boost`."""
    servers = []
    for t in tools:
        m = re.match(r"^mcp__([^_]+(?:[-_][^_]+)*?)__", t)
        if m and m.group(1) not in servers:
            servers.append(m.group(1))
    return servers


def toml_basic_string(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    escaped = escaped.replace("\n", "\\n").replace("\r", "").replace("\t", "\\t")
    return f'"{escaped}"'


def toml_multiline_string(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"""', '\\"\\"\\"')
    if escaped.endswith('"'):
        escaped += "\\\n"
    return '"""\n' + escaped + '\n"""'


def first_paragraph(description: str) -> str:
    """Codex shows `description` when choosing an agent — keep it one line.

    The Claude Code description embeds <example> blocks and 'Do NOT use' lists;
    those belong in developer_instructions, not in the selection hint.
    """
    for chunk in description.split("\n\n"):
        chunk = chunk.strip()
        if chunk and not chunk.startswith(("<example>", "Do NOT")):
            text = " ".join(chunk.split())
            break
    else:
        text = " ".join(description.split())
    # The 'Do NOT use for:' list is selection noise once the orchestrator routes
    # deterministically from the stack profile; keep it out of the hint.
    text = text.split("Do NOT use for:")[0].strip()
    return text[:400].rstrip()


PLAN_PASS_DIRECTIVE = """

## Pass discipline — PLANNING PASS ONLY

You are the planning variant of this role. You produce an implementation plan
and you do NOT create, edit, or delete any project source file.

The single file you may write is the `detailed_output_path` given in the
PER-CALL CONTEXT trailer (`docs/plans/{task_slug}/02-development-plan*.md`).
Write the plan there and return the compact summary. The implementation variant
of this role runs after a human approves your plan.

This restriction is instruction text, not a sandbox guarantee: writing the plan
file requires `workspace-write`, and Codex `sandbox_mode` has no per-path
allowlist. Treat it as binding anyway — the approval gate is worthless if the
planning pass has already changed the code it is proposing to change.
"""


def agent_toml(
    *,
    name: str,
    description: str,
    model: str,
    effort: str,
    sandbox_mode: str,
    mcp_servers: list[str],
    body: str,
    source_path: str,
) -> str:
    lines = [
        f"# Generated by convert-agents.py from {source_path}",
        "# Do not edit by hand — edit the source .md and re-run the converter.",
        "",
        f"name = {toml_basic_string(name)}",
        f"description = {toml_basic_string(description)}",
        f"model = {toml_basic_string(model)}",
        f"model_reasoning_effort = {toml_basic_string(effort)}",
        f"sandbox_mode = {toml_basic_string(sandbox_mode)}",
    ]
    if mcp_servers:
        rendered = ", ".join(toml_basic_string(s) for s in mcp_servers)
        lines.append("")
        lines.append(f"# Source agent restricted tools to these MCP servers: [{rendered}]")
        lines.append("# Enable them for this role in config.toml under [mcp_servers].")
    lines.append("")
    lines.append(f"developer_instructions = {toml_multiline_string(body)}")
    lines.append("")
    return "\n".join(lines)


def convert_file(md_path: Path, src_root: Path) -> list[tuple[str, str]]:
    """Return a list of (filename, toml_text) for one source agent."""
    text = md_path.read_text(encoding="utf-8")
    fm_raw, body = split_frontmatter(text)
    # Codex reads AGENTS.md; the source filename below is an upstream compatibility token.  # port-ok
    body = body.replace("CLAUDE.md", "AGENTS.md")  # port-ok
    # Skills live in one flat namespace and all carry the sdlc- prefix (ADR-09).
    body = body.replace("sdlc:architect-conventions", "sdlc-architect-conventions")
    body = body.replace("architect-conventions", "sdlc-architect-conventions")
    body = body.replace("sdlc-sdlc-architect-conventions", "sdlc-architect-conventions")
    fm = parse_frontmatter(fm_raw)
    # Capability fields are not native Codex agent settings. Preserve their useful
    # semantics in instructions rather than emitting unsupported TOML keys.
    body = body.replace('invoke the `Skill` tool', 'read the selected SKILL.md file')
    body = body.replace('you have no `Edit` tool', 'your instructions prohibit source edits')
    body = body.replace('Generated by claude-sdlc', 'Generated by codex-sdlc')  # port-ok
    body = body.replace(
        "is preloaded into your context by this agent's `skills:` frontmatter",
        "is supplied by the orchestrator; read its SKILL.md before implementation",
    )
    if fm.get('maxTurns'):
        body += ('\n\n## Bounded execution\n\nThe upstream turn budget is '
                 + fm['maxTurns'] + '. Codex does not enforce this field. Keep work bounded; '
                 'if you cannot complete, write the evidence and return STATUS: incomplete-blocked. '
                 'Never represent a truncated or unfinished pass as completed.\n')
    if fm.get('memory'):
        body += ('\nProject knowledge is carried by AGENTS.md and the task artifacts. '
                 'Do not assume a Claude-style per-agent memory store exists.\n')

    agent_name = fm.get("name") or md_path.stem
    canonical = agent_name.replace("-", "_")

    model_tier = fm.get("model", "sonnet")
    if model_tier not in MODEL_MAP:
        raise ConversionError(f"unknown model tier {model_tier!r}")
    effort = fm.get("effort", "medium")
    if effort not in EFFORT_MAP:
        raise ConversionError(f"unknown effort {effort!r}")

    tools = parse_tools(fm.get("tools", ""))
    sandbox = derive_sandbox_mode(tools)
    mcp = mcp_servers_from_tools(tools)
    desc = first_paragraph(fm.get("description", ""))
    rel = str(md_path.relative_to(src_root))

    results = [
        (
            f"{canonical}.toml",
            agent_toml(
                name=canonical,
                description=desc,
                model=MODEL_MAP[model_tier],
                effort=EFFORT_MAP[effort],
                sandbox_mode=sandbox,
                mcp_servers=mcp,
                body=body,
                source_path=rel,
            ),
        )
    ]

    plan_tier = fm.get("model_plan")
    if plan_tier:
        if plan_tier not in MODEL_MAP:
            raise ConversionError(f"unknown model_plan tier {plan_tier!r}")
        results.append(
            (
                f"{canonical}_plan.toml",
                agent_toml(
                    name=f"{canonical}_plan",
                    description=f"Planning pass of {canonical}. {desc}",
                    model=MODEL_MAP[plan_tier],
                    effort="high",
                    # Not "read-only": the planning pass must write its plan to
                    # docs/plans/, and Codex sandbox modes are all-or-nothing.
                    # The no-source-edits rule lives in PLAN_PASS_DIRECTIVE.
                    sandbox_mode="workspace-write",
                    mcp_servers=mcp,
                    body=body + PLAN_PASS_DIRECTIVE,
                    source_path=rel,
                ),
            )
        )
    return results


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--src", required=True, type=Path, help="claude-sdlc repo root")
    ap.add_argument("--out", required=True, type=Path, help="codex-sdlc repo root")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    src_root: Path = args.src.resolve()
    out_dir: Path = args.out.resolve() / "agents"

    md_files = sorted(src_root.glob("plugins/*/agents/*.md"))
    if not md_files:
        print(f"error: no agent files under {src_root}/plugins/*/agents/", file=sys.stderr)
        return 1

    written = 0
    failed = 0
    if not args.dry_run:
        out_dir.mkdir(parents=True, exist_ok=True)

    for md in md_files:
        try:
            outputs = convert_file(md, src_root)
        except ConversionError as exc:
            print(f"FAIL {md.relative_to(src_root)}: {exc}", file=sys.stderr)
            failed += 1
            continue
        for filename, content in outputs:
            target = out_dir / filename
            if args.dry_run:
                print(f"would write {target}  ({len(content)} bytes)")
            else:
                target.write_text(content, encoding="utf-8")
                print(f"wrote {target.relative_to(args.out.resolve())}")
            written += 1

    print(f"\n{written} role file(s) from {len(md_files)} source agent(s), {failed} failure(s)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
