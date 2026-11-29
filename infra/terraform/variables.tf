variable "cluster_name" {
  description = "Name of the kind cluster."
  type        = string
  default     = "devops-lab"
}

variable "kubeconfig_path" {
  description = "Path to the kubeconfig file used by the Kubernetes providers."
  type        = string
  default     = "~/.kube/config"
}

# ---------------------------------------------------------------------------
# Cluster layer
# ---------------------------------------------------------------------------

variable "manage_kind_cluster" {
  description = <<-EOT
    Create the kind cluster with Terraform.

    The kind provider has no import support, so this must stay false for a
    cluster that already exists. Set it to true on a clean machine.
  EOT
  type        = bool
  default     = false
}

variable "kind_node_image" {
  description = "kindest/node image. Empty string uses the kind default."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Platform layer
# ---------------------------------------------------------------------------

variable "manage_argocd" {
  description = <<-EOT
    Install ArgoCD with the argo-cd Helm chart.

    Keep false if you do not want Terraform to own the ArgoCD installation.
    When true, `take_ownership` lets Helm adopt resources that were created by
    `make gitops-install`, but review the plan before applying.
  EOT
  type        = bool
  default     = false
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version. 10.20.0 ships ArgoCD v3.6.3."
  type        = string
  default     = "10.20.0"
}

variable "argocd_namespace" {
  description = "Namespace for ArgoCD."
  type        = string
  default     = "argocd"
}

variable "manage_monitoring" {
  description = "Install kube-prometheus-stack with Helm (same as `make monitoring`)."
  type        = bool
  default     = false
}

variable "monitoring_chart_version" {
  description = "kube-prometheus-stack chart version."
  type        = string
  default     = "93.2.2"
}

variable "monitoring_namespace" {
  description = "Namespace for the monitoring stack."
  type        = string
  default     = "monitoring"
}

# ---------------------------------------------------------------------------
# GitOps bootstrap
# ---------------------------------------------------------------------------

variable "manage_argocd_application" {
  description = "Apply the ArgoCD Application manifest from deploy/gitops/argocd."
  type        = bool
  default     = true
}

variable "application_name" {
  description = "ArgoCD Application name (used in outputs)."
  type        = string
  default     = "url-shortener"
}
