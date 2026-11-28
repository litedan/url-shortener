# GitOps с ArgoCD

Кластер `devops-lab` приводится к состоянию из git с помощью ArgoCD.
ArgoCD читает Helm-чарт `deploy/helm` из ветки `main` и синхронизирует
namespace `url-shortener`.

## Как это работает

```text
git push (main)
   │
   ├─ CI: тесты, сборка, helm lint/template
   │
   └─ CD (self-hosted runner)
         ├─ docker build url-service:<sha>
         ├─ kind load docker-image url-service:<sha>
         ├─ обновляет deploy/helm/values-gitops.yaml
         └─ git commit + push "[skip ci]"
                 │
                 ▼
              ArgoCD видит новый коммит
                 ├─ рендерит Helm-чарт с values.yaml + values-gitops.yaml
                 └─ применяет ресурсы в кластер
```

Ключевая идея: **кластер не обновляется из CI напрямую**. CI только
собирает образ, кладёт его в kind и фиксирует тег в git. Единственный, кто
меняет кластер, — ArgoCD.

## Файлы

| Файл | Назначение |
|------|------------|
| `deploy/helm/values-gitops.yaml` | Единственное место с тегом задеплоенного образа |
| `deploy/gitops/argocd/url-shortener-application.yaml` | Манифест ArgoCD `Application` |
| `scripts/update-gitops-tag.py` | Обновляет тег в `values-gitops.yaml` |

## Bootstrap

Требования: kind-кластер `devops-lab`, `kubectl`.

```bash
make gitops-install   # установить ArgoCD в namespace argocd
make gitops-apply     # зарегистрировать Application
make gitops-status    # посмотреть статус синхронизации
```

Проверить, что всё поднялось:

```bash
kubectl get pods -n argocd
kubectl get application -n argocd
```

Ожидаемый статус Application:

```text
NAME            SYNC STATUS   HEALTH STATUS
url-shortener   Synced        Healthy
```

## UI

```bash
make argocd-port-forward   # https://localhost:8080
```

Логин: `admin`.

Пароль:

```bash
make gitops-password
```

Самоподписанный сертификат — браузер попросит подтвердить исключение.

## Миграция с Helm на ArgoCD

Если релиз уже управляется Helm, порядок важен. Helm проверяет аннотации
в **сохранённом манифесте релиза**, а не в live-объекте. Поэтому
`kubectl annotate` на PVC недостаточно: при `helm uninstall` Helm всё равно
удалит PVC, а local-path provisioner вместе с ним удалит каталог с данными.

```bash
# 1. Обновить релиз чартом, в котором PVC уже помечен keep.
#    Так аннотация попадёт в сохранённый манифест релиза.
helm upgrade url-shortener ./deploy/helm \
  -n url-shortener \
  --reuse-values \
  --wait

# 2. Убедиться, что аннотация есть и в манифесте релиза, и в live-объекте
helm get manifest url-shortener -n url-shortener | grep -B2 -A2 'helm.sh/resource-policy'
kubectl -n url-shortener get pvc url-shortener-postgres-pvc \
  -o jsonpath='{.metadata.annotations.helm\.sh/resource-policy}{"\n"}'

# 3. Удалить Helm-релиз: PVC останется
helm uninstall url-shortener -n url-shortener

# 4. Отдать namespace ArgoCD
make gitops-apply
```

> Проверено на практике: если пропустить шаг 1 и просто добавить аннотацию
> через `kubectl annotate`, `helm uninstall` удалит PVC, а local-path удалит
> и каталог с данными. Восстановить их нельзя.

PVC имеет `helm.sh/resource-policy: keep` и
`argocd.argoproj.io/sync-options: Prune=false` прямо в шаблоне, поэтому
дальше он не удалится ни при `helm uninstall`, ни при prune в ArgoCD.

## Ручные операции

Обновить образ без CI (локально):

```bash
TAG=local
docker build -t url-service:${TAG} -f services/url-service/Dockerfile .
kind load docker-image url-service:${TAG} --name devops-lab
python3 scripts/update-gitops-tag.py ${TAG}
git commit -am "deploy: url-service ${TAG}" && git push
```

Принудительная синхронизация:

```bash
kubectl -n argocd annotate application url-shortener \
  argocd.argoproj.io/refresh=normal --overwrite
```

Откат на предыдущий коммит:

```bash
git revert <bad-commit>
git push
```

ArgoCD сам применит откат, потому что git — источник истины.

## Troubleshooting

**`argocd-redis` в `ImagePullBackOff`.**

Манифест ArgoCD тянет Redis из `public.ecr.aws`, который в некоторых сетях
недоступен. Загрузите образ в kind вручную:

```bash
docker pull redis:8.10.1-alpine
docker tag redis:8.10.1-alpine public.ecr.aws/docker/library/redis:8.10.1-alpine
docker save public.ecr.aws/docker/library/redis:8.10.1-alpine \
  | docker exec -i devops-lab-control-plane \
      ctr --namespace=k8s.io images import --snapshotter=overlayfs -

kubectl -n argocd patch deploy argocd-redis --type=json \
  -p '[{"op":"replace","path":"/spec/template/spec/containers/0/imagePullPolicy","value":"IfNotPresent"}]'
```

**Application в `Unknown` / `ComparisonError`.**

Проверьте, что repo-server видит репозиторий:

```bash
kubectl -n argocd logs deploy/argocd-repo-server --tail=50
```

Для приватного репозитория нужен secret с SSH-ключом или токеном.

**`SharedResourceWarning`.**

Ресурс уже существует и раньше управлялся другим инструментом (например,
Helm). Это нормально при миграции: ArgoCD просто adopts ресурс. Чтобы убрать
предупреждение, удалите старый Helm-релиз (см. раздел про миграцию).

## Ограничения

- ArgoCD и приложение живут в одном kind-кластере: если кластер удалить,
  ArgoCD тоже исчезнет. Для реального проекта ArgoCD ставят в отдельный
  management-кластер.
- Образы не публикуются в registry: CD делает `kind load`. Поэтому
  `imagePullPolicy: Never` и ArgoCD не может «дотянуть» образ сам — загрузка
  образа остаётся задачей CD.
- Секреты лежат в git в открытом виде (учебный проект). Для реального
  проекта — Sealed Secrets / SOPS / External Secrets.
