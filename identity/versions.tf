terraform {
  required_version = ">= 1.9.0"

  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      version = "~> 5.11"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.14"
    }
  }
}

# Admin credentials come from the environment (see tofu.sh):
#   KEYCLOAK_USER / KEYCLOAK_PASSWORD  <- Secret keycloak/keycloak-initial-admin
provider "keycloak" {
  client_id = "admin-cli"
  url       = var.keycloak_url
}

# VAULT_ADDR / VAULT_TOKEN from the environment (1Password via op run).
provider "vault" {}
