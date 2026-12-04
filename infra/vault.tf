# Dedicated Vault VM: keeps secrets off the NFS/DNS box and lets either be
# rebuilt without touching the other.
resource "proxmox_virtual_environment_file" "vault_cloud_init" {
  node_name    = var.pve_node
  datastore_id = var.file_datastore
  content_type = "snippets"

  source_raw {
    file_name = "lab-vault-user-data.yaml"
    data = templatefile("${path.module}/vault-cloud-init.yaml.tftpl", {
      admin_user     = var.admin_user
      ssh_public_key = trimspace(var.ssh_public_key)
      vault_ip       = var.vault_vm.ip
    })
  }
}

resource "proxmox_virtual_environment_vm" "vault" {
  name        = "lab-vault"
  node_name   = var.pve_node
  vm_id       = var.vault_vm.vm_id
  tags        = ["vault", var.cluster_name]
  description = "HashiCorp Vault for the Talos lab. Managed by OpenTofu."

  on_boot         = true
  stop_on_destroy = true

  agent {
    enabled = true
  }

  cpu {
    cores = var.vault_vm.cores
    type  = var.cpu_type
  }

  memory {
    dedicated = var.vault_vm.memory
  }

  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = var.vm_datastore
    import_from  = proxmox_download_file.debian.id
    interface    = "scsi0"
    size         = var.vault_vm.disk_gb
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  initialization {
    datastore_id      = var.vm_datastore
    user_data_file_id = proxmox_virtual_environment_file.vault_cloud_init.id
    dns {
      servers = var.network.dns
    }
    ip_config {
      ipv4 {
        address = "${var.vault_vm.ip}/${var.network.cidr_prefix}"
        gateway = var.network.gateway
      }
    }
  }

  network_device {
    bridge = var.bridge
    model  = "virtio"
  }

  operating_system {
    type = "l26"
  }

  serial_device {}

  # Cloud-init only runs on first boot, so a template edit must not silently
  # rebuild this stateful VM. Rebuild on purpose with:
  #   tofu apply -replace=proxmox_virtual_environment_vm.vault
  lifecycle {
    ignore_changes = [initialization]
  }
}
