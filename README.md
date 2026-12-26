# pulse — DevOps-практика от Docker до Terraform

Учебный проект, в котором вокруг небольшого Go-сервиса **pulse** собран полный эксплуатационный
контур: контейнеризация, compose-стек с мониторингом, CI/CD с публикацией образа, Kubernetes и
Helm, Ansible-конфигурация хоста, эксплуатационные скрипты и Terraform-стенд.

Всё проверено локально вживую: стек поднимается и отвечает на `/readyz`, Alarm'ы доходят до
webhook, чарт рендерится и ставится, плейбук идемпотентен, `terraform plan` после `apply` даёт
`No changes`.

**Стек:** Go · Docker · Docker Compose · GitHub Actions · Kubernetes (kustomize) · Helm ·
Ansible · Prometheus/Alertmanager/Grafana · Terraform

## Что внутри

```text
.
├── main.go, main_test.go          # сервис pulse: HTTP API, /healthz, /readyz, /metrics
├── Dockerfile, .dockerignore      # multi-stage сборка, non-root (10050), HEALTHCHECK
├── docker-compose.yml             # app + postgres + redis + prometheus + alertmanager + grafana
├── .github/workflows/ci.yml       # lint → test → build & push образа
├── k8s/base/                      # kustomize: namespace, configmap, secret.example, deployment,
│                                  # service, ingress, hpa, probes, securityContext
├── helm/pulse/                    # Helm-чарт: deployment/service/ingress/configmap/secret/hpa
├── ansible/                       # roles: common, docker, nginx, app; group_vars + Vault
├── monitoring/                    # prometheus.yml, alert_rules.yml (3 алерта), alertmanager.yml,
│                                  # grafana provisioning + dashboard
├── scripts/                       # healthcheck.sh, pg_backup.sh, log_report.sh
└── terraform/                     # envs/dev + modules/pulse_stack: сеть, тома, контейнеры
```

## Архитектура

```text
                         ┌─────────────────────────────┐
  client ──▶ nginx / ingress ──▶ pulse :8080 ──┬──▶ postgres :5432  (readyz)
                                               └──▶ redis :6379     (readyz)
                                                   │
                    ┌──────────────────────────────┼───────────────┐
                    ▼                              ▼               ▼
              Prometheus :9090 ──▶ Alertmanager :9093       Grafana :3000
              (scrape /metrics,   (webhook-приёмник)         (dashboard +
               alert_rules)                                 provisioning)
```

- **pulse** — единственное приложение, остальное — обвязка вокруг него.
- В **compose** всё запускается на одном хосте в сети `app_network`.
- В **Kubernetes** pulse живёт в `namespace pulse`, наружу — через Service/Ingress, HPA по CPU.
- В **Ansible** тот же стек ставится на хост: common (базовые пакеты/UFW) → docker → nginx
  (reverse proxy на `127.0.0.1:8080`) → app (контейнер `pulse`, конфиг из Vault).
- В **Terraform** (`envs/dev`) модуль `pulse_stack` поднимает отдельный стенд
  `tf-pulse-dev-*`: сеть, тома `postgres`/`redis`, три контейнера с healthcheck, публикацией
  только на `127.0.0.1:8080` и `outputs` (`app_url`, имена контейнеров/томов/сети).

## Быстрый старт

### Compose: приложение + мониторинг

```bash
cp .env.example .env      # обязательно сменить пароли
docker compose up -d --build
docker compose ps         # все сервисы healthy / running
curl -s localhost:8080/healthz   # ok
curl -s localhost:8080/readyz    # {"checks":{"db":"ok","redis":"ok"},"status":"ready"}
```

| Что | URL |
| --- | --- |
| pulse | <http://localhost:8080> |
| Prometheus | <http://localhost:9090> |
| Alertmanager | <http://localhost:9093> |
| Grafana (admin / пароль из `GF_SECURITY_ADMIN_PASSWORD`) | <http://localhost:3000> |

Дашборд и datasource в Grafana создаются автоматически из `monitoring/grafana/provisioning`.
Prometheus подхватывает `monitoring/prometheus/alert_rules.yml` (down target, высокий процент
ошибок, всплеск RPS) и шлёт алерты в Alertmanager.

### Kubernetes: kustomize и Helm

```bash
# base: перед применением заменить change_me в secret.example.yaml (файл включён в kustomization)
kubectl apply -k k8s/base

# или Helm-чарт
helm upgrade --install pulse ./helm/pulse -n pulse --create-namespace \
  --set image.tag=sha-0f8e6cc \
  --set secret.data.POSTGRES_PASSWORD='...'
```

В чарте есть `values.yaml` с рабочими значениями по умолчанию, `secret.create` /
`secret.existingSecret`, startup/liveness/readiness-пробы, `securityContext`
(`runAsNonRoot`, `readOnlyRootFilesystem`, `drop: [ALL]`), HPA, Ingress и `NOTES.txt`.

### Terraform: отдельный учебный стенд

```bash
cd terraform/envs/dev
cp terraform.tfvars.example terraform.tfvars   # при необходимости поправить
export TF_VAR_db_password='...'                # пароль не хранится в репозитории
terraform init
terraform plan
terraform apply
terraform output
terraform destroy                              # убрать стенд за собой
```

- Провайдер `kreuzwerker/docker`, версия зафиксирована в `.terraform.lock.hcl`.
- Модуль `pulse_stack` создаёт сеть, тома (`for_each`) и контейнеры; `app` публикуется только на
  `127.0.0.1:8080` и имеет `healthcheck` с `start_period = "5s"`.
- Секреты приходят через `TF_VAR_db_password`, `sensitive = true`; `terraform.tfstate*`,
  `terraform.tfvars`, `.terraform/` и `.env` — в `.gitignore`.
- Дрейф ловится штатно: удалили контейнер руками → `plan` показывает `1 to add` (с
  `-detailed-exitcode` код 2) → `apply` возвращает его.

### Ansible: настройка хоста

```bash
cd ansible
ansible-playbook site.yml --ask-vault-pass     # или пароль в ~/.vault_pass (см. ansible.cfg)
```

Роли идемпотентны (`common` → `docker` → `nginx` → `app`), секреты в `group_vars/vault.yml`
зашифрованы `ansible-vault`, UFW открывает только нужные порты. В `inventory.ini` по умолчанию
локальный хост (WSL); для реальной VM достаточно поменять `ansible_host`/`ansible_user`/ключ.

### Скрипты эксплуатации

```bash
scripts/healthcheck.sh http://127.0.0.1:8080/healthz 5 2   # ретраи и таймаут
BACKUP_DIR=/var/backups/postgresql scripts/pg_backup.sh pulse 7   # дамп PostgreSQL + retention
scripts/log_report.sh /var/log/nginx/access.log             # сводка по access.log
```

## Сервис pulse

Go, только стандартная библиотека, без внешних зависимостей.

| Метод | Путь | Назначение |
| --- | --- | --- |
| GET | `/healthz` | liveness-проба, всегда `200 ok` |
| GET | `/readyz` | readiness: TCP-проверка `DB_ADDR` и `REDIS_ADDR` (если заданы) |
| GET | `/metrics` | Prometheus: `pulse_http_requests_total`, `pulse_uptime_seconds`, `pulse_build_info` |
| GET | `/api/echo?msg=...` | JSON-эхо с временем сервера |
| GET | `/api/items` | список элементов в памяти |
| POST | `/api/items` | создать элемент: `{"name":"alpha"}` |

| Переменная | По умолчанию | Описание |
| --- | --- | --- |
| `PORT` | `8080` | порт HTTP |
| `DB_ADDR` | — | адрес PostgreSQL, например `postgres:5432` |
| `REDIS_ADDR` | — | адрес Redis, например `redis:6379` |

Версия сборки прокидывается через `-ldflags "-X main.version=..."` и видна в
`pulse_build_info`.

## CI/CD

`.github/workflows/ci.yml` запускается на push в `main`, на теги `v*` и на pull request:

1. **lint** — `gofmt -l` (падает, если есть неотформатированные файлы) и `golangci-lint`.
2. **test** — `go test -race -coverprofile=...`, сводка покрытия, артефакт `coverage`.
3. **build** — сборка образа с кэшем в GitHub Actions Cache и пуш в Docker Hub
   (`sbtdev/devops_study`): тег `sha-<короткий хеш>` всегда, `vX.Y.Z` для git-тегов и `latest`
   только для тегов `v*`. На pull request образ собирается, но не пушится.

## Что демонстрирует проект

- **Docker:** multi-stage сборка, статический бинарник, non-root пользователь, `HEALTHCHECK`,
  `.dockerignore`.
- **Compose:** healthcheck-зависимости (`depends_on` + `condition: service_healthy`), именованные
  тома, изолированная сеть, конфигурация через `.env` с обязательными переменными.
- **CI/CD:** разделение lint/test/build, кэширование слоёв, тегирование по semver/sha,
  безопасная работа с секретами (логин только вне PR).
- **Kubernetes / Helm:** пробы, ресурсы, `securityContext`, HPA, Ingress, параметризация чарта,
  разделение Secret/ConfigMap и пример `existingSecret`.
- **Ansible:** роли с разделением ответственности, handlers, шаблоны, Vault, UFW,
  идемпотентный прогон.
- **Мониторинг:** scrape-конфиг, правила алертов, маршрутизация в Alertmanager, провижининг
  Grafana и готовый дашборд.
- **Terraform:** модуль + окружение, `for_each`, `outputs`, `sensitive`, lock-файл, работа с
  state и дрейфом, аккуратный `destroy`.
- **Эксплуатация:** healthcheck с ретраями, резервное копирование PostgreSQL, разбор логов.

## Безопасность

- В репозитории нет `.env`, `terraform.tfstate*`, `terraform.tfvars`, паролей и приватных
  ключей — только `.example`-файлы; секреты Ansible зашифрованы Vault.
- Значения по умолчанию (`change_me`, `chme` в `.env.example`) — заглушки, их нужно заменять.
- Пароль БД для Terraform передаётся через `TF_VAR_db_password` и в state попадает в открытом
  виде, поэтому state обязателен к исключению из git (см. `.gitignore`) и в реальной команде
  хранится в remote backend с блокировкой.
