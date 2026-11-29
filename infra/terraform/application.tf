# Bootstraps GitOps: Terraform applies the ArgoCD Application, ArgoCD then
# owns the url-shortener workloads. The manifest is shared with
# `make gitops-apply`, so there is only one source of truth.
resource "kubectl_manifest" "url_shortener" {
  count = var.manage_argocd_application ? 1 : 0

  yaml_body = file("${path.module}/../../deploy/gitops/argocd/url-shortener-application.yaml")

  # On a clean machine the Application CRD only exists after ArgoCD is
  # installed.
  depends_on = [helm_release.argocd]
}
