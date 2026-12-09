locals {
  cp_name          = one([for k, v in var.nodes : k if v.role == "controlplane"])
  cp_ip            = var.nodes[local.cp_name].ip
  cluster_endpoint = "https://${local.cp_ip}:6443"
  installer_image  = data.talos_image_factory_urls.this.urls.installer

  # Talos 1.14+ uses typed config documents. Patch those, not the legacy
  # v1alpha1 machine/cluster fields (mixing both is rejected).
  # Hostname comes from Proxmox cloud-init (the VM name), which outranks
  # the generated HostnameConfig "auto: stable".

  # All nodes: pin the Image Factory installer (has the guest agent) for upgrades,
  # and name the install disk (scsi0 = /dev/sda). The selector is required.
  install_patch = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "UnattendedInstallConfig"
    installer = {
      image = local.installer_image
    }
    provisioning = {
      diskSelector = {
        match = "disk.dev_path == \"/dev/sda\""
      }
      wipe = false
    }
  })

  # Control plane only (these documents are rejected on workers):
  # no Flannel, no kube-proxy. Cilium replaces both via bootstrap.sh.
  controlplane_patch = join("---\n", [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    }),
  ])
}

resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_machine_configuration" "this" {
  for_each = var.nodes

  cluster_name       = var.cluster_name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = each.value.role
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version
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

  config_patches = (
    each.value.role == "controlplane"
    ? [local.install_patch, local.controlplane_patch]
    : [local.install_patch]
  )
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
