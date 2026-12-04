terraform {
  required_version = ">= 1.9.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.125"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "~> 0.12"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Auth comes from env vars so nothing secret lands in Git:
#   export PROXMOX_VE_ENDPOINT="https://192.168.68.20:8006/"
#   export PROXMOX_VE_API_TOKEN="tofu@pve!lab=<uuid>"
provider "proxmox" {
  insecure = true # self-signed PVE cert

  # SSH is only used to upload the storage VM's cloud-init snippet.
  ssh {
    agent    = true
    username = "root"
  }
}

provider "talos" {}
