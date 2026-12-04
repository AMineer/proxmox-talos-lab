resource "proxmox_virtual_environment_vm" "talos" {
  for_each = var.nodes

  name        = each.key
  node_name   = var.pve_node
  vm_id       = each.value.vm_id
  tags        = ["talos", each.value.role, var.cluster_name]
  description = "Managed by OpenTofu (${var.cluster_name})"

  on_boot         = true
  stop_on_destroy = true

  agent {
    enabled = true
    timeout = "5m"
  }

  cpu {
    cores = each.value.cores
    type  = var.cpu_type
  }

  # Talos wants ballooning off.
  memory {
    dedicated = each.value.memory
    floating  = 0
  }

  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = var.vm_datastore
    import_from  = proxmox_download_file.talos.id
    interface    = "scsi0"
    size         = each.value.disk_gb
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  initialization {
    datastore_id = var.vm_datastore
    dns {
      servers = var.network.dns
    }
    ip_config {
      ipv4 {
        address = "${each.value.ip}/${var.network.cidr_prefix}"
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

  lifecycle {
    # Talos upgrades replace the OS in place; don't rebuild VMs when the image file changes.
    ignore_changes = [disk[0].import_from]
  }
}
