# Інвентар порту — що саме мігрує

> Згенеровано `codex-port/scripts/` з реального дерева репозиторію.
> Це контрольний список: кожен рядок має отримати відмітку у `PLAN.md`.

## Зведення

| Артефакт | Кількість | Куди в codex-sdlc |
|---|---:|---|
| Локальні плагіни | 24 | розчиняються у пласку структуру |
| Зовнішні залежності (marketplace) | 3 | `runtime-dependencies.json` |
| Агенти (`.md`) | 29 | `agents/*.toml` (+ `_plan` варіанти) |
| Ролі після конвертації | 48 | `agents/` |
| Skills | 64 | `skills/<name>/SKILL.md` |
| Stack-профілі | 19 | `stacks/<stack>.md` |
| hooks.json | 17 | 1 форматер-диспетчер + 1 enforce-хук |
| security-patterns.yaml | 21 | `security-patterns/<stack>.yaml` |
| runtime-dependencies.json | 21 | зливаються в один |
| Workflow-рецепти | 5 | `workflows/*.yaml` (без змін) |
| JSON-схеми | 3 | `schemas/*.json` (без змін) |

## Агенти → ролі Codex

`model_plan` присутній → генерується друга роль `<name>_plan`.

| Джерело | Роль Codex | model | effort | sandbox | план-роль |
|---|---|---|---|---|---|
| `plugins/angular-plugin/agents/angular-architect.md` | `angular_architect` | gpt-5.6-terra | medium | workspace-write | `angular_architect_plan` (gpt-5.6-sol) |
| `plugins/aspnet-core-plugin/agents/aspnet-core-architect.md` | `aspnet_core_architect` | gpt-5.6-terra | medium | workspace-write | `aspnet_core_architect_plan` (gpt-5.6-sol) |
| `plugins/aspnet-core-plugin/agents/efcore-specialist.md` | `efcore_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/django-plugin/agents/django-architect.md` | `django_architect` | gpt-5.6-terra | medium | workspace-write | `django_architect_plan` (gpt-5.6-sol) |
| `plugins/django-plugin/agents/django-migrations-specialist.md` | `django_migrations_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/fastapi-plugin/agents/alembic-specialist.md` | `alembic_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/fastapi-plugin/agents/fastapi-architect.md` | `fastapi_architect` | gpt-5.6-terra | medium | workspace-write | `fastapi_architect_plan` (gpt-5.6-sol) |
| `plugins/flask-plugin/agents/flask-architect.md` | `flask_architect` | gpt-5.6-terra | medium | workspace-write | `flask_architect_plan` (gpt-5.6-sol) |
| `plugins/flask-plugin/agents/flask-migrate-specialist.md` | `flask_migrate_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/inertia-react-plugin/agents/inertia-react-architect.md` | `inertia_react_architect` | gpt-5.6-terra | medium | workspace-write | `inertia_react_architect_plan` (gpt-5.6-sol) |
| `plugins/inertia-vue-plugin/agents/inertia-vue-architect.md` | `inertia_vue_architect` | gpt-5.6-terra | medium | workspace-write | `inertia_vue_architect_plan` (gpt-5.6-sol) |
| `plugins/java-plugin/agents/java-architect.md` | `java_architect` | gpt-5.6-terra | medium | workspace-write | `java_architect_plan` (gpt-5.6-sol) |
| `plugins/laravel-plugin/agents/artisan-specialist.md` | `artisan_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/laravel-plugin/agents/laravel-architect.md` | `laravel_architect` | gpt-5.6-terra | medium | workspace-write | `laravel_architect_plan` (gpt-5.6-sol) |
| `plugins/nestjs-plugin/agents/nest-architect.md` | `nest_architect` | gpt-5.6-terra | medium | workspace-write | `nest_architect_plan` (gpt-5.6-sol) |
| `plugins/nextjs-plugin/agents/nextjs-architect.md` | `nextjs_architect` | gpt-5.6-terra | medium | workspace-write | `nextjs_architect_plan` (gpt-5.6-sol) |
| `plugins/nodejs-plugin/agents/node-architect.md` | `node_architect` | gpt-5.6-terra | medium | workspace-write | `node_architect_plan` (gpt-5.6-sol) |
| `plugins/python-plugin/agents/python-architect.md` | `python_architect` | gpt-5.6-terra | medium | workspace-write | `python_architect_plan` (gpt-5.6-sol) |
| `plugins/react-native-plugin/agents/rn-architect.md` | `rn_architect` | gpt-5.6-terra | medium | workspace-write | `rn_architect_plan` (gpt-5.6-sol) |
| `plugins/react-plugin/agents/react-architect.md` | `react_architect` | gpt-5.6-terra | medium | workspace-write | `react_architect_plan` (gpt-5.6-sol) |
| `plugins/sdlc/agents/business-analyst.md` | `business_analyst` | gpt-5.6-sol | high | workspace-write | — |
| `plugins/sdlc/agents/developer.md` | `developer` | gpt-5.6-terra | medium | workspace-write | `developer_plan` (gpt-5.6-sol) |
| `plugins/sdlc/agents/document-writer.md` | `document_writer` | gpt-5.6-luna | low | workspace-write | — |
| `plugins/sdlc/agents/qa-engineer.md` | `qa_engineer` | gpt-5.6-terra | medium | workspace-write | — |
| `plugins/sdlc/agents/security-analyst.md` | `security_analyst` | gpt-5.6-sol | xhigh | workspace-write | — |
| `plugins/spring-boot-plugin/agents/spring-boot-architect.md` | `spring_boot_architect` | gpt-5.6-terra | medium | workspace-write | `spring_boot_architect_plan` (gpt-5.6-sol) |
| `plugins/symfony-plugin/agents/doctrine-specialist.md` | `doctrine_specialist` | gpt-5.6-terra | low | workspace-write | — |
| `plugins/symfony-plugin/agents/symfony-architect.md` | `symfony_architect` | gpt-5.6-terra | medium | workspace-write | `symfony_architect_plan` (gpt-5.6-sol) |
| `plugins/vue-plugin/agents/vue-architect.md` | `vue_architect` | gpt-5.6-terra | medium | workspace-write | `vue_architect_plan` (gpt-5.6-sol) |

## Stack-профілі

| Плагін | stack | priority | aspects | → файл |
|---|---|---:|---|---|
| angular-plugin | `angular` | 200 | [frontend] | `stacks/angular.md` |
| aspnet-core-plugin | `aspnet-core` | 100 | [backend, database] | `stacks/aspnet-core.md` |
| django-plugin | `django` | 150 | [backend, database] | `stacks/django.md` |
| fastapi-plugin | `fastapi` | 150 | [backend, database] | `stacks/fastapi.md` |
| flask-plugin | `flask` | 150 | [backend, database] | `stacks/flask.md` |
| inertia-react-plugin | `inertia-react` | 175 | [frontend] | `stacks/inertia-react.md` |
| inertia-vue-plugin | `inertia-vue` | 175 | [frontend] | `stacks/inertia-vue.md` |
| java-plugin | `java` | 100 | [backend] | `stacks/java.md` |
| laravel-plugin | `laravel` | 100 | [backend, database] | `stacks/laravel.md` |
| nestjs-plugin | `nestjs` | 200 | [backend, database] | `stacks/nestjs.md` |
| nextjs-plugin | `nextjs` | 250 | [backend, frontend] | `stacks/nextjs.md` |
| nodejs-plugin | `nodejs` | 100 | [backend] | `stacks/nodejs.md` |
| python-plugin | `python` | 100 | [backend] | `stacks/python.md` |
| react-native-plugin | `react-native` | 300 | [frontend] | `stacks/react-native.md` |
| react-plugin | `react` | 150 | [frontend] | `stacks/react.md` |
| sdlc | `vanilla` | 0 | — | `stacks/vanilla.md` |
| spring-boot-plugin | `spring-boot` | 150 | [backend] | `stacks/spring-boot.md` |
| symfony-plugin | `symfony` | 100 | [backend, database] | `stacks/symfony.md` |
| vue-plugin | `vue` | 150 | [frontend] | `stacks/vue.md` |

## Skills (усі мігрують дослівно, змінюється лише корінь)

| Плагін | Skills |
|---|---|
| angular-plugin | `angular-conventions`, `angular-forms`, `angular-routing`, `angular-state-and-rx`, `angular-testing` |
| aspnet-core-plugin | `aspnet-conventions`, `efcore-patterns` |
| csharp-foundation | `csharp-conventions`, `dotnet-testing`, `dotnet-tooling` |
| django-plugin | `django-conventions`, `django-orm-patterns` |
| fastapi-plugin | `fastapi-conventions`, `sqlalchemy-patterns` |
| flask-plugin | `flask-conventions`, `sqlalchemy-patterns` |
| java-foundation | `build-tooling`, `java-conventions`, `jvm-testing` |
| js-foundation | `npm-patterns`, `typescript-patterns` |
| laravel-plugin | `eloquent-patterns`, `laravel-conventions` |
| nestjs-plugin | `decorator-patterns`, `nest-advanced`, `nest-conventions`, `nest-data-layer`, `nest-testing` |
| nextjs-plugin | `nextjs-conventions`, `nextjs-data-fetching`, `nextjs-routing`, `nextjs-testing`, `server-component-patterns` |
| nodejs-plugin | `node-conventions` |
| php-foundation | `composer-tooling`, `php-conventions`, `php-testing` |
| python-foundation | `pytest-testing`, `python-conventions`, `python-tooling`, `sqlalchemy-patterns` |
| python-plugin | `python-app-conventions` |
| react-native-plugin | `rn-conventions`, `rn-navigation`, `rn-platform-specific`, `rn-state-and-storage`, `rn-testing` |
| react-plugin | `react-conventions`, `react-forms`, `react-routing`, `react-state-management`, `react-testing` |
| sdlc | `architect-conventions`, `batch-pipeline`, `pipeline-orchestrator` |
| spring-boot-plugin | `spring-conventions`, `spring-data-jpa` |
| symfony-plugin | `doctrine-patterns`, `symfony-conventions` |
| vue-plugin | `vue-conventions`, `vue-forms`, `vue-routing`, `vue-state-management`, `vue-testing` |

## Плагіни без stack-профілю (foundation)

Постачають лише skills — у Codex стають просто набором skills без окремої сутності.

- `csharp-foundation` — 3 skill(s)
- `java-foundation` — 3 skill(s)
- `js-foundation` — 2 skill(s)
- `php-foundation` — 3 skill(s)
- `python-foundation` — 4 skill(s)
