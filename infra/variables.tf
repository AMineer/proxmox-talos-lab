variable "pve_node" {
  description = "Proxmox node name (run: pvesh get /nodes)"
  type        = string
  default     = "pve"
}

variable "vm_datastore" {
  description = "Datastore for VM disks"
  type        = string
  default     = "local-lvm"
}

variable "file_datastore" {
  description = "Datastore for downloaded images and snippets. Needs the Import and Snippets content types enabled."
  type        = string
  default     = "local"
}

variable "bridge" {
  type    = string
  default = "vmbr1" # internal NAT bridge behind the host Wi-Fi
}

variable "network" {
  description = "VM network on vmbr1 (10.10.10.0/24), NATed out the host Wi-Fi."
  type = object({
    cidr_prefix = number
    gateway     = string
    dns         = list(string)
  })
  default = {
    cidr_prefix = 24
    gateway     = "10.10.10.1"
    dns         = ["1.1.1.1", "9.9.9.9"]
  }
}

variable "cluster_name" {
  type    = string
  default = "talos-lab"
}

variable "talos_version" {
  type    = string
  default = "v1.14.7"
}

variable "kubernetes_version" {
  description = "Pinned so a rebuild doesn't fall back to the Talos default (1.37.1, vulnerable to CVE-2026-126533). No leading v."
  type        = string
  default     = "1.37.4"
}

variable "cpu_type" {
  description = "x86-64-v3, not host: host caused TLS instability on the i7-1370P hybrid cores."
  type        = string
  default     = "x86-64-v3"
}

variable "nodes" {
  description = "Talos nodes. Exactly one controlplane in this layout."
  type = map(object({
    vm_id   = number
    role    = string # controlplane | worker
    ip      = string
    cores   = number
    memory  = number # MB
    disk_gb = number
  }))
  default = {
    talos-cp-01 = { vm_id = 201, role = "controlplane", ip = "10.10.10.21", cores = 4, memory = 6144, disk_gb = 40 }
    talos-w-01  = { vm_id = 211, role = "worker", ip = "10.10.10.22", cores = 4, memory = 10240, disk_gb = 80 }
    talos-w-02  = { vm_id = 212, role = "worker", ip = "10.10.10.23", cores = 4, memory = 10240, disk_gb = 80 }
  }

  validation {
    condition     = length([for n in var.nodes : n if n.role == "controlplane"]) == 1
    error_message = "This layout expects exactly one controlplane node."
  }
}

variable "storage_vm" {
  description = "Debian NFS server outside the cluster (the k8s-provisioner 'storage node' idea)."
  type = object({
    vm_id   = number
    ip      = string
    cores   = number
    memory  = number
    disk_gb = number
  })
  default = { vm_id = 220, ip = "10.10.10.24", cores = 2, memory = 2048, disk_gb = 100 }
}

variable "ssh_public_key" {
  description = "Public key for the storage VM's admin user"
  type        = string
}

variable "admin_user" {
  type    = string
  default = "anthony"
}

variable "dns_zone" {
  description = "Private DNS zone served by BIND on lab-storage and managed by ExternalDNS"
  type        = string
  default     = "lab.internal"
}

variable "lan_cidr" {
  description = "Home LAN allowed to query lab DNS (via the route to 10.10.10.0/24)"
  type        = string
  default     = "192.168.68.0/24"
}

variable "vault_vm" {
  description = "Single-node Vault (Raft storage)"
  type = object({
    vm_id   = number
    ip      = string
    cores   = number
    memory  = number
    disk_gb = number
  })
  default = { vm_id = 221, ip = "10.10.10.25", cores = 1, memory = 1024, disk_gb = 20 }
}
