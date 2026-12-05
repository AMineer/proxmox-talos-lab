# One confidential OIDC client per app. Keycloak generates each secret;
# OpenTofu writes it to Vault under the app's existing path, so the app's
# existing VSO role can read it and no secret passes through a human.
locals {
  apps = {
    grafana = {
      name          = "Grafana"
      url           = "https://grafana.lab.internal"
      redirect_uris = ["https://grafana.lab.internal/login/generic_oauth"]
      vault_path    = "grafana/sso"
      # Grafana reads these as environment variables
      id_key     = "GF_AUTH_GENERIC_OAUTH_CLIENT_ID"
      secret_key = "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET"
    }
    backstage = {
      name          = "Backstage"
      url           = "https://backstage.lab.internal"
      redirect_uris = ["https://backstage.lab.internal/api/auth/oidc/handler/frame"]
      vault_path    = "backstage/sso"
      id_key        = "AUTH_OIDC_CLIENT_ID"
      secret_key    = "AUTH_OIDC_CLIENT_SECRET"
    }
    argocd = {
      name = "Argo CD"
      url  = "https://argocd.lab.internal"
      # /auth/callback is the web UI; localhost:8085 is `argocd login --sso` (PKCE)
      redirect_uris = [
        "https://argocd.lab.internal/auth/callback",
        "http://localhost:8085/auth/callback",
      ]
      vault_path = "argocd/sso"
      # Argo CD resolves $argocd-sso:clientID / :clientSecret from this key pair
      id_key     = "clientID"
      secret_key = "clientSecret"
    }
  }
}

resource "keycloak_openid_client" "app" {
  for_each = local.apps

  realm_id  = keycloak_realm.lab.id
  client_id = each.key
  name      = each.value.name
  enabled   = true

  access_type                  = "CONFIDENTIAL"
  standard_flow_enabled        = true
  direct_access_grants_enabled = false
  pkce_code_challenge_method   = "S256"

  base_url                        = each.value.url
  valid_redirect_uris             = each.value.redirect_uris
  valid_post_logout_redirect_uris = ["${each.value.url}/*"]
  web_origins                     = ["+"]
}

# "groups" claim with plain group names (lab-admins, not /lab-admins)
resource "keycloak_openid_group_membership_protocol_mapper" "groups" {
  for_each = local.apps

  realm_id   = keycloak_realm.lab.id
  client_id  = keycloak_openid_client.app[each.key].id
  name       = "groups"
  claim_name = "groups"
  full_path  = false
}

resource "vault_kv_secret_v2" "app" {
  for_each = local.apps

  mount = "secret"
  name  = each.value.vault_path
  data_json = jsonencode({
    (each.value.id_key)     = keycloak_openid_client.app[each.key].client_id
    (each.value.secret_key) = keycloak_openid_client.app[each.key].client_secret
  })
}
