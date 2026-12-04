variable "keycloak_url" {
  type    = string
  default = "https://keycloak.lab.internal"
}

variable "realm" {
  type    = string
  default = "lab"
}

variable "github_client_id" {
  description = "GitHub OAuth app client ID (Keycloak broker)"
  type        = string
}

variable "github_client_secret" {
  description = "GitHub OAuth app client secret"
  type        = string
  sensitive   = true
}

variable "github_username" {
  description = "Your GitHub login; also your Keycloak username"
  type        = string
  default     = "AMineer"
}

variable "github_user_id" {
  description = "Your numeric GitHub user ID: gh api user --jq .id"
  type        = string
}

variable "email" {
  type    = string
  default = "am@anthonymineer.me"
}

variable "first_name" {
  type    = string
  default = "Anthony"
}

variable "last_name" {
  type    = string
  default = "Mineer"
}
