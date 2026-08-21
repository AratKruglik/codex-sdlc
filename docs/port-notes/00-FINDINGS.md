# Можливості Codex CLI — перевірка за офіційною документацією

Джерело: офіційна документація OpenAI, `developers.openai.com/codex/*`
(редиректить на `learn.chatgpt.com/docs/*`), станом на 2026-08-21.
Перевірені сторінки: subagents, hooks, build-skills, plugins, build-plugins,
skills-and-plugins, config-reference, config-advanced, environment-variables,
non-interactive-mode, models, agents-md, developer-commands (CLI), codex-sdk.

Локально `codex` не встановлений (у PATH лише shim), тож поведінку зібраного
бінарника не перевіряв — усе нижче з документації.

---

## Підсумок перевірки: три мої попередні твердження були хибними

| Що я казав раніше | Що каже офіційна документація |
|---|---|
| «Субагенти за feature-флагами `multi_agent_v2`, під питанням» | **Увімкнені за замовчуванням.** `agents.enabled` = `true` за дефолтом; вимикається явно. Це не експеримент. |
| «Треба перевірити, чи PreToolUse-хук уміє мутувати вхід» | **Уміє.** `permissionDecision: "allow"` + `updatedInput` — той самий JSON-контракт, що й у Claude Code. |
| «У Codex немає драбини тірів, лише `reasoning_effort`» | **Драбина є:** `gpt-5.6-sol` / `gpt-5.6-terra` / `gpt-5.6-luna` (+ `gpt-5.3-codex-spark`) — capability/cost-градієнт, **плюс** ортогональний `model_reasoning_effort`. |

І одне нове, чого я раніше не знав: **у Codex CLI немає користувацьких slash-команд.**

---

## 1. Субагенти — ✅ повний аналог, місцями кращий

**Визначення ролі** — окремий TOML-файл:
- персональні: `~/.codex/agents/*.toml`
- проєктні: `.codex/agents/*.toml`

Обов'язкові поля: `name`, `description`, `developer_instructions`.
Опційні: `model`, `model_reasoning_effort`, `sandbox_mode`, `mcp_servers`, `skills.config`.

```toml
name = "pr_explorer"
description = "Read-only codebase explorer for gathering evidence"
model = "gpt-5.3-codex-spark"
model_reasoning_effort = "medium"
sandbox_mode = "read-only"
developer_instructions = """
Stay in exploration mode. Trace execution paths, cite files and symbols.
"""
```

Реєстр у `config.toml`:
- `agents.enabled` (bool, default `true`)
- `agents.max_concurrent_threads_per_session`
- `agents.default_subagent_model`
- `agents.default_subagent_reasoning_effort`
- `agents.interrupt_message`
- `agents.<name>.description` — «role guidance shown to Codex when choosing and spawning that agent type»
- `agents.<name>.config_file` — «path to a TOML config layer for that role»

Вбудовані ролі: `default`, `worker`, `explorer`.

Пріоритет моделі при спавні: **explicit spawn value → `[agents]` defaults → parent's value.**

Ізоляція контексту: підтверджена — субагенти отримують «noisy intermediate output such as
exploration notes, test logs, stack traces» у власних тредах, а батько отримує
«summaries instead of raw intermediate output». Це рівно наш compact-handoff контракт,
але забезпечений хостом.

`sandbox_mode` **per-agent** — цього в Claude Code немає. BA і security-analyst можна
буквально замкнути в `read-only` на рівні рантайму, а не проханням у промпті.

⚠️ **Але:** документація **не описує сигнатуру тулів спавну**. Вона описує спавн
природною мовою («spawn two agents», «delegate this work in parallel», «use one agent
per point») + модель «request a specific model or reasoning effort **in your prompt**».
Це м'якший контракт, ніж `Agent({subagent_type, model, description})`. Див. розділ 6.

---

## 2. Хуки — ✅ повна відповідність, ширший набір подій

Події (11): `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PreCompact`, `PostCompact`,
`SessionStart`, `SessionEnd`, `UserPromptSubmit`, `Stop`, **`SubagentStart`**, **`SubagentStop`**.

Структура — та сама триярусна (подія → matcher group → handlers), у двох форматах:

```toml
[[hooks.PreToolUse]]
matcher = "^Bash$"

[[hooks.PreToolUse.hooks]]
type = "command"
command = "python3 /path/to/script.py"
timeout = 30
statusMessage = "Checking Bash command"
```

або `hooks.json` з точно тією ж схемою, що у нас зараз.

Джерела (за пріоритетом): `~/.codex/hooks.json` або `~/.codex/config.toml` →
`<repo>/.codex/hooks.json` або `<repo>/.codex/config.toml` → **плагінні хуки через
`hooks/hooks.json`** → enterprise `requirements.toml`.

stdin: `session_id`, `hook_event_name`, `cwd`, `model`, `permission_mode`,
`transcript_path`, `turn_id` + event-specific (`tool_name`, `tool_input`, `tool_response`, …).

stdout — можливості по подіях:

| Подія | Deny | Мутація входу | Блок тула |
|---|---|---|---|
| `PreToolUse` | так | **так (`updatedInput`)** | так (`permissionDecision: "deny"`) |
| `PermissionRequest` | так | ні | так |
| `PostToolUse` | ні | ні | може блокувати продовження |
| `UserPromptSubmit` | так | ні | так (`decision: "block"`) |
| `Stop` / `SubagentStop` | ні | ні | може вимагати продовження |

```json
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow",
 "updatedInput":{"command":"echo rewritten"}}}
```

**Наслідок для порту:** `enforce-agent-model.sh` (380 рядків) переноситься майже дослівно —
змінюється лише парсинг payload та назва тула. А `SubagentStart`/`SubagentStop` дають те,
чого в нас немає: телеметрію фази на рівні хоста замість парсингу compact-summary.

Додатково є `async = true` для хука у фоні та `additionalContextLimit`.

---

## 3. Skills — ✅ той самий формат, інші шляхи

Layout:
```
my-skill/
├── SKILL.md          (обов'язково)
├── scripts/          (опційно)
├── references/       (опційно)
├── assets/           (опційно)
└── agents/openai.yaml (опційно)
```

Frontmatter: `name`, `description` — рівно як у нас.

Дискавері (за пріоритетом): `$CWD/.agents/skills` → `$REPO_ROOT/.agents/skills` →
`$HOME/.agents/skills` → `/etc/codex/skills` → вбудовані.

Виклик: явний — `$` у Codex CLI (`@` у ChatGPT), або `/skills`; неявний — за `description`.
`agents/openai.yaml` → `policy.allow_implicit_invocation: false` вимикає неявний.

⚠️ Корінь skills — `.agents/skills`, а **не** `skills/` всередині плагіна.
Namespacing виду `plugin:skill` у документації **не описаний** → можливі колізії імен
(у нас зараз convention_skills іменуються саме `laravel:eloquent-patterns`).

---

## 4. Плагіни — ⚠️ найслабша ланка

Маніфест: `.codex-plugin/plugin.json`

```json
{
  "name": "meeting-follow-up",
  "version": "1.0.0",
  "description": "Turn meeting notes into decisions and next steps",
  "skills": "./skills/"
}
```

Плагін може містити: skills, connectors, MCP-сервери, browser extensions, hooks,
scheduled task templates. У CLI є браузер плагінів `/plugins`.
Конфіг: `plugins.<plugin>.mcp_servers.<server>.enabled` / `enabled_tools` / `disabled_tools` /
`default_tools_approval_mode`.

**Чого в документації НЕМАЄ** (перевірено на build-plugins, plugins, skills-and-plugins,
environment-variables):
- полів маніфесту для `agents/` — тобто **чи може плагін постачати ролі субагентів, не задокументовано**;
- шляху встановлення плагінів на диску (аналог `~/.claude/plugins/cache/**`);
- змінної оточення на корінь плагіна (аналог `CLAUDE_PLUGIN_ROOT`);
- формату `marketplace.json` та інсталяції з git/локального шляху (згадується лише
  «local marketplace» для тестування).

**Це прямо ламає Stack Provider Pattern у поточному вигляді.** Наш оркестратор робить
`Glob ~/.claude/plugins/cache/**/stack.md`, щоб знайти профілі стеків. У Codex немає
задокументованого еквівалента цього шляху. Обхід: класти stack-профілі у
`~/.agents/skills/…` або `<repo>/.agents/skills/…` (це задокументовані й стабільні шляхи)
і скановані саме там, або оформити кожен stack-провайдер як skill.

---

## 5. Моделі та вартість — ⚠️ драбина є, цін немає

| Модель | Позиціонування |
|---|---|
| `gpt-5.6-sol` | «strongest capability for complex coding… ambiguous, difficult, or high-value tasks» |
| `gpt-5.6-terra` | «balanced… everyday work… competitive with GPT-5.5 at a lower cost» |
| `gpt-5.6-luna` | «fast and affordable… lowest cost in the family» |
| `gpt-5.3-codex-spark` | text-only research preview, near-instant, ChatGPT Pro |
| legacy | gpt-5.5, gpt-5.4, gpt-5.4-mini (retire 2026-08-31) |

`model_reasoning_effort`: `minimal | low | medium | high | xhigh` (у config-reference);
сторінка models додатково згадує `max` та `ultra` (ultra — «subagent-based parallelization»).
Є також `plan_mode_reasoning_effort` — окремий effort для plan-режиму, що напрочуд точно
лягає на наш `model_plan:`.

Мапінг ролей майже дослівний:
`opus → sol`, `sonnet → terra`, `haiku → luna`, `effort: high/xhigh → model_reasoning_effort`.

⚠️ **Цін у документації немає** — лише «ChatGPT Credits» і доступ через API.
Отже прайс-таблиця в кроці 3d-1 оркестратора, `cost_usd` у телеметрії та
`caps.max_total_cost_usd` у рецептах потребують перебудови на кредити/токени,
а не на $/MTok. Токени рахувати можна (див. п.7).

---

## 6. Головний архітектурний ризик: детермінізм диспатчу

Наш оркестратор гарантує: «фаза N → рівно цей агент → рівно цей тір», плюс
`MUST PRINT VERBATIM` як контракт із користувачем, плюс run-marker, який хук звіряє з ростером.

Документація Codex описує спавн **природною мовою**, а вибір моделі — як
«request a specific model or reasoning effort in your prompt». Сигнатури тулів
(`spawn_agent` тощо) в офіційній документації немає — я бачив їх лише в коді
`codex-rs` на `main`, і це не публічний контракт.

Три способи повернути детермінізм, за зростанням надійності:

1. **`[agents.<name>]` + `config_file`** — зафіксувати модель/effort/sandbox у файлі ролі,
   а не в промпті. Тоді навіть «розмитий» спавн отримує правильний тір. Це закриває
   більшість ризику і робить наш хук майже непотрібним.
2. **`PreToolUse` + `updatedInput`** — той самий трюк, що зараз: перехопити спавн і
   переписати модель/роль. Працює, якщо назва тула спавну стабільна.
3. **Codex SDK** (TypeScript / Python) — переписати оркестратор як **справжній код**,
   а не як markdown-специфікацію, яку модель має сумлінно виконати. `codex.startThread()`,
   `thread.run(prompt, model=…, sandbox=…)`, `resumeThread(threadId)`.
   Тоді 8-крокова процедура, skip-rules, резолвер рецептів, кост-кепи і телеметрія стають
   звичайним кодом із тестами, а LLM викликається лише на фазах.

Варіант 3 — це не «порт», а покращення: половина `pipeline-orchestrator/SKILL.md` існує
саме тому, що в Claude Code немає способу виконати детермінований алгоритм інакше, ніж
попросити модель його виконати (звідси і всі `🚨 MUST PRINT VERBATIM`).

---

## 7. Автоматизація і телеметрія — ✅ краще, ніж зараз

`codex exec` (non-interactive):
- `--json` → **JSONL-потік усіх подій**, зокрема `turn.completed` з `usage`:
  `input_tokens`, `cached_input_tokens`, `output_tokens` — рівно ті три поля, які
  наш крок 3d-1 зараз змушений оцінювати як «chars / 4», коли envelope їх не дає;
- `--output-schema <path>` → **валідація фінальної відповіді за JSON Schema**. Це прямо
  замінює наш крок 3e «валідація виходу фази» (BA має містити acceptance criteria,
  QA — pass/fail counts тощо) — з проханням у промпті на рантайм-контракт;
- `-o/--output-last-message <path>`, `--ephemeral`, `--ignore-user-config`,
  `--ignore-rules`, `--skip-git-repo-check`, `--sandbox …`, `--profile …`;
- `codex exec resume <session-id>` / `--last`.

**Наслідок:** `/sdlc:batch` без `isolation: "worktree"` не безнадійний — він стає
скриптом: `git worktree add` + `codex exec --json` на процес + агрегація JSONL.
Це навіть прозоріше, ніж поточна залежність від параметра тула.

---

## 8. Конфігурація — ✅ шарування багатше за наше

Порядок (від нижчого до вищого): `~/.codex/config.toml` → профіль
`~/.codex/<name>.config.toml` (`--profile`) → проєктні `.codex/config.toml` (усі, від кореня
до cwd; ближчий перемагає) → CLI-прапорці.

`CODEX_HOME` (default `~/.codex`), `CODEX_SQLITE_HOME`, `CODEX_API_KEY`, `CODEX_ACCESS_TOKEN`,
`RUST_LOG` та ін. Змінної на корінь плагіна — немає.

⚠️ Проєктні конфіги вантажаться **лише для довірених проєктів**. Частину ключів
(`model_provider`, `profile`, авторизація) не можна перевизначити на рівні проєкту.

Наш `.claude/sdlc.local.yaml` можна лишити як є (це наш власний файл, який читає наш
оркестратор), або частково перекласти на `.codex/config.toml`.

`AGENTS.md` замість `CLAUDE.md`: конкатенація від кореня git до cwd, ближчий файл
перекриває дальший, ліміт `project_doc_max_bytes` = 32 KiB, є `AGENTS.override.md`.
Інклудів інших файлів немає.

---

## 9. Чого немає взагалі

| Відсутнє | Наслідок для порту |
|---|---|
| **Користувацькі slash-команди** | `/sdlc:start`, `/sdlc:batch`, `/sdlc:doctor` не мають прямого аналога. Усі 5 команд → skills, які викликаються через `$` / `/skills`. Аргументи (`$ARGUMENTS`) — просто текст промпту. |
| `isolation: "worktree"` у тула | batch → скрипт на `git worktree` + `codex exec` |
| Змінна на корінь плагіна | хук не знайде себе відносно плагіна; шлях доведеться зашивати або резолвити через `CODEX_HOME` |
| Задокументований шлях кешу плагінів | авто-дискавері `stack.md` треба перевести на `.agents/skills` |
| `agents/` у маніфесті плагіна | ролі субагентів, схоже, ставляться окремо в `~/.codex/agents/` — плагін їх не приносить (не задокументовано) |
| Ціни в документації | кост-модель переписати на кредити/токени |
| Namespacing `plugin:skill` | ризик колізій імен skills |

---

## 10. Оновлений вердикт

**Реально.** Причому реалістичніше, ніж я оцінював до перевірки документації:
субагенти, хуки з мутацією входу, skills, per-agent модель+effort+sandbox і
структурована телеметрія — усе є офіційно, не за флагами.

Перерозподіл зусиль порівняно з першою оцінкою:

- **Стало дешевше:** хук моделі (контракт ідентичний), тірінг моделей (sol/terra/luna —
  пряма відповідність), валідація виходу фаз (`--output-schema` замість промпту),
  телеметрія токенів (`--json` дає точні числа), ізоляція контексту фаз (гарантія хоста).
- **Стало дорожче:** дискавері stack-профілів (немає шляху плагінів → переїзд на
  `.agents/skills`), точки входу (немає slash-команд → усе через skills),
  детермінізм диспатчу (немає публічного контракту тулів спавну → тримати тір
  у файлі ролі, а не в промпті).
- **Не змінилось:** batch/worktree — писати скриптом; кост-модель — перебудувати.

**Рекомендація.** Робити порт не «файл-у-файл», а через **Codex SDK**: 8-кроковий
алгоритм, резолвер рецептів, skip-rules, кост-кепи і телеметрія стають кодом із тестами,
а markdown лишається там, де він і має бути — у промптах фаз, stack-профілях і skills.
Тоді зникає цілий клас крихкості, який у claude-sdlc доводиться утримувати
капслоком «MUST PRINT VERBATIM».
