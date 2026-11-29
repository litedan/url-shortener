output "cluster_name" {
  description = "kind cluster name."
  value       = var.cluster_name
}

output "kube_context" {
  description = "kubectl context for the cluster."
  value       = local.kube_context
}

output "kubeconfig_path" {
  description = "kubeconfig file used by Terraform."
  value       = local.kubeconfig_path
}

output "argocd_namespace" {
  description = "Namespace that holds ArgoCD."
  value       = var.argocd_namespace
}

output "argocd_ui_port_forward" {
  description = "Command that exposes the ArgoCD UI on https://localhost:8080."
  value       = "kubectl -n ${var.argocd_namespace} port-forward svc/argocd-server 8080:443"
}

output "application_name" {
  description = "ArgoCD Application managed by Terraform."
  value       = var.manage_argocd_application ? var.application_name : null
}
