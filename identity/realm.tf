resource "keycloak_realm" "lab" {
  realm        = var.realm
  enabled      = true
  display_name = "Talos Lab"

  # TLS ends at the Gateway; Keycloak sees forwarded https.
  ssl_required = "external"

  registration_allowed     = false
  reset_password_allowed   = false
  login_with_email_allowed = false
}

# --- Who may sign in ---------------------------------------------------------
# GitHub is the only way in. An account must already exist in Keycloak AND be
# linked to a GitHub user ID; any other GitHub login lands in this flow and is
# denied instead of auto-creating a user.
resource "keycloak_authentication_flow" "github_linked_only" {
  realm_id    = keycloak_realm.lab.id
  alias       = "github-linked-only"
  description = "First login via GitHub: deny (only pre-linked users may sign in)"
}

resource "keycloak_authentication_execution" "deny_unlinked" {
  realm_id          = keycloak_realm.lab.id
  parent_flow_alias = keycloak_authentication_flow.github_linked_only.alias
  authenticator     = "deny-access-authenticator"
  requirement       = "REQUIRED"
}

resource "keycloak_oidc_github_identity_provider" "github" {
  realm                         = keycloak_realm.lab.id
  client_id                     = var.github_client_id
  client_secret                 = var.github_client_secret
  trust_email                   = true
  sync_mode                     = "IMPORT"
  store_token                   = false
  first_broker_login_flow_alias = keycloak_authentication_flow.github_linked_only.alias
}

# --- Groups ------------------------------------------------------------------
# Apps map these to their own roles (Grafana Admin, Argo CD admin, ...).
resource "keycloak_group" "lab_admins" {
  realm_id = keycloak_realm.lab.id
  name     = "lab-admins"
}

resource "keycloak_group" "lab_viewers" {
  realm_id = keycloak_realm.lab.id
  name     = "lab-viewers"
}

# --- You -----------------------------------------------------------------------
resource "keycloak_user" "owner" {
  realm_id       = keycloak_realm.lab.id
  username       = lower(var.github_username)
  enabled        = true
  email          = var.email
  email_verified = true
  first_name     = var.first_name
  last_name      = var.last_name

  federated_identity {
    identity_provider = keycloak_oidc_github_identity_provider.github.alias
    user_id           = var.github_user_id
    user_name         = var.github_username
  }
}

resource "keycloak_user_groups" "owner" {
  realm_id  = keycloak_realm.lab.id
  user_id   = keycloak_user.owner.id
  group_ids = [keycloak_group.lab_admins.id]
}
