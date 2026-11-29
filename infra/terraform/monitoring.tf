# Optional: the monitoring stack can also stay a manual `make monitoring`
# install. Terraform only creates it when `manage_monitoring = true`, because
# an existing Helm release with the same name cannot be adopted cleanly.
resource "helm_release" "monitoring" {
  count = var.manage_monitoring ? 1 : 0

  name       = "monitoring"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = var.monitoring_chart_version
  namespace  = var.monitoring_namespace

  create_namespace = true
  wait             = true
  timeout          = 900

  values = [
    yamlencode({
      grafana = {
        adminPassword = "admin"
      }
    })
  ]
}
