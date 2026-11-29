# URL Shortener — учебный DevOps-проект

Небольшой URL-shortener на Flask + PostgreSQL, который используется как песочница для практики DevOps: Docker, Docker Compose, Kubernetes, Helm, kind, GitHub Actions, Prometheus и gunicorn.

Проект специально сделан так, чтобы на нём можно было пройти путь «код → образ → локальный стенд → Kubernetes → CI/CD → мониторинг».

## Стек

- **Приложение:** Python 3.10, Flask, gunicorn, psycopg2
- **БД:** PostgreSQL 16
- **Контейнеры:** Docker, Docker Compose
- **Оркестрация:** Kubernetes (kind), Helm
- **CI/CD:** GitHub Actions (CI на GitHub-hosted runner, CD на self-hosted)
- **Мониторинг:** Prometheus (метрики приложения + ServiceMonitor)

## Архитектура

```mermaid
flowchart LR
    Client[Client] -->|HTTP| Svc[Service url-service]
    Svc --> App1[url-service pod 1]
    Svc --> App2[url-service pod 2]
    App1 --> PG[(PostgreSQL + PVC)]
    App2 --> PG
    Prom[Prometheus] -->|scrape /metrics| Svc
    GH[GitHub Actions] -->|CI: tests, build, lint| Img[Docker image]
    GH -->|CD: kind load + tag commit| Git[(git main)]
    Git -->|sync Helm chart| Argo[ArgoCD]
    Argo -->|apply| K8s[kind cluster devops-lab]
```

Схема БД создаётся самим приложением при первом запросе к `/shorten` или `/<code>` (идемпотентный `CREATE TABLE IF NOT EXISTS` под advisory lock). Это убирает рассинхронизацию между Compose, CI и Helm. Для реального проекта следующим шагом стоит добавить миграции (Alembic).

## Структура репозитория

```text
.
├── .github/workflows/        # CI и CD
│   ├── ci.yml
│   └── cd.yml
├── deploy/
│   ├── helm/                 # Helm-чарт приложения и PostgreSQL
│   │   ├── templates/
│   │   ├── Chart.yaml
│   │   ├── values.yaml
│   │   └── values-gitops.yaml # тег образа, которым управляет CD/ArgoCD
│   ├── gitops/
│   │   ├── argocd/url-shortener-application.yaml
│   │   └── README.md         # как устроен GitOps и как его поднять
│   └── kind/kind-config.yaml # конфиг локального кластера
├── scripts/
│   └── update-gitops-tag.py  # обновляет тег в values-gitops.yaml
├── infra/terraform/          # Terraform: kind, ArgoCD, bootstrap GitOps
│   ├── kind.tf
│   ├── argocd.tf
│   ├── monitoring.tf
│   ├── application.tf
│   └── README.md
├── services/url-service/
│   ├── app.py                # Flask-приложение
│   ├── gunicorn.conf.py      # настройки gunicorn + multiprocess-метрик
│   ├── Dockerfile
│   └── tests/test_app.py
├── docker-compose.yml
├── Makefile
├── requirements.txt
└── .env.example
```

## Быстрый старт (Docker Compose)

Требования: Docker с плагином Compose.

```bash
cp .env.example .env      # опционально: значения по умолчанию и так работают
make up                   # docker compose up -d --build
```

Проверка:

```bash
curl http://localhost:5000/readyz

curl -X POST http://localhost:5000/shorten \
  -H 'Content-Type: application/json' \
  -d '{"url":"https://example.com"}'
# {"code":"Ab12Cd","url":"https://example.com","short_url":"/Ab12Cd"}

curl -i http://localhost:5000/Ab12Cd
# HTTP/1.1 302 FOUND
# Location: https://example.com
```

Полезные команды:

```bash
make logs     # логи приложения
make ps       # статус контейнеров
make smoke    # быстрый smoke-тест
make down     # остановить стек
make clean    # остановить и удалить volume с данными БД
```

## API

| Метод | Путь       | Описание                                      |
|-------|------------|-----------------------------------------------|
| POST  | `/shorten` | Создать короткую ссылку. Тело: `{"url":"..."}` |
| GET   | `/<code>`  | Редирект на исходный URL (302)                |
| GET   | `/health`  | Алиас `/readyz` (для обратной совместимости)  |
| GET   | `/readyz`  | Readiness: процесс жив и БД доступна          |
| GET   | `/livez`   | Liveness: процесс жив, БД не проверяется      |
| GET   | `/metrics` | Метрики Prometheus                            |

Валидация: принимаются только `http://` и `https://` URL длиной до 2048 символов. Ошибки API возвращаются в JSON.

## Локальная разработка без Docker

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# PostgreSQL можно поднять только контейнером
docker compose up -d postgres

cd services/url-service
export DATABASE_HOST=localhost
export DATABASE_PORT=5432
export DATABASE_NAME=urlshortener
export DATABASE_USER=urluser
export DATABASE_PASSWORD=urlpassword

python app.py
# или как в контейнере:
gunicorn --config gunicorn.conf.py app:app
```

## Тесты

Тесты интеграционные: им нужен запущенный PostgreSQL с БД `urlshortener`.

```bash
docker compose up -d postgres
pytest -q
```

Что проверяется: health/ready/live, метрики, создание ссылки, редирект, отсутствие URL, невалидный URL, битый JSON, неизвестный код.

## Kubernetes (kind + Helm)

Требования: `docker`, `kind`, `kubectl`, `helm`.

```bash
make kind-up      # создать кластер devops-lab
make deploy       # собрать образ, загрузить в kind, установить Helm-релиз
make port-forward # пробросить сервис на localhost:5000
```

Что делает `make deploy`:

1. `docker build -t url-service:local ...`
2. `kind load docker-image url-service:local --name devops-lab`
3. `helm upgrade --install url-shortener ./deploy/helm -n url-shortener --create-namespace --atomic --wait`

Проверка:

```bash
kubectl get pods -n url-shortener
kubectl get svc -n url-shortener
curl http://localhost:5000/readyz
```

Удаление:

```bash
make undeploy
make kind-down
```

Особенности чарта:

- `url-service` — 2 реплики, rolling update с `maxUnavailable: 0`.
- Отдельные `startupProbe`, `readinessProbe` (`/readyz`) и `livenessProbe` (`/livez`).
- Контейнер работает non-root, с `readOnlyRootFilesystem` и `emptyDir` для `/tmp`.
- PostgreSQL использует `strategy: Recreate`, потому что PVC имеет `ReadWriteOnce`.
- `ServiceMonitor` создаётся только если в кластере есть CRD `monitoring.coreos.com/v1` (иначе Helm не упадёт).

## Мониторинг (опционально)

```bash
make monitoring
```

Устанавливает `kube-prometheus-stack` в namespace `monitoring` с release name `monitoring`. ServiceMonitor чарта имеет label `release: monitoring`, поэтому Prometheus его подхватит.

Доступ:

```bash
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80
# Grafana: admin / admin
```

Если ServiceMonitor не нужен:

```bash
helm upgrade --install url-shortener ./deploy/helm \
  -n url-shortener \
  --set monitoring.serviceMonitor.enabled=false
```

## CI/CD

### CI (`.github/workflows/ci.yml`)

Запускается на push/PR в `main`:

- тесты с PostgreSQL-сервисом;
- сборка Docker-образа;
- `helm lint` и `helm template`;
- рендер чарта с `values-gitops.yaml`, проверка скрипта обновления тега и
  манифеста ArgoCD `Application`.

### CD (`.github/workflows/cd.yml`)

Запускается на push в `main` (кроме коммитов, меняющих только
`deploy/helm/values-gitops.yaml`) и использует **self-hosted runner**.

Требования к runner:

- установлены `docker`, `kind`, `kubectl`, `helm`, `python3`, `curl`;
- существует kind-кластер `devops-lab` (создаётся через `make kind-up`);
- установлен ArgoCD (`make gitops-install`) и зарегистрирован Application
  (`make gitops-apply`).

Шаги:

1. сборка образа с тегом `github.sha`;
2. загрузка образа в kind;
3. обновление тега в `deploy/helm/values-gitops.yaml`;
4. коммит и push с `[skip ci]`;
5. ожидание, пока ArgoCD синхронизирует новый ревизию;
6. `kubectl rollout status` и проверка фактического тега образа;
7. smoke-тест: `/livez`, `/readyz`, создание короткой ссылки и проверка 302.

Кластер напрямую из CI не обновляется: CI только фиксирует желаемое
состояние в git, а применяет его ArgoCD.

## GitOps (ArgoCD)

ArgoCD читает Helm-чарт `deploy/helm` из ветки `main` и синхронизирует
namespace `url-shortener`. Тег образа хранится в
`deploy/helm/values-gitops.yaml` — это единственное место, которое меняет CD.

```bash
make gitops-bootstrap      # установить ArgoCD и зарегистрировать Application
make gitops-status         # статус синхронизации
make argocd-port-forward   # UI на https://localhost:8080
make gitops-password       # начальный пароль admin
```

Ожидаемый статус:

```text
NAME            SYNC STATUS   HEALTH STATUS
url-shortener   Synced        Healthy
```

Ручное обновление тега:

```bash
make gitops-tag TAG=<tag>
git commit -am "deploy: url-service <tag>" && git push
```

PVC PostgreSQL помечен `helm.sh/resource-policy: keep` и
`argocd.argoproj.io/sync-options: Prune=false`, поэтому данные не удаляются
при `helm uninstall` или prune в ArgoCD.

Подробности, включая миграцию с Helm на ArgoCD: `deploy/gitops/README.md`.

## Terraform (инфраструктура и bootstrap)

Terraform отвечает за слой **до** GitOps: kind-кластер, namespace и установку
ArgoCD, опционально `kube-prometheus-stack`, и регистрацию ArgoCD
`Application`. Ресурсы приложения Terraform не применяет — ими управляет
ArgoCD, иначе появляются два источника истины.

```bash
make tf-init       # terraform init
make tf-plan       # план
make tf-apply      # применить
make tf-fmt        # форматирование
make tf-validate   # init + validate
```

Текущий кластер уже существует, а kind-провайдер не умеет import, поэтому по
умолчанию Terraform управляет только `Application`:

| Переменная | По умолчанию | Что делает |
|------------|--------------|------------|
| `manage_kind_cluster` | `false` | создаёт kind-кластер |
| `manage_argocd` | `false` | ставит ArgoCD Helm-чартом |
| `manage_monitoring` | `false` | ставит `kube-prometheus-stack` |
| `manage_argocd_application` | `true` | применяет `Application` из `deploy/gitops` |

Для чистой машины:

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# manage_kind_cluster = true, manage_argocd = true, manage_monitoring = true
terraform init && terraform apply
```

Подробности: `infra/terraform/README.md`.

## Конфигурация

### Переменные приложения

| Переменная                 | По умолчанию | Описание                                  |
|----------------------------|--------------|-------------------------------------------|
| `DATABASE_HOST`            | `localhost`  | Хост PostgreSQL                           |
| `DATABASE_PORT`            | `5432`       | Порт PostgreSQL                           |
| `DATABASE_NAME`            | `urlshortener` | Имя БД                                  |
| `DATABASE_USER`            | `urluser`    | Пользователь БД                           |
| `DATABASE_PASSWORD`        | `urlpassword`| Пароль БД                                 |
| `DATABASE_CONNECT_TIMEOUT` | `3`          | Таймаут подключения к БД, секунды         |
| `GUNICORN_WORKERS`         | `2`          | Количество worker-процессов gunicorn      |
| `GUNICORN_THREADS`         | `4`          | Количество потоков на worker              |
| `PROMETHEUS_MULTIPROC_DIR` | `/tmp/prometheus` | Каталог для multiprocess-метрик      |

### Helm values (`deploy/helm/values.yaml`)

| Ключ | Описание |
|------|----------|
| `urlService.replicaCount` | Количество реплик приложения |
| `urlService.image.*` | Образ, тег, `pullPolicy` |
| `urlService.service.*` | Тип сервиса, порт, targetPort |
| `urlService.resources` | Requests/limits приложения |
| `postgres.image.*` | Образ PostgreSQL |
| `postgres.service.port` | Порт PostgreSQL |
| `postgres.storage.size` | Размер PVC |
| `postgres.resources` | Requests/limits PostgreSQL |
| `postgres.database.*` | Имя БД, пользователь, пароль |
| `monitoring.serviceMonitor.*` | Включение, интервал, labels ServiceMonitor |

## Troubleshooting

**`ImagePullBackOff` в kind.**
Образ должен быть загружен в кластер: `make deploy` делает `kind load`. В values стоит `pullPolicy: Never`.

**ServiceMonitor не создаётся.**
В кластере нет CRD Prometheus Operator. Установите `make monitoring` или отключите ServiceMonitor.

**PostgreSQL не стартует после обновления.**
PVC имеет `ReadWriteOnce`, поэтому в Deployment стоит `strategy: Recreate`. Если меняли стратегию — верните `Recreate`.

**Смена пароля в `values.yaml` не меняет пароль БД.**
Официальный образ PostgreSQL применяет `POSTGRES_PASSWORD` только при первой инициализации. Для смены пароля нужно менять его внутри БД или пересоздавать PVC (с потерей данных).

**`relation "urls" does not exist`.**
Схема создаётся приложением при первом запросе. Проверьте логи pod'а и доступность БД (`/readyz`).

**Метрики «прыгают» между запросами.**
При нескольких worker'ах gunicorn нужен `PROMETHEUS_MULTIPROC_DIR` и `MultiProcessCollector` — это уже настроено. Не убирайте переменную окружения.

**`make: *** missing separator`.**
В Makefile отступы должны быть табами, не пробелами.

## Ограничения демо

- Пароли БД лежат в `values.yaml` и `docker-compose.yml` — только для обучения. В реальном проекте: Sealed Secrets / SOPS / External Secrets.
- Нет аутентификации и rate limiting.
- Нет миграций БД (схема создаётся приложением).
- PostgreSQL в Deployment с одним PVC — не HA-решение.
- CD использует self-hosted runner и локальный kind, а не registry.

## Что дальше (roadmap)

- [x] Dockerfile + Docker Compose
- [x] Helm-чарт (app + PostgreSQL)
- [x] CI: тесты, сборка, helm lint/template
- [x] CD: kind + Helm + smoke-тест
- [x] Метрики Prometheus + ServiceMonitor (с проверкой CRD)
- [x] Раздельные liveness/readiness-пробы
- [x] Non-root контейнер и read-only root filesystem
- [x] gunicorn + multiprocess-метрики
- [x] Единая схема БД (создаётся приложением)
- [x] Валидация URL и retry на коллизии кодов
- [x] Makefile, kind-конфиг и README
- [x] GitOps: ArgoCD синхронизирует Helm-чарт из git
- [x] Terraform: kind, ArgoCD и bootstrap GitOps
- [ ] Публикация образа в GHCR и `imagePullSecrets`
- [ ] Линтер (ruff) и coverage в CI
- [ ] Разделить prod/dev зависимости
- [ ] Trivy-сканирование образа и `kubeconform`
- [ ] Ingress + TLS (ingress-nginx / cert-manager)
- [ ] NetworkPolicy, PodDisruptionBudget, HPA
- [ ] Grafana-дашборд и алерты (5xx rate, latency p95, DB errors)
- [ ] Логи (Loki) и трассировка (OpenTelemetry)
- [ ] Секреты через Sealed Secrets / SOPS / External Secrets
- [ ] Бэкапы PostgreSQL (CronJob + `pg_dump`)
- [ ] Миграции БД (Alembic)
- [ ] Remote state для Terraform и отдельные окружения
