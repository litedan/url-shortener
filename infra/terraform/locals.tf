locals {
  kube_context    = "kind-${var.cluster_name}"
  kubeconfig_path = pathexpand(var.kubeconfig_path)
}
