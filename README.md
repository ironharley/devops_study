# pulse — учебный сервис для DevOps-практики

Маленький HTTP-сервис на Go без внешних зависимостей (только стандартная библиотека).
Специально сделан так, чтобы его было легко контейнеризовать и эксплуатировать.

## Эндпоинты

| Метод | Путь | Назначение |
|---|---|---|
| GET | `/healthz` | liveness-проба, всегда `200 ok` |
| GET | `/readyz` | readiness-проба: TCP-проверка `DB_ADDR` и `REDIS_ADDR` (если заданы), иначе `200 ready` |
| GET | `/metrics` | метрики в формате Prometheus (`pulse_http_requests_total`, `pulse_uptime_seconds`, `pulse_build_info`) |
| GET | `/api/echo?msg=...` | JSON-эхо с временем сервера |
| GET | `/api/items` | список элементов в памяти |
| POST | `/api/items` | создать элемент: `{"name":"alpha"}` |

## Переменные окружения

| Переменная | По умолчанию | Описание |
|---|---|---|
| `PORT` | `8080` | порт HTTP |
| `DB_ADDR` | — | адрес PostgreSQL для `/readyz`, например `postgres:5432` |
| `REDIS_ADDR` | — | адрес Redis для `/readyz`, например `redis:6379` |

## Сборка и запуск

```bash
go test ./...
go build -ldflags "-X main.version=1.0.0" -o pulse .
./pulse
curl localhost:8080/healthz
curl localhost:8080/metrics
```

Версия образа/сборки прокидывается через `-ldflags "-X main.version=..."` и видна в метрике `pulse_build_info`.
