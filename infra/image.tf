# Talos image from Image Factory, with the QEMU guest agent baked in so
# Proxmox can see IPs and shut VMs down cleanly.
data "talos_image_factory_extensions_versions" "this" {
  talos_version = var.talos_version
  filters = {
    names = ["qemu-guest-agent"]
  }
}

resource "talos_image_factory_schematic" "this" {
  schematic = yamlencode({
    customization = {
      systemExtensions = {
        officialExtensions = data.talos_image_factory_extensions_versions.this.extensions_info[*].name
      }
    }
  })
}

# nocloud platform: Talos reads the static IP from Proxmox cloud-init,
# so nodes come up on known addresses before any Talos config is applied.
data "talos_image_factory_urls" "this" {
  talos_version     = var.talos_version
  schematic_id      = talos_image_factory_schematic.this.id
  platform          = "nocloud"
  disk_image_format = "qcow2"
}

resource "proxmox_download_file" "talos" {
  node_name    = var.pve_node
  datastore_id = var.file_datastore
  content_type = "import"
  url          = data.talos_image_factory_urls.this.urls.disk_image
  file_name    = "talos-${var.talos_version}-${substr(talos_image_factory_schematic.this.id, 0, 8)}-nocloud-amd64.qcow2"
  overwrite    = false
}

resource "proxmox_download_file" "debian" {
  node_name    = var.pve_node
  datastore_id = var.file_datastore
  content_type = "import"
  url          = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
  file_name    = "debian-13-genericcloud-amd64.qcow2"
  overwrite    = false
}
