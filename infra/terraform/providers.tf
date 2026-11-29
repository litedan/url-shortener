provider "kind" {}

provider "helm" {
  kubernetes = {
    config_path    = local.kubeconfig_path
    config_context = local.kube_context
  }
}

provider "kubectl" {
  config_path      = local.kubeconfig_path
  config_context   = local.kube_context
  load_config_file = true

  # When the kind cluster is created in the same apply, its kubeconfig
  # context does not exist yet while providers are being configured.
  lazy_load = true
}
