# The kind provider cannot import existing clusters. Keep
# `manage_kind_cluster = false` for an existing lab, or set it to true on a
# clean machine to let Terraform create the cluster from scratch.
resource "kind_cluster" "this" {
  count = var.manage_kind_cluster ? 1 : 0

  name            = var.cluster_name
  node_image      = var.kind_node_image != "" ? var.kind_node_image : null
  kubeconfig_path = local.kubeconfig_path
  wait_for_ready  = true

  # Mirrors deploy/kind/kind-config.yaml.
  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"

      extra_port_mappings {
        container_port = 80
        host_port      = 80
      }

      extra_port_mappings {
        container_port = 443
        host_port      = 443
      }
    }
  }
}
