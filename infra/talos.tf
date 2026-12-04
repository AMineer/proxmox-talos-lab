locals {
  cp_name          = one([for k, v in var.nodes : k if v.role == "controlplane"])
  cp_ip            = var.nodes[local.cp_name].ip
  cluster_endpoint = "https://${local.cp_ip}:6443"
  installer_image  = data.talos_image_factory_urls.this.urls.installer

  # Shared by every node. Cilium replaces both the default CNI and kube-proxy.
  common_patch = yamlencode({
    machine = {
      install = {
        disk  = "/dev/sda"
        image = local.installer_image
      }
      time = {
        servers = ["time.cloudflare.com"]
      }
    }
    cluster = {
      network = {
        cni = { name = "none" }
      }
      proxy = { disabled = true }
    }
  })
}

resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_machine_configuration" "this" {
  for_each = var.nodes

  cluster_name     = var.cluster_name
  cluster_endpoint = local.cluster_endpoint
  machine_type     = each.value.role
  machine_secrets  = talos_machine_secrets.this.machine_secrets
  talos_version    = var.talos_version
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [local.cp_ip]
  nodes                = [for n in var.nodes : n.ip]
}

resource "talos_machine_configuration_apply" "this" {
  for_each   = var.nodes
  depends_on = [proxmox_virtual_environment_vm.talos]

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.this[each.key].machine_configuration
  node                        = each.value.ip

  config_patches = [
    local.common_patch,
    yamlencode({
      machine = {
        network = { hostname = each.key }
      }
    }),
  ]
}

resource "talos_machine_bootstrap" "this" {
  depends_on = [talos_machine_configuration_apply.this]

  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.cp_ip
}

resource "talos_cluster_kubeconfig" "this" {
  depends_on = [talos_machine_bootstrap.this]

  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.cp_ip
}

resource "local_sensitive_file" "kubeconfig" {
  content         = talos_cluster_kubeconfig.this.kubeconfig_raw
  filename        = "${path.module}/../.out/kubeconfig"
  file_permission = "0600"
}

resource "local_sensitive_file" "talosconfig" {
  content         = data.talos_client_configuration.this.talos_config
  filename        = "${path.module}/../.out/talosconfig"
  file_permission = "0600"
}
