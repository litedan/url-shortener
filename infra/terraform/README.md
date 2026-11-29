# Terraform: инфраструктура и bootstrap

Terraform отвечает за слой **до GitOps**: кластер, установку ArgoCD и
регистрацию `Application`. Приложение и его ресурсы Terraform не трогает —
после bootstrap ими управляет ArgoCD.

```text
Terraform                         ArgoCD
─────────                         ──────
kind cluster devops-lab
  └─ namespace argocd
       └─ helm release argocd
            └─ Application ──────▶ Helm chart deploy/helm
                                    ├─ url-service
                                    ├─ postgres + PVC
                                    └─ ServiceMonitor

(опционально)
  └─ helm release monitoring
```

Такое разделение важно: Terraform не должен применять манифесты приложения.
Иначе появляются два источника истины, и ArgoCD будет «откатывать» изменения
Terraform, а Terraform — изменения ArgoCD.

## Что чем управляется

| Ресурс | Инструмент | Управляется сейчас |
|--------|------------|--------------------|
| kind-кластер `devops-lab` | Terraform (опционально) | вручную, `make kind-up` |
| ArgoCD | Terraform (опционально) | вручную, upstream-манифесты |
| `kube-prometheus-stack` | Terraform (опционально) | вручную, `make monitoring` |
| ArgoCD `Application` | Terraform | Terraform / `make gitops-apply` |
| url-service, postgres, PVC, ServiceMonitor | ArgoCD | ArgoCD |

## Файлы

```text
infra/terraform/
├── versions.tf              # версии Terraform и провайдеров
├── providers.tf             # kind, helm, kubernetes, kubectl
├── locals.tf                # kubeconfig и context
├── variables.tf             # cluster_name и переключатели manage_*
├── kind.tf                  # kind_cluster (опционально)
├── argocd.tf                # helm_release argo-cd (опционально)
├── monitoring.tf            # helm_release kube-prometheus-stack (опционально)
├── application.tf           # kubectl_manifest с ArgoCD Application
├── outputs.tf
└── terraform.tfvars.example
```

Провайдеры:

- `tehcyx/kind` — создание kind-кластера;
- `hashicorp/helm` — ArgoCD и monitoring;
- `alekc/kubectl` — `Application` как YAML. Обычный `kubernetes_manifest`
  требует, чтобы CRD `Application` существовал уже на этапе `plan`, поэтому
  для bootstrap-сценария используется `kubectl_manifest`.

## Переключатели

| Переменная | По умолчанию | Зачем |
|------------|--------------|-------|
| `manage_kind_cluster` | `false` | kind-провайдер не умеет import, поэтому существующий кластер он не adopt'ит. На чистой машине — `true`. |
| `manage_argocd` | `false` | ArgoCD уже стоит из upstream-манифестов. Helm-релиз не может adopt'ить чужие ресурсы, поэтому для текущего кластера — `false`. |
| `manage_monitoring` | `false` | `monitoring` уже установлен вручную. |
| `manage_argocd_application` | `true` | Application можно безопасно применять повторно: `kubectl_manifest` делает `apply`. |

## Текущий кластер (уже существует)

По умолчанию Terraform ничего не пересоздаёт: `manage_*` для кластера,
ArgoCD и monitoring выключены, включён только `Application`.

```bash
make tf-init
make tf-plan      # покажет только kubectl_manifest.url_shortener
make tf-apply
```

Если Application уже создан через `make gitops-apply`, первый `apply`
просто добавит его в state (Terraform сделает `apply` поверх существующего
объекта).

## Чистая машина (полный bootstrap)

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# в terraform.tfvars раскомментировать:
#   manage_kind_cluster = true
#   manage_argocd       = true
#   manage_monitoring   = true

terraform init
terraform apply
```

Порядок применения задаётся зависимостями:

1. `kind_cluster` создаёт кластер и пишет kubeconfig;
2. `helm_release.argocd` ставит ArgoCD (`create_namespace = true`);
3. `kubectl_manifest.url_shortener` — только после установки ArgoCD.

Дальше ArgoCD сам синхронизирует `deploy/helm` из git.

### Если провайдеры не видят новый кластер

При создании кластера в том же `apply` контекст `kind-devops-lab` появляется
только после шага 1. У `kubectl` включён `lazy_load`, а helm-провайдер
конфигурируется лениво. Если всё же упало на конфигурации провайдера,
примените кластер отдельно:

```bash
terraform apply -target=kind_cluster.this
terraform apply
```

## Полезные команды

```bash
make tf-fmt        # terraform fmt -recursive
make tf-validate   # init + validate
make tf-plan
make tf-apply
make tf-destroy    # удалит только то, что в state
```

## State

Сейчас используется локальный state (`infra/terraform/terraform.tfstate`),
он в `.gitignore`. Для командной работы нужен remote backend:

- S3 + DynamoDB (lock) для AWS;
- GCS для GCP;
- Terraform Cloud / HCP Terraform.

Для учебного проекта локального state достаточно, но помните: если потерять
`terraform.tfstate`, Terraform перестанет видеть созданные ресурсы.

`.terraform.lock.hcl` закоммичен: он фиксирует версии и хеши провайдеров
для Linux, macOS и Windows. CI-джоба `terraform` пересобирает его командой
`terraform providers lock` и выкладывает артефактом `terraform-lock` — это
удобно, если registry недоступен локально (например, из-за гео-блокировки).

## Что дальше

1. **Remote state** и отдельные workspace'ы для окружений.
2. **Мониторинг в ArgoCD** вместо `helm_release` — тогда Terraform останется
   только на уровне кластера.
3. **Ingress/TLS** через ArgoCD Application, а DNS-записи — через Terraform.
4. **Облачный кластер** (EKS/GKE) — меняется только cluster-слой, GitOps и
   чарт остаются теми же.
