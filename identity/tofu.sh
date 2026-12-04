#!/usr/bin/env bash
# Run OpenTofu for the identity stack with every credential injected at runtime:
#   Keycloak admin  <- Secret keycloak/keycloak-initial-admin (created by the operator)
#   Vault + GitHub  <- 1Password, via op run and .env.op
# Usage: ./identity/tofu.sh init | plan | apply
set -euo pipefail
cd "$(dirname "$0")"
export KUBECONFIG="${KUBECONFIG:-$PWD/../.out/kubeconfig}"
KEYCLOAK_USER="$(kubectl -n keycloak get secret keycloak-initial-admin -o jsonpath='{.data.username}' | base64 -d)"
KEYCLOAK_PASSWORD="$(kubectl -n keycloak get secret keycloak-initial-admin -o jsonpath='{.data.password}' | base64 -d)"
export KEYCLOAK_USER KEYCLOAK_PASSWORD
export TF_VAR_github_user_id="${TF_VAR_github_user_id:-$(gh api user --jq .id)}"
exec op run --env-file=.env.op -- tofu "$@"
