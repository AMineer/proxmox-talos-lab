# TSIG key ExternalDNS uses to update BIND. Lives in state, never in Git.
resource "random_bytes" "tsig" {
  length = 32
}

resource "proxmox_virtual_environment_file" "storage_cloud_init" {
  node_name    = var.pve_node
  datastore_id = var.file_datastore
  content_type = "snippets"

  source_raw {
    file_name = "lab-storage-user-data.yaml"
    data = templatefile("${path.module}/storage-cloud-init.yaml.tftpl", {
      admin_user     = var.admin_user
      ssh_public_key = trimspace(var.ssh_public_key)
      export_cidr    = "${cidrhost("${var.storage_vm.ip}/${var.network.cidr_prefix}", 0)}/${var.network.cidr_prefix}"
      lan_cidr       = var.lan_cidr
      dns_zone       = var.dns_zone
      storage_ip     = var.storage_vm.ip
      vault_ip       = var.vault_vm.ip
      tsig_secret    = random_bytes.tsig.base64
    })
  }
}

resource "proxmox_virtual_environment_vm" "storage" {
  name        = "lab-storage"
  node_name   = var.pve_node
  vm_id       = var.storage_vm.vm_id
  tags        = ["storage", var.cluster_name]
  description = "NFS for the Talos lab. Managed by OpenTofu."

  on_boot         = true
  stop_on_destroy = true

  agent {
    enabled = true
  }

  cpu {
    cores = var.storage_vm.cores
    type  = var.cpu_type
  }

  memory {
    dedicated = var.storage_vm.memory
  }

  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = var.vm_datastore
    import_from  = proxmox_download_file.debian.id
    interface    = "scsi0"
    size         = var.storage_vm.disk_gb
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  initialization {
    datastore_id      = var.vm_datastore
    user_data_file_id = proxmox_virtual_environment_file.storage_cloud_init.id
    dns {
      servers = var.network.dns
    }
    ip_config {
      ipv4 {
        address = "${var.storage_vm.ip}/${var.network.cidr_prefix}"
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
  #   tofu apply -replace=proxmox_virtual_environment_vm.storage
  lifecycle {
    ignore_changes = [initialization]
  }
}
