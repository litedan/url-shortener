# ArgoCD is installed as a Helm release. `create_namespace` keeps this
# idempotent for clusters where the `argocd` namespace already exists.
#
# `take_ownership` lets Helm adopt resources that were created outside of this
# release (for example by `make gitops-install`). It is a no-op on a clean
# cluster.
resource "helm_release" "argocd" {
  count = var.manage_argocd ? 1 : 0

  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version
  namespace  = var.argocd_namespace

  create_namespace = true
  take_ownership   = true
  wait             = true
  timeout          = 600

  values = [
    yamlencode({
      server = {
        service = {
          type = "ClusterIP"
        }
      }
    })
  ]
}
