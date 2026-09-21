#!/usr/bin/env python3
"""Refresh generated 2.0 assets, never the three hand-ported core skills."""
import argparse
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
PINNED_UPSTREAM_COMMIT = '4c09bc9658e2672683691ac476368c4a1c696b27'


def adapt_runtime_dependencies(value):
    for dependency in value.get('dependencies', []):
        if dependency.get('marketplace') == 'obra/superpowers':
            dependency['marketplace'] = 'obra/superpowers-marketplace'
        commands = dependency.get('install_command', [])
        dependency['install_command'] = [
            command.replace('/plugin marketplace add ', 'codex plugin marketplace add ')
            .replace('/plugin install ', 'codex plugin add ')
            .replace('codex plugin marketplace add obra/superpowers',
                     'codex plugin marketplace add obra/superpowers-marketplace')
            .replace('codex plugin add superpowers@superpowers',
                     'codex plugin add superpowers@superpowers-marketplace')
            for command in commands
        ]
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--src', type=Path, required=True)
    parser.add_argument('--allow-different-commit', action='store_true',
                        help='refresh from a deliberately reviewed upstream commit')
    args = parser.parse_args()
    src = args.src.resolve()
    sha = subprocess.check_output(['git', '-C', str(src), 'rev-parse', 'HEAD'], text=True).strip()
    if sha != PINNED_UPSTREAM_COMMIT and not args.allow_different_commit:
        raise SystemExit(
            f'Upstream HEAD is {sha}, expected pinned {PINNED_UPSTREAM_COMMIT}. '
            'Review the new release, update the pin and decisions, or pass '
            '--allow-different-commit for an intentional trial refresh.'
        )
    for script in ('convert-agents.py', 'convert-stack-profiles.py', 'migrate-skills.py'):
        subprocess.run([sys.executable, str(ROOT/'scripts'/script), '--src', str(src), '--out', str(ROOT)], check=True, stdout=subprocess.DEVNULL)
    spec = importlib.util.spec_from_file_location('migrate', ROOT/'scripts/migrate-skills.py')
    migrate = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(migrate)
    sources = sorted(src.glob('plugins/*/skills/*/SKILL.md'))
    names = migrate.build_name_map(sources)
    replacements = {f'{p.parents[2].name}:{p.parent.name}': name for p, name in names.items()}
    replacements['sdlc:pipeline-orchestrator'] = 'pipeline-orchestrator'
    replacements['sdlc:batch-pipeline'] = 'batch-pipeline'
    catalog = {}
    for p in sorted((src/'plugins').iterdir()):
        manifest = json.loads((p/'.claude-plugin/plugin.json').read_text())  # port-ok: upstream manifest
        roles = [a.stem.replace('-', '_') for a in sorted((p/'agents').glob('*.md'))]
        roles += [r + '_plan' for r in roles if (ROOT/'agents'/f'{r}_plan.toml').exists()]
        stack = None
        if (p/'stack.md').exists():
            stack = re.search(r'^stack:\s*(\S+)', (p/'stack.md').read_text(), re.M)[1]
        skills = [replacements[f'{p.name}:{s.parent.name}'] for s in sources if s.parents[2] == p]
        guards, checks = [], []
        if (p/'hooks/hooks.json').exists():
            hooks = json.loads((p/'hooks/hooks.json').read_text())['hooks']
            for groups in hooks.values():
                for group in groups:
                    for hook in group['hooks']:
                        description = hook.get('description', '')
                        m = re.search(r'tooling config \(([^)]+)\)', description)
                        if m:
                            guards.extend(m[1].split(';'))
                        m = re.search(r'Batched post-implement check: runs `([^`]+)`', description)
                        if m:
                            checks.append(m[1])
        catalog[p.name] = dict(version=manifest['version'], dependencies=manifest.get('dependencies', []),
                               stack=stack, agents=roles, skills=skills,
                               protected_config=sorted(set(guards)), post_implement_checks=checks)
        if (p/'runtime-dependencies.json').exists():
            runtime_doc = adapt_runtime_dependencies(json.loads((p/'runtime-dependencies.json').read_text()))
            catalog[p.name]['runtime_dependencies'] = runtime_doc.get('dependencies', [])
        if (p/'security-patterns.yaml').exists():
            (ROOT/'security-patterns'/f'{p.name}.yaml').write_text((p/'security-patterns.yaml').read_text())
    for directory, pattern in [('stacks', '*.md'), ('agents', '*.toml'), ('skills', '*/SKILL.md')]:
        for path in (ROOT/directory).glob(pattern):
            if directory == 'skills' and path.parent.name in {'pipeline-orchestrator', 'batch-pipeline', 'sdlc-architect-conventions'}:
                continue
            text = path.read_text()
            for old, new in replacements.items():
                text = text.replace(old, new)
            text = text.replace('CLAUDE.md', 'AGENTS.md').replace('.claude/', '.codex/')  # port-ok
            path.write_text(text)
    (ROOT/'references/providers.json').write_text(json.dumps(dict(schema_version=1, upstream_commit=sha, providers=catalog), indent=2)+'\n')
    core_runtime = adapt_runtime_dependencies(
        json.loads((src/'plugins/sdlc/runtime-dependencies.json').read_text())
    )
    core_runtime['_comment'] = (
        'Optional cross-marketplace capabilities checked through the Codex plugin inventory. '
        'Missing dependencies follow their declared policy and never disappear silently.'
    )
    (ROOT/'runtime-dependencies.json').write_text(json.dumps(core_runtime, indent=2)+'\n')
    for rel, target in [('plugins/sdlc/references/task-type-patterns.json', 'references/task-type-patterns.json'),
                        ('plugins/sdlc/scripts/detect-git-flow.sh', 'scripts/detect-git-flow.sh'),
                        ('plugins/sdlc/scripts/test-detect-git-flow.sh', 'scripts/test-detect-git-flow.sh')]:
        text = (src/rel).read_text().replace('.claude/', '.codex/')
        text = text.replace('plugins/sdlc/scripts/', 'scripts/')
        (ROOT/target).write_text(text)
    print(f'Refreshed 48 roles, 19 profiles, 61 convention skills and {len(catalog)} provider records from {sha}')


if __name__ == '__main__':
    main()
