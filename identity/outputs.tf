output "issuer" {
  value = "${var.keycloak_url}/realms/${keycloak_realm.lab.realm}"
}

output "github_callback_url" {
  description = "Set this as the Authorization callback URL on the GitHub OAuth app"
  value       = "${var.keycloak_url}/realms/${keycloak_realm.lab.realm}/broker/github/endpoint"
}

output "clients" {
  value = { for k, v in keycloak_openid_client.app : k => "secret/${local.apps[k].vault_path}" }
}
