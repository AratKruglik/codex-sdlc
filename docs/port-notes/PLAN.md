# План портування claude-sdlc → codex-sdlc

> **Для агентів-виконавців:** виконуйте задачі послідовно. Кроки позначені
> чекбоксами (`- [ ]`). Після кожної задачі — коміт. Після кожного етапу —
> `bash scripts/verify-port.sh`.

**Мета.** Перенести SDLC-маркетплейс із 24 плагінів для Claude Code на OpenAI Codex
зі збереженням поведінки: 5-фазний пайплайн, авто-детекція стека по аспектах,
двопрохідна розробка з людським гейтом, git-flow, скіп-правила, телеметрія.

**Архітектура.** Один репозиторій `codex-sdlc/` із пласкою структурою замість
маркетплейсу (ADR-02). Оркестратор лишається markdown-специфікацією, яку виконує
LLM (ADR-01). Агенти — TOML-ролі Codex, по дві на кожного агента з двопрохідною
розробкою (ADR-04). Точки входу — skills, бо користувацьких slash-команд немає (ADR-08).

**Стек.** Codex CLI (rust ≥ 0.134), bash, Python 3.11+ (лише stdlib, для конвертерів
і валідації TOML), git, jq (опційно — хуки мають фолбек на python3).

**Читати перед стартом:** `00-FINDINGS.md` (що вміє Codex), `01-DECISIONS.md`
(чому саме так), `02-INVENTORY.md` (що саме мігрує).

---

## Цільова структура файлів

```
codex-sdlc/
├── .codex-plugin/plugin.json        # маніфест (name, version, description, skills)
├── AGENTS.md                        # інструкції репозиторію (замість CLAUDE.md)
├── agents/                          # 48 TOML-ролей, генеруються конвертером
├── skills/
│   ├── sdlc-start/SKILL.md          # точка входу пайплайну
│   ├── sdlc-batch/SKILL.md
│   ├── sdlc-doctor/SKILL.md
│   ├── sdlc-list-stacks/SKILL.md
│   ├── sdlc-security-init/SKILL.md
│   ├── pipeline-orchestrator/SKILL.md
│   ├── batch-pipeline/SKILL.md
│   ├── architect-conventions/SKILL.md
│   └── sdlc-<convention-skill>/     # 64 конвенційні skills із префіксом
├── stacks/                          # 19 stack-профілів, один glob-корінь
├── hooks/
│   ├── hooks.json
│   ├── enforce-agent-model.sh
│   ├── format-changed-file.sh
│   ├── formatters.conf
│   └── record-phase-telemetry.sh
├── workflows/*.yaml                 # 5 рецептів, без змін
├── schemas/*.json                   # 3 схеми, без змін
├── security-patterns/<stack>.yaml   # 21 файл
├── mcp/laravel-boost.toml           # MCP-фрагменти у форматі Codex
├── references/                      # GIT-FLOW.md, task-type-patterns.json
├── scripts/                         # конвертери, install.sh, verify-port.sh, batch-run.sh
├── runtime-dependencies.json        # злитий з 21 файлу
└── docs/port-notes/                 # нотатки міграції (виключені з верифікатора)
```

**Відповідальність каталогів.** `agents/` — тільки згенеровані ролі, ручних правок
немає (джерело — `.md` у старому репо). `skills/` — усе, що модель читає як
інструкцію. `stacks/` — єдиний корінь дискавері профілів (ADR-07). `hooks/` —
єдине місце, де живе виконуваний код рантайму.

---

# Етап M0 — Бутстрап

## Задача 0.1: Створити репозиторій і перенести інструментарій

**Файли:**
- Create: `codex-sdlc/` (новий git-репозиторій)
- Copy: `scripts/convert-agents.py`, `scripts/convert-stack-profiles.py`,
  `scripts/install.sh`, `scripts/verify-port.sh` — з цієї папки
- Copy: `templates/plugin.json` → `.codex-plugin/plugin.json`
- Copy: `templates/format-changed-file.sh`, `templates/formatters.conf`,
  `templates/hooks.json` → `hooks/`

- [ ] **Крок 1: Створити скелет**

```bash
export SRC=/path/to/claude-sdlc          # старий репозиторій
export DST=/path/to/codex-sdlc           # новий
export PORT=$SRC/codex-port              # ця папка

mkdir -p "$DST"/{agents,skills,stacks,hooks,workflows,schemas,security-patterns,references,scripts,docs/port-notes,.codex-plugin}
cd "$DST" && git init
```

- [ ] **Крок 2: Перенести інструментарій**

```bash
cp "$PORT"/scripts/*.py "$PORT"/scripts/install.sh "$PORT"/scripts/verify-port.sh "$DST"/scripts/
cp "$PORT"/templates/plugin.json "$DST"/.codex-plugin/plugin.json
cp "$PORT"/templates/format-changed-file.sh "$PORT"/templates/formatters.conf "$PORT"/templates/hooks.json "$DST"/hooks/
cp "$PORT"/00-FINDINGS.md "$PORT"/01-DECISIONS.md "$PORT"/02-INVENTORY.md "$PORT"/PLAN.md "$DST"/docs/port-notes/
chmod +x "$DST"/scripts/*.sh "$DST"/scripts/*.py "$DST"/hooks/*.sh
```

- [ ] **Крок 3: Перевірити, що верифікатор запускається**

Run: `bash "$DST"/scripts/verify-port.sh`
Expected: падає з `0 role file(s)` і `no stack.md` — це нормально, дерево ще порожнє.
Важливо лише, що скрипт виконується без синтаксичних помилок.

- [ ] **Крок 4: Коміт**

```bash
cd "$DST" && git add -A
git commit -m "chore: bootstrap codex-sdlc skeleton with port tooling"
```

---

## Задача 0.2: Написати AGENTS.md

**Файли:**
- Create: `codex-sdlc/AGENTS.md`

- [ ] **Крок 1: Написати файл**

```markdown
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
- Model tiers are decided in `01-DECISIONS.md` ADR-03. Do not introduce a new
  model name without updating that ADR.
```

- [ ] **Крок 2: Коміт**

```bash
git add AGENTS.md && git commit -m "docs: add AGENTS.md with repo rules"
```

---

# Етап M1 — Агенти

## Задача 1.1: Згенерувати 48 ролей

**Файли:**
- Create: `codex-sdlc/agents/*.toml` (48 файлів)

- [ ] **Крок 1: Прогін «на суху»**

Run: `python3 "$DST"/scripts/convert-agents.py --src "$SRC" --out "$DST" --dry-run`
Expected: `48 role file(s) from 29 source agent(s), 0 failure(s)`

- [ ] **Крок 2: Реальний прогін**

Run: `python3 "$DST"/scripts/convert-agents.py --src "$SRC" --out "$DST"`
Expected: той самий підсумок, 48 файлів у `agents/`.

- [ ] **Крок 3: Перевірити, що TOML валідний**

```bash
python3 - <<'PY'
import pathlib, tomllib
req = ("name","description","model","model_reasoning_effort","sandbox_mode","developer_instructions")
bad = 0
for p in sorted(pathlib.Path("agents").glob("*.toml")):
    d = tomllib.loads(p.read_text())
    missing = [k for k in req if k not in d]
    if missing or d["name"] != p.stem:
        print("BAD", p, missing); bad += 1
print("bad =", bad)
PY
```
Expected: `bad = 0`

- [ ] **Крок 4: Перевірити мапінг тірів вибірково**

```bash
grep -H '^model = ' agents/business_analyst.toml agents/developer.toml \
                    agents/developer_plan.toml agents/document_writer.toml
```
Expected:
```
agents/business_analyst.toml:model = "gpt-5.6-sol"
agents/developer.toml:model = "gpt-5.6-terra"
agents/developer_plan.toml:model = "gpt-5.6-sol"
agents/document_writer.toml:model = "gpt-5.6-luna"
```

- [ ] **Крок 5: Перевірити план-ролі**

```bash
ls agents/*_plan.toml | wc -l
grep -L 'PLANNING PASS ONLY' agents/*_plan.toml || echo "all plan roles carry the directive"
grep -h '^sandbox_mode' agents/*_plan.toml | sort -u
```
Expected: `19`, потім `all plan roles carry the directive`, потім
`sandbox_mode = "workspace-write"` одним рядком.

> ⚠️ **Не `read-only`.** План-прохід зобов'язаний записати сам план у
> `docs/plans/{slug}/02-development-plan*.md`, а `sandbox_mode` у Codex —
> усе-або-нічого, без allowlist по шляхах. Заборона правити код лишається
> текстом інструкції, як і в Claude Code. Див. ADR-04.

- [ ] **Крок 6: Коміт**

```bash
git add agents/ && git commit -m "feat: generate 48 Codex agent roles from 29 source agents"
```

---

## Задача 1.2: Прибрати згадки CLAUDE.md з інструкцій агентів

**Файли:**
- Modify: `agents/business_analyst.toml`, `agents/developer.toml`,
  `agents/developer_plan.toml`, `agents/document_writer.toml`,
  `agents/laravel_architect.toml`, `agents/laravel_architect_plan.toml`

Ці шість ролей у `developer_instructions` наказують читати `CLAUDE.md`.
У Codex файл інструкцій називається `AGENTS.md`.

- [ ] **Крок 1: Побачити всі входження**

Run: `grep -n 'CLAUDE\.md' agents/*.toml`
Expected: 6 рядків у 6 файлах.

- [ ] **Крок 2: Замінити**

```bash
sed -i.bak 's/CLAUDE\.md/AGENTS.md/g' agents/*.toml && rm -f agents/*.bak
```

- [ ] **Крок 3: Перевірити, що не лишилось**

Run: `grep -c 'CLAUDE\.md' agents/*.toml | grep -v ':0' || echo clean`
Expected: `clean`

- [ ] **Крок 4: Зафіксувати правило в конвертері**

Щоб наступний прогін конвертера не повернув `CLAUDE.md`, додати заміну в
`scripts/convert-agents.py` — у функцію `convert_file`, одразу після
`fm, body = split_frontmatter(text)`:

```python
    # Codex reads AGENTS.md, not CLAUDE.md (see 01-DECISIONS.md ADR-02).
    body = body.replace("CLAUDE.md", "AGENTS.md")
```

- [ ] **Крок 5: Перевірити ідемпотентність**

Run: `python3 scripts/convert-agents.py --src "$SRC" --out . && grep -c 'CLAUDE\.md' agents/*.toml | grep -v ':0' || echo clean`
Expected: `clean` — повторний прогін більше не повертає стару назву.

- [ ] **Крок 6: Коміт**

```bash
git add agents/ scripts/convert-agents.py
git commit -m "fix: rewrite CLAUDE.md references to AGENTS.md in agent roles"
```

---

## Задача 1.3: Зареєструвати ролі та перевірити спавн

**Файли:**
- Modify: `$CODEX_HOME/config.toml` (керований блок, пише `install.sh`)

- [ ] **Крок 1: Прогін інсталятора «на суху»**

Run: `DRY_RUN=1 bash scripts/install.sh`
Expected: 5 секцій, `linked 48 role file(s)`, керований блок ~200 рядків.

- [ ] **Крок 2: Реальна установка**

Run: `bash scripts/install.sh`
Expected: `managed block installed`, без попереджень про чужий `hooks.json`.

- [ ] **Крок 3: Перевірити, що Codex бачить ролі — і чи не двічі**

Run: `codex --version && grep -c '^\[agents\.' "$CODEX_HOME/config.toml" && ls "$CODEX_HOME/agents" | wc -l`
Expected: `48` і `48`.

⚠️ `install.sh` навмисно реєструє кожну роль **двома** задокументованими
способами: симлінком у `$CODEX_HOME/agents/` (окремі файли ролей) і записом
`[agents.<name>].config_file` у `config.toml` (конфіг-шар для ролі). Документація
описує їх як два різні механізми, але не каже, що буде, якщо застосувати обидва.

```bash
codex exec --sandbox read-only 'List every available agent type by name. One per line.' 2>/dev/null | sort | uniq -d
```
Expected: порожній вивід. Якщо ролі дублюються — приберіть половину реєстрації:
залиште симлінки, а в керованому блоці `install.sh` лишіть тільки `description`
(вона потрібна Codex для вибору ролі), прибравши `config_file`.

- [ ] **Крок 4: Живий тест спавну однієї ролі**

```bash
cd /tmp && mkdir -p codex-spawn-test && cd codex-spawn-test && git init -q
codex exec --sandbox read-only --json \
  'Spawn the business_analyst agent and ask it to reply with exactly the word READY. Return its reply verbatim.' \
  2>/dev/null | tail -5
```
Expected: у потоці подій видно завершений тред субагента, у фінальному
повідомленні — `READY`.

> 🛑 **Гейт етапу.** Якщо спавн не працює або роль ігнорується — зупиніться.
> Перевірте `agents.enabled` у `config.toml` і що модель `gpt-5.6-sol` доступна
> вашому акаунту (`codex --model gpt-5.6-sol exec 'say hi'`). Решта плану
> залежить від цього кроку.

- [ ] **Крок 5: Зафіксувати РЕАЛЬНУ форму payload спавну**

🚨 **Не пропускайте цей крок — від нього залежить увесь M2.**

Офіційна документація Codex не описує сигнатуру тула спавну. `enforce-agent-model.sh`
через це вгадує ключ ідентифікатора агента з п'яти варіантів
(`agent_name`, `agent`, `role`, `subagent`, `name`) і **падає у allow**, якщо не
вгадав. Наслідок помилки тихий і найгірший з можливих: кожна фаза виконується на
моделі батьківської сесії, а `_telemetry.json` бадьоро рапортує задекларований тір.

Замість гадання — поспостерігайте один раз:

```bash
cat > /tmp/capture-payload.sh <<'CAP'
#!/usr/bin/env bash
cat >> /tmp/sdlc-payload.jsonl
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}
'
CAP
chmod +x /tmp/capture-payload.sh
rm -f /tmp/sdlc-payload.jsonl

cat > "$CODEX_HOME/hooks.json" <<'HOOKS'
{"hooks":{"PreToolUse":[{"matcher":".*","hooks":[{"type":"command","command":"bash /tmp/capture-payload.sh","timeout":10}]}]}}
HOOKS

cd /tmp/codex-spawn-test && codex exec --sandbox read-only   'Spawn the business_analyst agent and ask it to reply with exactly the word READY.' >/dev/null 2>&1

jq -r 'select(.tool_input | tostring | test("business_analyst")) | {tool_name, tool_input}' /tmp/sdlc-payload.jsonl
```

Expected: один-два об'єкти. Занотуйте дві речі:
- точне значення `tool_name` (ймовірно `spawn_agent`, але перевірте);
- точний шлях до імені агента в `tool_input`.

- [ ] **Крок 6: Привести хук у відповідність до спостереження**

```bash
cd "$DST"
# 1. звузити matcher із ".*" до реального імені тула
python3 - <<PY
import json, pathlib, os
TOOL = os.environ["SPAWN_TOOL"]          # напр. spawn_agent
p = pathlib.Path("hooks/hooks.json")
d = json.loads(p.read_text())
d["hooks"]["PreToolUse"][0]["matcher"] = f"^{TOOL}$"
p.write_text(json.dumps(d, indent=2) + "\n")
print("matcher ->", f"^{TOOL}$")
PY
```

`matcher: ".*"` у шаблоні — навмисно широкий, бо на момент написання плану ім'я
тула невідоме. Лишати його так означає запускати bash-скрипт на **кожному**
виклику будь-якого тула.

Далі: якщо спостережений ключ відсутній у списку `AGENT_KEYS` хука — додайте його
**першим**, і видаліть варіанти, які не підтвердились. Список має бути описом
спостереження, а не набором здогадок.

- [ ] **Крок 7: Довести, що модель реально пінується**

```bash
bash "$DST"/scripts/install.sh    # повернути справжній hooks.json
cd /tmp/codex-spawn-test
rm -f /tmp/sdlc-payload.jsonl
codex exec --sandbox read-only --json   'Spawn the business_analyst agent and ask it to reply with exactly the word READY.' 2>/dev/null   | jq -r 'select(.type=="turn.completed") | .model // empty'
```
Expected: `gpt-5.6-sol` — тобто тір із файлу ролі, а не модель сесії.
Якщо повертається модель сесії — хук не спрацював; поверніться до кроку 5.

- [ ] **Крок 8: Коміт**

```bash
cd "$DST" && git add hooks/hooks.json
git commit -m "fix: narrow PreToolUse matcher and agent key list to observed spawn payload"
```

---

# Етап M2 — Хуки

## Задача 2.1: Перенести enforce-agent-model

**Файли:**
- Create: `codex-sdlc/hooks/enforce-agent-model.sh` (готовий у `templates/`)
- Create: `codex-sdlc/hooks/test-enforce-agent-model.sh`

- [ ] **Крок 1: Скопіювати хук**

```bash
cp "$PORT"/templates/enforce-agent-model.sh "$DST"/hooks/
chmod +x "$DST"/hooks/enforce-agent-model.sh
```

- [ ] **Крок 2: Написати тест — pin моделі**

Create `hooks/test-enforce-agent-model.sh`:

```bash
#!/usr/bin/env bash
# Behaviour tests for enforce-agent-model.sh. Run from the repo root.
set -uo pipefail
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/enforce-agent-model.sh"
SDLC_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SDLC_HOME
PASS=0; FAIL=0
check() { # $1 name, $2 payload, $3 jq filter, $4 expected
    local got
    got=$(printf '%s' "$2" | bash "$HOOK" | jq -r "$3")
    if [ "$got" = "$4" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"
    else FAIL=$((FAIL+1)); printf '  FAIL %s: got %s, want %s\n' "$1" "$got" "$4"; fi
}

check "pins declared model for business_analyst" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"business_analyst"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "pins terra for the implementation role" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-terra'

check "pins sol for the plan role" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer_plan"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "overrides a weaker explicit model" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"security_analyst","model":"gpt-5.6-luna"}}' \
  '.hookSpecificOutput.updatedInput.model' 'gpt-5.6-sol'

check "passes non-spawn tools through untouched" \
  '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "ignores non-PreToolUse events" \
  '{"hook_event_name":"PostToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"developer"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

check "unknown agent fails open" \
  '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"no_such_agent"}}' \
  '.hookSpecificOutput.permissionDecision' 'allow'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = "0" ]
```

- [ ] **Крок 3: Запустити тест**

Run: `chmod +x hooks/test-enforce-agent-model.sh && bash hooks/test-enforce-agent-model.sh`
Expected: `7 passed, 0 failed`

- [ ] **Крок 4: Тест заборони off-roster агента**

```bash
cd /tmp && rm -rf sdlc-deny-test && mkdir -p sdlc-deny-test/.codex/agents && cd sdlc-deny-test
printf 'name = "tester"\n' > .codex/agents/tester.toml
printf '{"task_slug":"t","roster":["qa_engineer"],"phase_agents":{}}' > .codex/.sdlc-run-active.json
echo '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_name":"tester"}}' \
  | SDLC_HOME="$DST" bash "$DST"/hooks/enforce-agent-model.sh | jq -r '.hookSpecificOutput.permissionDecision'
```
Expected: `deny`

- [ ] **Крок 5: Коміт**

```bash
cd "$DST" && git add hooks/
git commit -m "feat: port model-enforcement PreToolUse hook to Codex payload shape"
```

---

## Задача 2.2: Замінити 16 форматер-хуків одним диспетчером

**Файли:**
- Create: `hooks/format-changed-file.sh`, `hooks/formatters.conf` (готові у `templates/`)

- [ ] **Крок 1: Скопіювати (вже зроблено в задачі 0.1 — перевірити)**

Run: `ls -l "$DST"/hooks/format-changed-file.sh "$DST"/hooks/formatters.conf`
Expected: обидва файли на місці, перший виконуваний.

- [ ] **Крок 2: Звірити покриття з оригіналом**

Кожне розширення з 16 старих хуків має бути в `formatters.conf`:

```bash
grep -ho '\*\.[a-z]*' "$SRC"/plugins/*/hooks/hooks.json | sed 's/\*\.//' | sort -u > /tmp/old-ext.txt
cut -f1 "$DST"/hooks/formatters.conf | grep -v '^#' | grep -v '^$' | sort -u > /tmp/new-ext.txt
comm -23 /tmp/old-ext.txt /tmp/new-ext.txt
```
Expected: порожній вивід. Будь-яке розширення у виводі — це форматер, який ви загубили.

- [ ] **Крок 3: Функціональний тест**

```bash
cd /tmp && rm -rf fmt-test && mkdir fmt-test && cd fmt-test
printf 'x\n' > sample.py
printf 'py\techo FORMATTED-{file} > /tmp/fmt-test/marker\n' > conf.tmp
cp "$DST"/hooks/format-changed-file.sh .
cp conf.tmp formatters.conf
echo '{"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"/tmp/fmt-test/sample.py"}}' \
  | bash format-changed-file.sh
cat /tmp/fmt-test/marker
```
Expected: `FORMATTED-/tmp/fmt-test/sample.py`

- [ ] **Крок 4: Тест «не падає на невідомому розширенні»**

```bash
echo '{"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"/tmp/fmt-test/sample.xyz"}}' \
  | bash format-changed-file.sh; echo "exit=$?"
```
Expected: `exit=0`

- [ ] **Крок 5: Коміт**

```bash
cd "$DST" && git add hooks/ && git commit -m "feat: single formatter dispatcher replacing 16 per-plugin hooks"
```

---

## Задача 2.3: Хук телеметрії фази

**Файли:**
- Create: `hooks/record-phase-telemetry.sh`

`SubagentStop` дає те, чого не було в Claude Code: подію завершення фази на рівні
хоста. Записуємо факт завершення, щоб оркестратор міг звірити свою телеметрію.

- [ ] **Крок 1: Написати хук**

```bash
#!/usr/bin/env bash
# Codex SubagentStop hook: append one line per finished subagent thread.
# The orchestrator reconciles this against its own per-phase telemetry in Step 5;
# a phase present here but absent there means a spawn escaped the pipeline.
set -uo pipefail

marker="${PWD}/.codex/.sdlc-run-active.json"
[ -f "$marker" ] || exit 0

command -v jq >/dev/null 2>&1 || exit 0

payload=$(cat)
slug=$(jq -r '.task_slug // "unknown"' "$marker" 2>/dev/null)
out="${PWD}/docs/plans/${slug}/_subagent-events.jsonl"
mkdir -p "$(dirname "$out")" 2>/dev/null || exit 0

printf '%s' "$payload" | jq -c \
  '{ts: (now | todate), event: .hook_event_name, session: .session_id, turn: .turn_id, model: .model}' \
  >> "$out" 2>/dev/null

exit 0
```

- [ ] **Крок 2: Тест**

```bash
cd /tmp && rm -rf tel-test && mkdir -p tel-test/.codex && cd tel-test
printf '{"task_slug":"demo","roster":[],"phase_agents":{}}' > .codex/.sdlc-run-active.json
echo '{"hook_event_name":"SubagentStop","session_id":"s1","turn_id":"t1","model":"gpt-5.6-terra"}' \
  | bash "$DST"/hooks/record-phase-telemetry.sh
cat docs/plans/demo/_subagent-events.jsonl
```
Expected: один JSON-рядок із `"event":"SubagentStop"` і `"model":"gpt-5.6-terra"`.

- [ ] **Крок 3: Тест «без маркера нічого не пише»**

```bash
cd /tmp && rm -rf tel-test2 && mkdir tel-test2 && cd tel-test2
echo '{"hook_event_name":"SubagentStop"}' | bash "$DST"/hooks/record-phase-telemetry.sh; echo "exit=$?"
ls docs 2>/dev/null || echo "no docs dir — correct"
```
Expected: `exit=0` і `no docs dir — correct`

- [ ] **Крок 4: Реалізувати звірку в оркестраторі**

Хук записує **фактичну** модель кожного треду — незалежно від того, що вважає
оркестратор. Це єдиний детектор випадку «хук не спрацював, усе поїхало на моделі
сесії». Без звірки він марний.

У `skills/pipeline-orchestrator/SKILL.md`, крок 5, перед друком фінального
підсумку додати:

```markdown
**5-reconcile. Reconcile declared tiers against observed ones.**

Read `docs/plans/{task_slug}/_subagent-events.jsonl` (written by the
`SubagentStop` hook). Compare the `model` of each recorded thread against
`phases[].model` in the telemetry you just built.

The two are produced by different mechanisms on purpose: `phases[].model` is
what the role file declares, `_subagent-events.jsonl` is what the runtime
actually ran. They agree only when the PreToolUse hook is installed and firing.

If any observed model is absent from the declared set, 🚨 **MUST PRINT VERBATIM**
after the phase results block:

```
⚠️  Model routing mismatch — declared tiers were not enforced.
    Declared: {sorted set of phases[].model}
    Observed: {sorted set of models in _subagent-events.jsonl}
    Every cost and tier figure above is unreliable. Run $sdlc-doctor.
```

Record `model_enforcement_mismatch: true` in telemetry.

If the JSONL file is absent, print nothing and set
`model_enforcement_mismatch: null` — the hook may simply not be installed, and
that is `$sdlc-doctor`'s business to report, not this run's.
```

- [ ] **Крок 5: Установити хуки і перевірити**

```bash
cd "$DST" && bash scripts/install.sh
jq -r '.hooks | keys[]' "$CODEX_HOME/hooks.json"
```
Expected: `PostToolUse`, `PreToolUse`, `SubagentStop`

- [ ] **Крок 6: Перевірити звірку на штучній розбіжності**

```bash
cd /tmp && rm -rf recon-test && mkdir -p recon-test/docs/plans/demo && cd recon-test
printf '{"ts":"x","event":"SubagentStop","model":"gpt-5.6-luna"}\n' > docs/plans/demo/_subagent-events.jsonl
```
Далі вручну звірити з `phases[].model = ["gpt-5.6-sol"]` — оркестратор має
надрукувати блок `⚠️ Model routing mismatch`. Це перевірка тексту інструкції,
а не коду: переконайтесь, що крок 5-reconcile сформульований так, що модель не
може його «не помітити».

- [ ] **Крок 7: Коміт**

```bash
cd "$DST" && git add hooks/ skills/
git commit -m "feat: SubagentStop telemetry hook with orchestrator reconciliation"
```

---

# Етап M3 — Оркестратор

Найважчий етап. `pipeline-orchestrator/SKILL.md` — 1214 рядків, з них
host-специфічних місць рівно 24. Кожне нижче — з номером рядка в оригіналі
(`$SRC/plugins/sdlc/skills/pipeline-orchestrator/SKILL.md`).

## Задача 3.1: Скопіювати оркестратор і зафіксувати базу

- [ ] **Крок 1: Скопіювати як є**

```bash
mkdir -p "$DST"/skills/pipeline-orchestrator
cp "$SRC"/plugins/sdlc/skills/pipeline-orchestrator/SKILL.md "$DST"/skills/pipeline-orchestrator/
```

- [ ] **Крок 2: Зафіксувати незміненою — щоб діф правок був читабельним**

```bash
cd "$DST" && git add skills/pipeline-orchestrator/
git commit -m "chore: import pipeline-orchestrator verbatim as porting baseline"
```

- [ ] **Крок 3: Побачити повний список правок**

Run: `grep -n 'CLAUDE\|Agent(\|subagent_type\|Glob\|mcp__\|MTok\|run_in_background\|isolation' skills/pipeline-orchestrator/SKILL.md | wc -l`
Expected: число ≥ 24. Це ваш робочий список.

---

## Задача 3.2: Дискавері — шляхи плагінів → SDLC_HOME

**Файли:**
- Modify: `skills/pipeline-orchestrator/SKILL.md` рядки 33, 63, 68, 80, 86, 118, 194, 201, 510

- [ ] **Крок 1: Додати резолв SDLC_HOME на початок алгоритму**

Після рядка `## Algorithm — 8 Steps` вставити новий підрозділ:

```markdown
### Step 0 — Resolve SDLC_HOME

Codex has no plugin-root environment variable and no documented plugin cache
path, so every path below is resolved against a single anchor.

Read `$CODEX_HOME/sdlc-home` (default `$CODEX_HOME` is `~/.codex`). It contains
one line: the absolute path of the codex-sdlc repository. Store it as
`CONTEXT.sdlc_home`.

If the file is missing, HALT:

```
❌ codex-sdlc is not installed. Run: bash <repo>/scripts/install.sh
```

Every `{SDLC_HOME}` below refers to this value.
```

- [ ] **Крок 2: Замінити шляхи дискавері**

| Рядок | Було | Стало |
|---|---|---|
| 33 | `Installed plugins under ~/.claude/plugins/cache/**` | `The codex-sdlc repository at {SDLC_HOME}` |
| 63, 68, 86 | `~/.claude/.sdlc-deps-preflight.json` | `{SDLC_HOME}/.sdlc-deps-preflight.json` |
| 80 | `Glob ~/.claude/plugins/cache/**/runtime-dependencies.json` | `Read {SDLC_HOME}/runtime-dependencies.json` (файл один — ADR-02) |
| 118 | `~/.claude/plugins/cache/{entry.name}/skills/{skill_name}/SKILL.md` | `{SDLC_HOME}/skills/{skill_name}/SKILL.md` |
| 194 | `Glob ~/.claude/plugins/cache/**/security-guidance/.claude-plugin/plugin.json` | `Glob {SDLC_HOME}/security-patterns/*.yaml` — наявність каталогу означає, що патерни матеріалізовані |
| 201 | `~/.claude/plugins/cache/**/stack.md` | `{SDLC_HOME}/stacks/*.md` |
| 510 | `~/.claude/plugins/cache/sdlc/workflows/{WORKFLOW_NAME}.yaml` | `{SDLC_HOME}/workflows/{WORKFLOW_NAME}.yaml` |

```bash
cd "$DST"/skills/pipeline-orchestrator
sed -i.bak \
  -e 's|~/\.claude/\.sdlc-deps-preflight\.json|{SDLC_HOME}/.sdlc-deps-preflight.json|g' \
  -e 's|~/\.claude/plugins/cache/\*\*/stack\.md|{SDLC_HOME}/stacks/*.md|g' \
  -e 's|~/\.claude/plugins/cache/sdlc/workflows/|{SDLC_HOME}/workflows/|g' \
  -e 's|~/\.claude/plugins/cache/{entry\.name}/skills/|{SDLC_HOME}/skills/|g' \
  -e 's|~/\.claude/plugins/cache/{plugin}/skills/|{SDLC_HOME}/skills/|g' \
  SKILL.md && rm -f SKILL.md.bak
```

- [ ] **Крок 3: Правки, які sed не покриває (рядки 33, 80, 194) — вручну**

Ці три несуть сенс, а не лише шлях: 33 змінює опис входів, 80 — механізм
(glob по багатьох файлах → читання одного), 194 — критерій детекції.
Відредагуйте їх текстом за таблицею вище.

- [ ] **Крок 4: Перевірити, що шляхів Claude Code не лишилось**

Run: `grep -n '\.claude/plugins/cache' SKILL.md || echo clean`
Expected: `clean`

- [ ] **Крок 5: Коміт**

```bash
cd "$DST" && git add skills/ && git commit -m "refactor(orchestrator): resolve all discovery paths against SDLC_HOME"
```

---

## Задача 3.3: Диспатч агента — Agent() → spawn субагента

**Файли:**
- Modify: `skills/pipeline-orchestrator/SKILL.md` рядки 645–730 (кроки 3b-3, 3c)

Це змістове ядро порту. Крок 3c зараз описує виклик тула Claude Code.

- [ ] **Крок 1: Переписати крок 3b-3 (резолв моделі)**

Замінити весь блок «**3b-3. Resolve model from agent frontmatter**» на:

```markdown
**3b-3. Resolve the agent role** — before spawning, resolve which Codex agent
role this dispatch uses:

- **Planning pass of the development phase** (Pass 1 in 3b-special): use the
  role named `{agent_name}_plan`. It declares the planning-tier model and a
  `PLANNING PASS ONLY` directive restricting it to writing the plan file. That
  restriction is instruction text, not a sandbox guarantee — the role needs
  `workspace-write` to write the plan at all.
- **Every other invocation** (including the development implementation pass):
  use the role named `{agent_name}`.

Both roles live at `{SDLC_HOME}/agents/{role}.toml` and are registered in
`$CODEX_HOME/config.toml` under `[agents.{role}]`. The role file — not this
skill — is the authority on model and reasoning effort. Read the role's
`model` key only to PRINT the tier in 3b-2; never to decide it.

If `{SDLC_HOME}/agents/{role}.toml` does not exist, HALT with:

```
❌ Agent role '{role}' referenced by profile '{stack}' is not installed.
   Run: bash {SDLC_HOME}/scripts/install.sh
```

> **Enforcement is not absolute.** Codex resolves a spawned agent's model as
> explicit spawn value → `[agents]` defaults → parent session value. The
> `enforce-agent-model.sh` PreToolUse hook pins the role's declared model onto
> every spawn, so a phase cannot silently run on the parent's model. But if
> `agents.enabled = false` in `config.toml`, no subagent spawns at all and the
> pipeline degenerates into a single-context run. `$sdlc-doctor` reports this.
```

- [ ] **Крок 2: Переписати крок 3c (спавн)**

Замінити блок «**3c. Spawn the agent** via the `Agent` tool…» разом із
JSON-прикладом і абзацами про `subagent_type` на:

```markdown
**3c. Spawn the agent.** Request a subagent of the resolved role and pass it the
prompt built in 3b-1. State the role name explicitly — Codex selects an agent
type by name from the `[agents.*]` registry:

> Spawn one agent of type `{role}` with the following prompt, wait for it to
> finish, and return its summary verbatim. Do not spawn any other agent for
> this phase.
>
> ```
> <the prompt built in 3b-1>
> ```

Three rules make this deterministic:

1. **One role, named explicitly.** Never describe the agent you want ("a
   Laravel expert") — name the registered role. The role registry is what
   carries the model tier.
2. **Never spawn a role that is not in `EFFECTIVE_PROFILE.agents_per_phase`**
   (or added via `agent_overrides`). The Step 2 run marker plus
   `enforce-agent-model.sh` enforce this for project-local agents; for
   everything else this rule is the only guard.
3. **One agent per phase invocation.** Aspect fan-out means several sequential
   spawns, not one spawn with several agents. Parallel spawns within a phase
   would race on the same files — the Codex docs warn about exactly this for
   write-heavy workflows.

Do not pass a `model` value yourself. The role file declares it and the
PreToolUse hook pins it; passing your own value only creates a second source of
truth that can drift.
```

- [ ] **Крок 3: Перевірити, що згадок тула Claude Code не лишилось**

Run: `grep -n 'subagent_type\|Agent({\|Agent tool' SKILL.md || echo clean`
Expected: `clean`

- [ ] **Крок 4: Коміт**

```bash
git add skills/ && git commit -m "refactor(orchestrator): replace Agent() dispatch with Codex role spawn"
```

---

## Задача 3.4: Решта host-специфічних місць

**Файли:**
- Modify: `skills/pipeline-orchestrator/SKILL.md`

- [ ] **Крок 1: Шляхи проєктних файлів `.claude/` → `.codex/`**

Рядки 278, 430, 435, 455, 486, 497 (`sdlc.local.yaml`) і 539, 545, 935, 1214
(run marker):

```bash
sed -i.bak \
  -e 's|\.claude/sdlc\.local\.yaml|.codex/sdlc.local.yaml|g' \
  -e 's|\.claude/\.sdlc-run-active\.json|.codex/.sdlc-run-active.json|g' \
  SKILL.md && rm -f SKILL.md.bak
grep -c '\.codex/sdlc\.local\.yaml\|\.codex/\.sdlc-run-active\.json' SKILL.md
```
Expected: `10`

- [ ] **Крок 2: MCP-тули дискавері (рядки 112, 122, 151, 1212)**

`mcp__skills__list_skills` і `mcp__plugins__suggest_plugin_install` не існують у
Codex. Видалити спробу MCP і лишити файловий шлях як єдиний:

- рядок 112: `Try mcp__skills__list_skills first. If unavailable or it errors:` →
  `Enumerate skills from the file system:`
- рядок 122: видалити абзац «If `mcp__skills__list_skills` did succeed…» цілком.
- рядок 151: `If mcp__plugins__suggest_plugin_install is available, call it.` →
  `Print the install command and let the user run it.`
- рядок 1212: рядок таблиці про недоступний `mcp__skills__list_skills` — видалити,
  фолбек тепер основний шлях.

- [ ] **Крок 3: Заборона `run_in_background` (рядок 1156)**

Замінити на формулювання Codex:

```markdown
- Dispatch a phase agent and continue without waiting for it. Every phase in
  Step 3 is synchronous by design — instruct the spawn to wait for the agent's
  result before returning. A fire-and-forget spawn skips the Step 3d artifact
  validation and the Step 3d-1 telemetry capture for that phase entirely.
```

- [ ] **Крок 4: Назви моделей у прикладах виводу (рядки 655–670)**

Приклади друку `▶ Phase 2/6: development — backend — plan → laravel-architect (opus)`
переписати на реальні імена: `(gpt-5.6-sol)`, `(gpt-5.6-terra)`, `(gpt-5.6-luna)`.
Імена агентів — у snake_case: `laravel_architect`.

```bash
sed -i.bak -e 's|(opus)|(gpt-5.6-sol)|g; s|(sonnet)|(gpt-5.6-terra)|g; s|(haiku)|(gpt-5.6-luna)|g' SKILL.md && rm -f SKILL.md.bak
```

- [ ] **Крок 5: `CLAUDE.md` у промптах фаз (рядки 1015, 1039, 1134)**

```bash
sed -i.bak 's|CLAUDE\.md|AGENTS.md|g' SKILL.md && rm -f SKILL.md.bak
```

- [ ] **Крок 6: Заборона правити кеш плагінів (рядок 1150)**

`- Modify files inside ~/.claude/plugins/cache/**` →
`- Modify files inside {SDLC_HOME}. The pipeline reads its own definition; it never edits it.`

- [ ] **Крок 7: Прогнати верифікатор**

Run: `cd "$DST" && bash scripts/verify-port.sh`
Expected: перевірки 1–5 зелені; перевірка 6 показує лише те, що ще не мігровано
(skills інших етапів). Жодного рядка з `pipeline-orchestrator/SKILL.md`.

- [ ] **Крок 8: Коміт**

```bash
git add skills/ && git commit -m "refactor(orchestrator): port remaining host-specific paths and tool names"
```

---

## Задача 3.5: Оновити frontmatter skill і опис виклику

**Файли:**
- Modify: `skills/pipeline-orchestrator/SKILL.md` (frontmatter, рядки 1–17)

- [ ] **Крок 1: Переписати блок `Use when`**

```yaml
---
name: pipeline-orchestrator
description: |
  Universal SDLC pipeline orchestrator with stack provider auto-discovery.
  Reads stack profiles from {SDLC_HOME}/stacks, picks the highest-priority match,
  executes a 5-phase pipeline (BA → Dev → QA → Sec → Docs) plus stack-defined
  extra phases.

  Use when:
  - The sdlc-start skill delegates a pipeline run
  - User asks to "run the SDLC pipeline" or "go through the full pipeline"
  - You need to coordinate specialist agents to deliver a complete feature

  Do NOT use for:
  - Trivial single-file edits (just edit directly)
  - Read-only questions about the codebase
  - Casual conversation
---
```

- [ ] **Крок 2: Перевірити, що frontmatter парситься**

Run: `head -1 SKILL.md | grep -q '^---$' && grep -q '^name:' SKILL.md && grep -q '^description:' SKILL.md && echo ok`
Expected: `ok`

- [ ] **Крок 3: Коміт**

```bash
git add skills/ && git commit -m "docs(orchestrator): update skill frontmatter for Codex invocation"
```

---

# Етап M4 — Точки входу

## Задача 4.1: Skill `sdlc-start`

**Файли:**
- Create: `skills/sdlc-start/SKILL.md`

- [ ] **Крок 1: Написати skill**

```markdown
---
name: sdlc-start
description: |
  Run the full SDLC pipeline (BA → Dev → QA → Security → Docs) for a feature,
  with auto-detection of the framework stack and git branching model.

  Use when the user asks to build a feature end-to-end, or types
  `$sdlc-start <feature description>`.

  Do NOT use for trivial single-file edits or read-only questions.
---

# SDLC: start a pipeline

## Arguments

Codex skills receive the user's prompt as free text — there is no `$ARGUMENTS`
substitution. Treat everything after the skill name as the feature description.

Recognised flags anywhere in that text (strip them before using the rest as the
feature description):

| Flag | Effect |
|---|---|
| `--stack=NAME` | Skip stack auto-detection, force this profile |
| `--workflow=NAME` | Force a workflow recipe |
| `--type=NAME` | Force the task type (feature/fix/hotfix/refactor/docs/chore) |
| `--force-preflight` | Bypass the dependency preflight cache |

## What to do

1. Read `$CODEX_HOME/sdlc-home` to get `SDLC_HOME`. If missing, tell the user to
   run `bash <repo>/scripts/install.sh` and stop.
2. Invoke the `pipeline-orchestrator` skill and follow its algorithm from Step 0.
3. Pass the cleaned feature description and any parsed flags to it.

Do not implement the pipeline here. This skill exists only to be a stable,
discoverable entry point; the algorithm lives in `pipeline-orchestrator`.
```

- [ ] **Крок 2: Перевірити структуру**

Run: `bash "$DST"/scripts/verify-port.sh 2>&1 | sed -n '/3\. skills/,/^$/p'`
Expected: skill порахований, без FAIL.

- [ ] **Крок 3: Коміт**

```bash
git add skills/sdlc-start && git commit -m "feat: sdlc-start entry-point skill"
```

---

## Задача 4.2: Решта чотирьох точок входу

**Файли:**
- Create: `skills/sdlc-doctor/SKILL.md`, `skills/sdlc-list-stacks/SKILL.md`,
  `skills/sdlc-security-init/SKILL.md`, `skills/sdlc-batch/SKILL.md`

Тіла беруться з `$SRC/plugins/sdlc/commands/*.md` — вони вже написані як
інструкції, змінюється лише обгортка й шляхи.

- [ ] **Крок 1: Скопіювати тіла**

```bash
cd "$DST"
for c in doctor list-stacks security-init batch; do
  mkdir -p "skills/sdlc-$c"
  cp "$SRC/plugins/sdlc/commands/$c.md" "skills/sdlc-$c/SKILL.md"
done
```

- [ ] **Крок 2: Замінити frontmatter кожного**

Файли команд мають frontmatter виду `description: …` без `name:`. Skills Codex
вимагають обидва поля. Для кожного з чотирьох файлів привести перший блок до:

```yaml
---
name: sdlc-<c>
description: <перший рядок старого description, одним реченням>
---
```

- [ ] **Крок 3: Оновити шляхи в тілах**

```bash
sed -i.bak \
  -e 's|~/\.claude/plugins/cache/[^ `]*|{SDLC_HOME}/|g' \
  -e 's|\.claude/sdlc\.local\.yaml|.codex/sdlc.local.yaml|g' \
  -e 's|CLAUDE_CODE_SUBAGENT_MODEL|agents.default_subagent_model|g' \
  -e 's|/sdlc:start|$sdlc-start|g; s|/sdlc:doctor|$sdlc-doctor|g' \
  -e 's|/sdlc:batch|$sdlc-batch|g; s|/sdlc:list-stacks|$sdlc-list-stacks|g' \
  -e 's|/sdlc:security-init|$sdlc-security-init|g' \
  skills/sdlc-*/SKILL.md && rm -f skills/sdlc-*/SKILL.md.bak
```

- [ ] **Крок 4: Переписати перевірку модельного роутингу в `sdlc-doctor`**

`doctor.md` перевіряє `CLAUDE_CODE_SUBAGENT_MODEL`. У Codex еквівалентні ризики інші.
Замінити відповідний розділ на перевірку трьох речей:

```markdown
5. **Check model-routing integrity.** Report:

   - `agents.enabled` in `$CODEX_HOME/config.toml`. If `false`, **no subagent
     spawns at all** — the pipeline runs as one context, every phase on the
     session model, and every telemetry number becomes meaningless. This is the
     single most important line of this report.
   - `agents.default_subagent_model` / `agents.default_subagent_reasoning_effort`.
     These win over the parent session but lose to the role file. Report them so
     a surprising tier has an explanation.
   - `agents.max_concurrent_threads_per_session`. Below 2 the aspect fan-out
     serialises; that is correct but slow, and worth stating.
   - Presence of `{SDLC_HOME}/hooks/enforce-agent-model.sh` in
     `$CODEX_HOME/hooks.json`. Without it, nothing pins the declared tier.
   - Any `[agents.<name>]` entry in `config.toml` whose `config_file` points at a
     path that no longer exists — a stale registration silently falls back to the
     default role.
```

- [ ] **Крок 5: Перевірити**

Run: `grep -rn 'CLAUDE\|/sdlc:' skills/sdlc-*/SKILL.md || echo clean`
Expected: `clean`

- [ ] **Крок 6: Коміт**

```bash
git add skills/ && git commit -m "feat: port four remaining entry-point skills"
```

---

# Етап M5 — Профілі, skills, рецепти

## Задача 5.1: Stack-профілі

**Файли:**
- Create: `stacks/*.md` (19 файлів)

- [ ] **Крок 1: Прогін «на суху»**

Run: `python3 scripts/convert-stack-profiles.py --src "$SRC" --out . --dry-run`
Expected: `19 profile(s), 106 agent name(s) normalised`

- [ ] **Крок 2: Реальний прогін**

Run: `python3 scripts/convert-stack-profiles.py --src "$SRC" --out .`
Expected: той самий підсумок.

- [ ] **Крок 3: Перевірити перехресні посилання на агентів**

Run: `bash scripts/verify-port.sh 2>&1 | sed -n '/2\. stack profile/,/^$/p'`
Expected: `ok   all agent references resolve`

- [ ] **Крок 4: Оновити імена convention skills на префіксовані (ADR-09)**

```bash
sed -i.bak -E 's/\b(laravel|symfony|django|nestjs|nextjs|react|vue|angular|python|java|spring|node|rn|js-foundation|php-foundation|python-foundation|java-foundation|csharp-foundation):([a-z0-9-]+)/sdlc-\2/g' stacks/*.md
rm -f stacks/*.bak
grep -h 'sdlc-' stacks/*.md | grep -o 'sdlc-[a-z0-9-]*' | sort -u | head -20
```
Expected: список виду `sdlc-eloquent-patterns`, `sdlc-laravel-conventions`, …

- [ ] **Крок 5: Коміт**

```bash
git add stacks/ && git commit -m "feat: migrate 19 stack profiles to the codex-sdlc registry"
```

---

## Задача 5.2: Конвенційні skills

**Файли:**
- Create: `skills/sdlc-<name>/SKILL.md` (64 файли)

- [ ] **Крок 1: Скопіювати з префіксом**

```bash
cd "$DST"
for s in "$SRC"/plugins/*/skills/*/SKILL.md; do
  n=$(basename "$(dirname "$s")")
  case "$n" in pipeline-orchestrator|batch-pipeline|architect-conventions) continue ;; esac
  mkdir -p "skills/sdlc-$n"
  cp "$s" "skills/sdlc-$n/SKILL.md"
done

# architect-conventions keeps its bare name: it is a core skill referenced by
# every architect agent, not a per-stack convention pack.
mkdir -p skills/architect-conventions
cp "$SRC"/plugins/sdlc/skills/architect-conventions/SKILL.md skills/architect-conventions/

ls skills | wc -l
```
Expected: 61 конвенційних + 8 власних ≈ `69`. Точне число залежить від дублікатів
імен між плагінами (`sqlalchemy-patterns` є і в `python-foundation`, і в
`fastapi-plugin`/`flask-plugin`) — див. крок 2.

- [ ] **Крок 2: Знайти й розв'язати колізії імен**

```bash
for s in "$SRC"/plugins/*/skills/*/SKILL.md; do basename "$(dirname "$s")"; done | sort | uniq -d
```
Expected: `sqlalchemy-patterns` (у трьох плагінах).

Для кожного дубліката: порівняти вміст. Якщо файли ідентичні — залишити один.
Якщо ні — залишити версію з `*-foundation` плагіна як базову, а розбіжності
перенести у відповідний stack-профіль через `phase_prompts_injection`.

```bash
md5 -q "$SRC"/plugins/python-foundation/skills/sqlalchemy-patterns/SKILL.md \
       "$SRC"/plugins/fastapi-plugin/skills/sqlalchemy-patterns/SKILL.md \
       "$SRC"/plugins/flask-plugin/skills/sqlalchemy-patterns/SKILL.md
```

- [ ] **Крок 3: Оновити `name:` у frontmatter кожного скопійованого skill**

Ім'я в frontmatter має збігатися з іменем каталогу, інакше явний виклик через `$`
не спрацює:

```bash
for d in skills/sdlc-*/; do
  n=$(basename "${d%/}")
  sed -i.bak -E "0,/^name:.*/s//name: $n/" "$d/SKILL.md"
  rm -f "$d/SKILL.md.bak"
done
grep -L "^name: sdlc-" skills/sdlc-*/SKILL.md || echo "all renamed"
```
Expected: `all renamed`

- [ ] **Крок 4: Прибрати згадки CLAUDE.md**

```bash
sed -i.bak 's|CLAUDE\.md|AGENTS.md|g' skills/*/SKILL.md && rm -f skills/*/SKILL.md.bak
```

- [ ] **Крок 5: Верифікація**

Run: `bash scripts/verify-port.sh 2>&1 | sed -n '/3\. skills/,/^$/p'`
Expected: `ok   NN skill(s) valid`, без FAIL.

- [ ] **Крок 6: Коміт**

```bash
git add skills/ && git commit -m "feat: migrate convention skills with sdlc- namespace prefix"
```

---

## Задача 5.3: Рецепти, схеми, довідники, security-patterns

**Файли:**
- Create: `workflows/*.yaml`, `schemas/*.json`, `references/*`, `security-patterns/*.yaml`

- [ ] **Крок 1: Скопіювати без змін**

```bash
cd "$DST"
cp "$SRC"/plugins/sdlc/workflows/*.yaml workflows/
cp -r "$SRC"/plugins/sdlc/workflows/test-fixtures workflows/
cp "$SRC"/plugins/sdlc/workflows/RESOLVER.md workflows/
cp "$SRC"/schemas/*.json schemas/
cp -r "$SRC"/plugins/sdlc/references/* references/
cp "$SRC"/plugins/sdlc/scripts/detect-git-flow.sh scripts/
cp "$SRC"/plugins/sdlc/scripts/test-detect-git-flow.sh scripts/
cp "$SRC"/plugins/sdlc/scripts/test-task-typing.sh scripts/
chmod +x scripts/*.sh
```

- [ ] **Крок 2: Перейменувати security-patterns по стеках**

```bash
for f in "$SRC"/plugins/*/security-patterns.yaml; do
  p=$(basename "$(dirname "$f")")
  cp "$f" "security-patterns/${p%-plugin}.yaml"
done
ls security-patterns | wc -l
```
Expected: `21`

- [ ] **Крок 3: Оновити шлях у RESOLVER.md**

```bash
sed -i.bak 's|~/\.claude/plugins/cache/sdlc/workflows/|{SDLC_HOME}/workflows/|g; s|<project>/\.claude/sdlc-workflows/|<project>/.codex/sdlc-workflows/|g' workflows/RESOLVER.md
rm -f workflows/RESOLVER.md.bak
```

- [ ] **Крок 4: Оновити шляхи в GIT-FLOW.md**

Окрім шляхів проєктних файлів, тут три місця, які `sed` по `.claude/` не ловить:
рядок 66 і 69 (`${CLAUDE_PLUGIN_ROOT}`) та рядок 102 (список файлів конвенцій).

```bash
sed -i.bak \
  -e 's|\.claude/sdlc\.local\.yaml|.codex/sdlc.local.yaml|g' \
  -e 's|\.claude/\.sdlc-git-flow\.json|.codex/.sdlc-git-flow.json|g' \
  -e 's|\${CLAUDE_PLUGIN_ROOT}|{SDLC_HOME}|g' \
  -e 's|`<project>/CLAUDE\.md`, `<project>/\.claude/CLAUDE\.md`|`<project>/AGENTS.md`, `<project>/.codex/AGENTS.md`|g' \
  references/GIT-FLOW.md
rm -f references/GIT-FLOW.md.bak
```

Рядок 69 говорить «якщо `${CLAUDE_PLUGIN_ROOT}` не встановлений (development
checkout), використайте фолбек» — після заміни цей фолбек беззмістовний,
бо `{SDLC_HOME}` резолвиться завжди (крок 0). Перепишіть абзац вручну:

```markdown
Run `bash {SDLC_HOME}/scripts/detect-git-flow.sh`. `{SDLC_HOME}` is resolved in
Step 0 of the orchestrator and is always available; there is no fallback path.
```

- [ ] **Крок 4b: Прогнати повний скан по всьому, що скопійовано дослівно**

```bash
grep -rEn 'CLAUDE_PLUGIN_ROOT|CLAUDE_CODE_SUBAGENT_MODEL|\.claude/|subagent_type|CLAUDE\.md|claude-plugin' \
  references/ workflows/ security-patterns/ schemas/ || echo clean
```
Expected: `clean`.

Станом на джерело цього плану `security-patterns/*.yaml` і `schemas/*.json`
чисті, а `workflows/RESOLVER.md` повністю покривається `sed` із кроку 3.
Якщо скан щось показує — це пропущений крок міграції, а не хиба верифікатора.

- [ ] **Крок 5: Прогнати тести git-flow — вони не залежать від хоста**

```bash
bash scripts/test-detect-git-flow.sh
bash scripts/test-task-typing.sh
```
Expected: обидва набори проходять повністю. Якщо ні — це регресія копіювання,
а не порту: скрипти чистий bash + git.

- [ ] **Крок 6: Злити runtime-dependencies.json**

21 файл із однаковою схемою зливаються в один. Зовнішні залежності
(`superpowers`, `mattpocock-skills`, `frontend-design`) — це плагіни Claude Code;
у Codex їх немає. Політика для всіх трьох стає `graceful-degrade`, а
`install_command` замінюється поясненням:

```bash
python3 - <<'PY'
import json, pathlib, os
src = pathlib.Path(os.environ["SRC"])
seen, merged = set(), []
for f in sorted(src.glob("plugins/*/runtime-dependencies.json")):
    for dep in json.loads(f.read_text()).get("dependencies", []):
        if dep["name"] in seen:
            continue
        seen.add(dep["name"])
        dep["policy"] = "graceful-degrade"
        dep["install_command"] = []
        dep["fallback_note"] = (
            dep.get("fallback_note", "")
            + " Not available on Codex — this dependency is a Claude Code plugin."
        ).strip()
        merged.append(dep)
out = {
    "_comment": "Merged from 21 per-plugin files. All external deps are Claude Code plugins with no Codex equivalent, so every policy is graceful-degrade. Kept so the orchestrator's Step 0a still runs and records availability flags.",
    "dependencies": merged,
}
pathlib.Path("runtime-dependencies.json").write_text(json.dumps(out, indent=2) + "\n")
print(f"{len(merged)} unique dependencies merged")
PY
```
Expected: `3 unique dependencies merged`

- [ ] **Крок 7: Сконвертувати MCP-фрагменти**

`laravel-plugin/mcp.json` — єдиний MCP-фрагмент у репозиторії. Формат Claude Code
(`mcpServers` у JSON) відрізняється від Codex (`[mcp_servers.<id>]` у TOML).

Create `mcp/laravel-boost.toml`:

```toml
# Laravel Boost MCP — Artisan-aware tools for the laravel_architect and
# artisan_specialist roles. Merge into $CODEX_HOME/config.toml, or reference
# from the roles' own mcp_servers key.
#
# Requires laravel/boost in the project (composer require laravel/boost --dev).
# Non-Docker setup: command = "php", args = ["artisan", "boost:mcp"]

[mcp_servers.laravel-boost]
command = "docker"
args = ["compose", "exec", "-T", "app", "php", "/var/www/artisan", "boost:mcp"]
enabled = true
startup_timeout_sec = 20
default_tools_approval_mode = "prompt"
```

- [ ] **Крок 8: Перевірити, що TOML валідний і ключ збігається з агентами**

```bash
mkdir -p mcp && python3 -c "import tomllib;print(list(tomllib.load(open('mcp/laravel-boost.toml','rb'))['mcp_servers']))"
grep -l 'laravel-boost' agents/*.toml
```
Expected: `['laravel-boost']`, і два файли ролей
(`agents/laravel_architect.toml`, `agents/artisan_specialist.toml`) — той самий
ідентифікатор сервера, що й у коментарі, який згенерував конвертер.

- [ ] **Крок 9: Коміт**

```bash
git add workflows/ schemas/ references/ security-patterns/ scripts/ mcp/ runtime-dependencies.json
git commit -m "feat: migrate workflows, schemas, references, security patterns, MCP"
```

---

# Етап M6 — Телеметрія і кост-модель

## Задача 6.1: Замінити доларову модель на токенну

**Файли:**
- Modify: `skills/pipeline-orchestrator/SKILL.md` рядки 733–770, 850–900
- Modify: `workflows/hotfix.yaml`
- Modify: `schemas/workflow.schema.json`

- [ ] **Крок 1: Переписати крок 3d-1 (збір телеметрії)**

Замінити прайс-таблицю (`opus: input $5/MTok` …) і обчислення `cost_usd` на:

```markdown
- `model` — the model declared by the agent's role file
  (`{SDLC_HOME}/agents/{role}.toml`). This is authoritative because the
  PreToolUse hook pins it at spawn time. Do not read it from the spawn result.
- `input_tokens`, `cached_input_tokens`, `output_tokens` — read from the
  subagent's usage report when present. When the pipeline runs under
  `codex exec --json`, these are exact: the `turn.completed` event carries a
  `usage` object with all three. In an interactive session they may be absent;
  fall back to `chars / 4` estimation and set
  `phases[N].usage_source: "estimated"` (default `"reported"`).

> **No dollar figures.** OpenAI does not publish per-token prices for the Codex
> model family in its documentation — usage is billed as ChatGPT Credits. This
> pipeline therefore reports tokens, never money. If official prices appear,
> add `{SDLC_HOME}/pricing.toml` and compute a derived `cost_usd` from the token
> counts already recorded here; the telemetry shape does not need to change.
```

- [ ] **Крок 2: Переписати крок 3d-3 (кост-кеп)**

`CONTEXT.max_total_cost_usd` → `CONTEXT.max_total_output_tokens`. Блок друку:

```
💸 Output-token cap exceeded for workflow '{active_workflow}'
   Cap: {max_total_output_tokens} tokens   Spent so far: {running_total} (through phase {phase_name})
   Remaining phases: {list}
```

Логіка (continue / stop here, `cost_cap_overridden`) не змінюється.

- [ ] **Крок 3: Оновити телеметричний JSON (рядки 850–900)**

- прибрати: `cost_usd` з кожної фази, `total_cost_usd`, `max_total_cost_usd`
- додати: `usage_source` до кожної фази
- `cost_scope: "subagent_phases_only"` → `token_scope: "subagent_phases_only"`
- лишити без змін: `total_input_tokens`, `total_output_tokens`,
  `total_cached_input_tokens`, `cache_hit_ratio`

- [ ] **Крок 4: Оновити рецепт hotfix**

```bash
python3 - <<'PY'
import pathlib, re
p = pathlib.Path("workflows/hotfix.yaml")
t = p.read_text()
t = re.sub(r"caps:\n(?:  #.*\n)*  max_total_cost_usd: [\d.]+\n",
"""caps:
  # Runaway guard, not a routine blocker. A hotfix runs dev (sol plan pass +
  # terra implement pass) + qa + security; under the 200-LOC ceiling above that
  # lands around 25-35k output tokens. The cap sits ~2x over that so it fires on
  # pathology (QA retry storms, oversized diffs) and never on a normal run.
  max_total_output_tokens: 70000
""", t)
p.write_text(t)
print(t)
PY
```
Expected: у виводі `max_total_output_tokens: 70000` і жодного `usd`.

- [ ] **Крок 5: Оновити схему рецепта**

У `schemas/workflow.schema.json` знайти властивість `caps.max_total_cost_usd`
і замінити на:

```json
"max_total_output_tokens": {
  "type": "integer",
  "minimum": 1000,
  "description": "Runaway guard: abort-prompt threshold on cumulative subagent output tokens for the whole run."
}
```

- [ ] **Крок 6: Перевірити, що доларів не лишилось**

Run: `grep -rn 'cost_usd\|MTok\|\$[0-9]' skills/ workflows/ schemas/ || echo clean`
Expected: `clean`

- [ ] **Крок 7: Коміт**

```bash
git add skills/ workflows/ schemas/
git commit -m "refactor: replace USD cost model with output-token accounting"
```

---

## Задача 6.2: Валідація виходу фази через `--output-schema`

**Файли:**
- Create: `schemas/phase-output/{business_analysis,development,qa,security,documentation}.json`
- Modify: `skills/pipeline-orchestrator/SKILL.md` крок 3e

- [ ] **Крок 1: Створити схему для BA**

Create `schemas/phase-output/business_analysis.json`:

```json
{
  "type": "object",
  "required": ["scope", "acceptance_criteria", "complexity"],
  "additionalProperties": true,
  "properties": {
    "scope": { "type": "string", "minLength": 40 },
    "acceptance_criteria": {
      "type": "array",
      "minItems": 1,
      "items": { "type": "string", "minLength": 10 }
    },
    "open_questions": { "type": "array", "maxItems": 3, "items": { "type": "string" } },
    "complexity": { "type": "string", "enum": ["small", "medium", "large"] }
  }
}
```

- [ ] **Крок 2: Створити схему для QA**

Create `schemas/phase-output/qa.json`:

```json
{
  "type": "object",
  "required": ["tests_added", "passing", "failing", "iterations_used", "status"],
  "additionalProperties": true,
  "properties": {
    "tests_added": { "type": "integer", "minimum": 0 },
    "passing": { "type": "integer", "minimum": 0 },
    "failing": { "type": "integer", "minimum": 0 },
    "skipped": { "type": "integer", "minimum": 0 },
    "coverage_percent": { "type": "number", "minimum": 0, "maximum": 100 },
    "iterations_used": { "type": "integer", "minimum": 0, "maximum": 3 },
    "status": { "type": "string", "enum": ["complete", "incomplete-blocked"] }
  }
}
```

- [ ] **Крок 3: Створити схему для security**

Create `schemas/phase-output/security.json`:

```json
{
  "type": "object",
  "required": ["critical", "high", "medium", "low", "fixes_applied"],
  "additionalProperties": true,
  "properties": {
    "critical": { "type": "integer", "minimum": 0 },
    "high": { "type": "integer", "minimum": 0 },
    "medium": { "type": "integer", "minimum": 0 },
    "low": { "type": "integer", "minimum": 0 },
    "fixes_applied": { "type": "array", "items": { "type": "string" } },
    "outstanding": { "type": "array", "items": { "type": "string" } }
  }
}
```

- [ ] **Крок 4: Створити схему для development**

Create `schemas/phase-output/development.json`:

```json
{
  "type": "object",
  "required": ["files_created", "files_modified", "decisions"],
  "additionalProperties": true,
  "properties": {
    "files_created": { "type": "array", "items": { "type": "string" } },
    "files_modified": { "type": "array", "items": { "type": "string" } },
    "decisions": { "type": "array", "minItems": 1, "items": { "type": "string" } },
    "deviations": { "type": "array", "items": { "type": "string" } },
    "blockers": { "type": "array", "items": { "type": "string" } }
  }
}
```

- [ ] **Крок 5: Створити схему для documentation**

Create `schemas/phase-output/documentation.json`:

```json
{
  "type": "object",
  "required": ["pr_url", "release_note"],
  "additionalProperties": true,
  "properties": {
    "pr_url": { "type": "string", "minLength": 10 },
    "release_note": { "type": "string", "minLength": 20 },
    "back_merge_required": { "type": ["string", "null"] }
  }
}
```

- [ ] **Крок 6: Перевірити, що всі п'ять — валідний JSON**

```bash
for f in schemas/phase-output/*.json; do python3 -c "import json;json.load(open('$f'))" || echo "BAD $f"; done; echo done
```
Expected: `done` без жодного `BAD`.

- [ ] **Крок 7: Оновити крок 3e оркестратора**

```markdown
**3e. Validate phase output.**

When this run is headless (`codex exec`), pass
`--output-schema {SDLC_HOME}/schemas/phase-output/{phase}.json` to the phase
invocation. The runtime enforces the contract; a phase that cannot produce a
conforming object fails loudly instead of returning prose that looks fine.

When running interactively, no schema flag is available, so check the compact
summary by hand — the same checks as before:

- BA phase: must contain acceptance criteria or scope bullets.
- Development phase: must list files changed.
- QA phase: must report pass/fail counts.
- Security phase: must report severity counts.
- Docs phase: must contain a PR URL or commit hash.

If validation fails, **do not proceed** — ask the user how to handle
(retry, skip, abort).
```

- [ ] **Крок 8: Коміт**

```bash
git add schemas/ skills/ && git commit -m "feat: JSON Schema contracts for phase outputs in headless runs"
```

---

# Етап M7 — Batch

## Задача 7.1: Скрипт паралельних worktree-прогонів

**Файли:**
- Create: `scripts/batch-run.sh`
- Modify: `skills/batch-pipeline/SKILL.md`

- [ ] **Крок 1: Скопіювати skill і зафіксувати базу**

```bash
mkdir -p skills/batch-pipeline
cp "$SRC"/plugins/sdlc/skills/batch-pipeline/SKILL.md skills/batch-pipeline/
git add skills/batch-pipeline && git commit -m "chore: import batch-pipeline verbatim as porting baseline"
```

- [ ] **Крок 2: Написати `scripts/batch-run.sh`**

```bash
#!/usr/bin/env bash
# Run one SDLC pipeline per task in an isolated git worktree.
#
# Replaces the Agent tool's isolation:"worktree" parameter, which Codex has no
# equivalent for. Because we create the worktree ourselves, we also choose the
# branch name — so unlike the Claude Code implementation, batch runs DO follow
# the project's branch-naming convention.
#
# Usage: scripts/batch-run.sh <base-branch> <task-file>
#   <task-file>: one task description per line; blank lines and #comments ignored.
set -euo pipefail

BASE="${1:?usage: batch-run.sh <base-branch> <task-file>}"
TASKS_FILE="${2:?usage: batch-run.sh <base-branch> <task-file>}"
REPO="$(git rev-parse --show-toplevel)"
STAMP="$(git rev-parse --short HEAD)"
WORKTREE_ROOT="${WORKTREE_ROOT:-$(dirname "$REPO")/.sdlc-batch}"
MAX_PARALLEL="${MAX_PARALLEL:-3}"

mkdir -p "$WORKTREE_ROOT"
pids=()
slugs=()

slugify() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9]\+/-/g' -e 's/^-//' -e 's/-$//' | cut -c1-40
}

run_one() {
    local task="$1" slug="$2"
    local wt="$WORKTREE_ROOT/$slug"
    local branch="feature/$slug"

    git -C "$REPO" worktree add -b "$branch" "$wt" "$BASE" >/dev/null 2>&1 || {
        printf 'SKIP %s: worktree/branch already exists\n' "$slug"
        return 0
    }
    (
        cd "$wt"
        SDLC_NONINTERACTIVE=true codex exec --json --sandbox workspace-write \
            "Use the sdlc-start skill for this task: $task" \
            > "$WORKTREE_ROOT/$slug.jsonl" 2>"$WORKTREE_ROOT/$slug.err"
    )
    printf 'DONE %s (exit %d)\n' "$slug" "$?"
}

while IFS= read -r task; do
    case "$task" in ''|'#'*) continue ;; esac
    slug="$(slugify "$task")"
    slugs+=("$slug")
    run_one "$task" "$slug" &
    pids+=($!)
    while [ "$(jobs -rp | wc -l)" -ge "$MAX_PARALLEL" ]; do wait -n; done
done < "$TASKS_FILE"

wait

printf '\n=== batch summary (base %s @ %s) ===\n' "$BASE" "$STAMP"
for slug in "${slugs[@]}"; do
    f="$WORKTREE_ROOT/$slug.jsonl"
    if [ -s "$f" ]; then
        tokens=$(jq -s '[.[] | select(.type=="turn.completed") | .usage.output_tokens] | add // 0' "$f" 2>/dev/null)
        printf '  %-42s output_tokens=%s\n' "$slug" "${tokens:-?}"
    else
        printf '  %-42s NO OUTPUT (see %s.err)\n' "$slug" "$slug"
    fi
done
printf '\nWorktrees kept at %s. Remove with:\n  git worktree remove <path>\n' "$WORKTREE_ROOT"
```

- [ ] **Крок 3: Тест на двох тривіальних задачах**

```bash
cd "$DST" && chmod +x scripts/batch-run.sh
printf 'add a CONTRIBUTING note about commit style\nadd a LICENSE header check script\n' > /tmp/tasks.txt
bash scripts/batch-run.sh main /tmp/tasks.txt
```
Expected: два рядки `DONE`, підсумкова таблиця з `output_tokens=` для кожного,
дві гілки `feature/add-a-...` у `git branch --list 'feature/*'`.

- [ ] **Крок 4: Прибрати після тесту**

```bash
git worktree list | awk '/\.sdlc-batch/ {print $1}' | xargs -I{} git worktree remove --force {}
git branch -D $(git branch --list 'feature/add-a-*' | tr -d ' ') 2>/dev/null || true
```

- [ ] **Крок 5: Оновити `batch-pipeline/SKILL.md`**

Три правки:

1. Розділ «Known limitation: batch branches ignore the learned naming convention»
   **видалити цілком** — він більше не відповідає дійсності (див. коментар у
   `batch-run.sh`). Замість нього:

```markdown
## Branch naming

Unlike the Claude Code implementation, this runner creates the worktree and its
branch itself, so batch branches follow the project's convention from
`references/GIT-FLOW.md` Step E. The PR base is still derived from the task type
and the detected branching model, not from the branch name.
```

2. Усі згадки `Agent` tool із `isolation: "worktree"` → виклик
   `{SDLC_HOME}/scripts/batch-run.sh`.
3. Шляхи `.claude/` → `.codex/`.

- [ ] **Крок 6: Перевірити**

Run: `grep -n 'isolation\|Agent tool\|\.claude/' skills/batch-pipeline/SKILL.md || echo clean`
Expected: `clean`

- [ ] **Крок 7: Коміт**

```bash
git add scripts/batch-run.sh skills/batch-pipeline/
git commit -m "feat: worktree-based batch runner replacing isolation parameter"
```

---

# Етап M8 — Валідація end-to-end

## Задача 8.1: Прогін на кожному сімействі стеків

Не потрібно перевіряти всі 19 профілів окремо — вони відрізняються лише даними.
Потрібно перевірити кожен **механізм**: односпекторний профіль, мультиаспектний,
композицію двох плагінів, extra-фазу, fallback на vanilla.

**Файли:**
- Create: `docs/port-notes/e2e-results.md`

- [ ] **Крок 1: Побудувати п'ять тестових проєктів**

```bash
mkdir -p /tmp/sdlc-e2e && cd /tmp/sdlc-e2e

# 1. vanilla — жодного профілю не має збігтися, крім priority 0
mkdir -p vanilla && (cd vanilla && git init -q && echo '# app' > README.md && git add -A && git commit -qm init)

# 2. laravel — backend+database, extra-фаза "database"
mkdir -p laravel && (cd laravel && git init -q && \
  printf '{"require":{"laravel/framework":"^11.0"}}' > composer.json && \
  git add -A && git commit -qm init)

# 3. laravel + inertia-vue — композиція двох профілів по аспектах
mkdir -p fullstack && (cd fullstack && git init -q && \
  printf '{"require":{"laravel/framework":"^11.0"}}' > composer.json && \
  printf '{"dependencies":{"@inertiajs/vue3":"^1.0","vue":"^3.4"}}' > package.json && \
  git add -A && git commit -qm init)

# 4. nextjs — мультиаспектний одиничний профіль (backend+frontend, priority 250)
mkdir -p nextapp && (cd nextapp && git init -q && \
  printf '{"dependencies":{"next":"^15.0","react":"^19.0"}}' > package.json && \
  git add -A && git commit -qm init)

# 5. django — конкурує з python-plugin, має виграти по priority
mkdir -p djangoapp && (cd djangoapp && git init -q && \
  touch manage.py && printf 'Django>=5.0\n' > requirements.txt && \
  git add -A && git commit -qm init)
```

- [ ] **Крок 2: Перевірити лише детекцію (без повного пайплайну)**

```bash
for p in vanilla laravel fullstack nextapp djangoapp; do
  echo "=== $p ==="
  (cd /tmp/sdlc-e2e/$p && codex exec --sandbox read-only \
     'Use the sdlc-list-stacks skill. Print only the resolved per-aspect winners table.' 2>/dev/null | tail -12)
done
```

Expected:

| Проєкт | primary | backend | frontend | database |
|---|---|---|---|---|
| vanilla | vanilla | vanilla | vanilla | vanilla |
| laravel | laravel | laravel | — | laravel |
| fullstack | laravel | laravel | inertia-vue | laravel |
| nextapp | nextjs | nextjs | nextjs | — |
| djangoapp | django | django | — | django |

> Якщо `fullstack` віддає frontend профілю `vue` замість `inertia-vue` — це
> помилка пріоритетів після конвертації (175 проти 150), а не Codex. Звірте
> `stacks/inertia-vue.md`.

- [ ] **Крок 3: Повний прогін пайплайну на laravel-проєкті**

```bash
cd /tmp/sdlc-e2e/laravel
codex exec --sandbox workspace-write --json \
  'Use the sdlc-start skill: add a health-check endpoint returning app version and DB connectivity' \
  > /tmp/sdlc-e2e/laravel-run.jsonl 2>&1
```

Перевірити п'ять речей:

```bash
cd /tmp/sdlc-e2e/laravel
ls docs/plans/*/                              # 1. артефакти фаз створені
cat docs/plans/*/_telemetry.json | jq '.phases[] | {phase, agent, model}'   # 2. тіри
jq -s '[.[] | select(.type=="turn.completed")] | length' /tmp/sdlc-e2e/laravel-run.jsonl  # 3. фази
git branch --show-current                     # 4. гілка створена за конвенцією
cat docs/plans/_model-enforcement.log 2>/dev/null || echo "no overrides — good"  # 5.
```

Expected:
1. каталог `docs/plans/<slug>/` із `01-business-analysis.md` … `05-pr.md`
2. `business_analyst` → `gpt-5.6-sol`, `laravel_architect` → `gpt-5.6-terra`,
   `document_writer` → `gpt-5.6-luna`
3. кількість завершених тредів ≥ кількості фаз
4. гілка виду `feature/health-check-endpoint`
5. лог порожній або відсутній

- [ ] **Крок 4: Записати результати**

Create `docs/port-notes/e2e-results.md` — таблиця з кроку 2, вивід кроку 3,
і окремий розділ «Розбіжності з Claude Code» для всього, що відрізнялось.

- [ ] **Крок 5: Коміт**

```bash
cd "$DST" && git add docs/port-notes/e2e-results.md
git commit -m "test: end-to-end validation across five stack detection scenarios"
```

---

## Задача 8.2: Регресійна перевірка двопрохідного гейту

Найлегша річ, яку тихо втратити при порті: гейт «план → людина → імплементація».
Якщо він зникне, пайплайн і далі виглядатиме робочим.

- [ ] **Крок 1: Прогін в інтерактивному режимі**

```bash
cd /tmp/sdlc-e2e/laravel && codex
```
Далі в сесії: `$sdlc-start add a soft-delete flag to the users table`

- [ ] **Крок 2: Перевірити чотири речі вручну**

- [ ] надруковано блок `📋 Implementation plan ready for development — backend.`
- [ ] сесія **зупинилась** і чекає на approve / request changes / abort
- [ ] файл `docs/plans/<slug>/02-development-plan-backend.md` існує **до** відповіді
- [ ] у `docs/plans/<slug>/` **немає** `02-development-backend.md` до approve
- [ ] `git status --porcelain` показує **лише** файли під `docs/plans/` —
      план-прохід має `workspace-write`, тож єдина перевірка того, що він не
      чіпав код, це стан робочого дерева. Будь-який інший змінений файл —
      порушення `PLANNING PASS ONLY`, і це баг рівня «гейт не працює»

- [ ] **Крок 3: Відповісти `request changes` і перевірити повторний прохід**

Expected: новий спавн ролі `laravel_architect_plan` (не `laravel_architect`),
план перезаписаний, гейт повторився.

- [ ] **Крок 4: Відповісти `approve` і перевірити зміну ролі**

Expected: спавн ролі `laravel_architect`, з'явився `02-development-backend.md`,
код у робочому дереві змінився.

- [ ] **Крок 5: Записати результат у `docs/port-notes/e2e-results.md`**

---

## Задача 8.3: Фінальна верифікація і документація

**Файли:**
- Create: `codex-sdlc/README.md`
- Create: `codex-sdlc/CHANGELOG.md`

- [ ] **Крок 1: Верифікатор має бути повністю зеленим**

Run: `cd "$DST" && bash scripts/verify-port.sh`
Expected: `All checks passed.`

- [ ] **Крок 2: Написати README**

Розділи, обов'язкові до наявності:
- що це і для чого (одна фраза + діаграма фаз)
- установка: `git clone` → `bash scripts/install.sh` → `codex` → `$sdlc-start …`
- таблиця 19 стеків із priority і aspects (генерується з `stacks/`)
- таблиця тірів моделей із ADR-03
- як додати свій стек-профіль (файл у `stacks/`, не плагін — ADR-07)
- чим відрізняється від версії для Claude Code — з посиланням на
  `docs/port-notes/01-DECISIONS.md`

Таблицю стеків згенерувати, а не писати руками:

```bash
python3 - <<'PY'
import re, pathlib
rows = []
for p in sorted(pathlib.Path("stacks").glob("*.md")):
    fm = p.read_text()[3:]
    fm = fm[:fm.find("\n---")]
    g = lambda k: (re.search(rf"^{k}:\s*(.+)$", fm, re.M) or [None, "—"])[1].strip()
    rows.append((g("stack"), g("priority"), g("aspects"), g("source_plugin")))
print("| Stack | Priority | Aspects | Origin |")
print("|---|---:|---|---|")
for r in sorted(rows, key=lambda r: -int(r[1]) if r[1].isdigit() else 0):
    print(f"| `{r[0]}` | {r[1]} | {r[2]} | {r[3]} |")
PY
```

- [ ] **Крок 3: Написати CHANGELOG**

```markdown
# Changelog

## 0.1.0 — initial Codex port

Ported from AratKruglik/claude-sdlc (Claude Code marketplace, v1.4.1).

### Behaviour preserved
- 5-phase pipeline with per-aspect stack resolution
- Two-pass development phase with human approval gate
- Git-flow detection, task typing, PR base selection
- Skip-rules, workflow recipes, run marker, off-roster agent denial

### Behaviour changed
- 24 plugins collapsed into one flat repository (ADR-02)
- Entry points are skills, not slash commands (ADR-08)
- Cost accounting is in output tokens, not USD (ADR-11)
- Batch isolation is a git-worktree script, not a tool parameter (ADR-13)
- Batch branches now follow the project's naming convention (was a known
  limitation upstream)

### Behaviour gained
- Per-agent `sandbox_mode`: planning roles are read-only at runtime (ADR-04)
- `SubagentStop` telemetry independent of what the agent reports
- JSON Schema validation of phase output in headless runs (ADR-12)
```

- [ ] **Крок 4: Фінальний коміт і тег**

```bash
git add README.md CHANGELOG.md
git commit -m "docs: README and CHANGELOG for the 0.1.0 Codex port"
git tag -a v0.1.0 -m "Initial Codex port of claude-sdlc v1.4.1"
```

---

# Гейти між етапами

Не переходьте далі, доки не виконано:

| Після етапу | Умова |
|---|---|
| M1 | Задача 1.3 крок 4 — субагент реально спавниться і відповідає |
| M2 | `bash hooks/test-enforce-agent-model.sh` → `7 passed, 0 failed` |
| M3 | `grep -c '\.claude' skills/pipeline-orchestrator/SKILL.md` → `0` |
| M5 | `bash scripts/verify-port.sh` — перевірки 1–5 зелені |
| M6 | `grep -rn 'cost_usd\|MTok' skills/ workflows/ schemas/` → порожньо |
| M8 | `bash scripts/verify-port.sh` → `All checks passed.` |

---

# Що свідомо не портується

| Артефакт | Чому |
|---|---|
| `.claude-plugin/marketplace.json` | Немає задокументованого механізму інсталяції плагінів із git — ADR-02 |
| `MODEL-ROUTING.md` (20 KB) | 80% документа — обґрунтування доларових тірів. Переписати з нуля після появи офіційних цін, а не портувати |
| `install_command` у runtime-dependencies | Команди `/plugin install` не існує в Codex |
| Гранулярний allowlist тулів (`tools:`) | Немає аналога; замінено на `sandbox_mode` — ADR-05 |
| Хук `mcp__plugins__suggest_plugin_install` | Тула не існує |
| `docs/superpowers/` | Плани й специфікації розробки старого репо, не частина продукту |
| 24 × `.claude-plugin/plugin.json` | Плагінів більше немає як сутностей — ADR-02. Межі збережені як `source_plugin:` у stack-профілі |
| `ARCHITECTURE.md`, `CONTRIBUTING.md` старого репо | Описують маркетплейс-архітектуру, якої в порті немає. README пишеться заново — задача 8.3 |
| `plugins/sdlc/templates/cost-baseline.md` | Шаблон доларового кост-бейслайну — беззмістовний без цін, ADR-11 |

---

# Оцінка

| Етап | Обсяг | Ризик |
|---|---|---|
| M0 бутстрап | 2 задачі | низький |
| M1 агенти | 3 задачі, конвертер готовий | **гейт**: спавн має працювати |
| M2 хуки | 3 задачі, хук готовий і протестований | низький |
| M3 оркестратор | 5 задач, 24 точкові правки | **високий** — змістове ядро |
| M4 точки входу | 2 задачі | середній: `$ARGUMENTS` немає |
| M5 профілі/skills | 3 задачі, конвертери готові | низький, крім колізій імен |
| M6 телеметрія | 2 задачі | середній |
| M7 batch | 1 задача | середній |
| M8 валідація | 3 задачі | — |

Найдовші етапи — M3 і M8. Усе між ними значною мірою механічне: конвертери
написані й перевірені на реальному дереві цього репозиторію.
