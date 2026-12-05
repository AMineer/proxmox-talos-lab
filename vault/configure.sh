#!/usr/bin/env bash
# One-shot, re-runnable Vault setup for the lab. Run from the repo root on your Mac:
#   ./vault/configure.sh
#
# 1. Initializes Vault the first time (1 key share). The unseal key and root token
#    go straight into 1Password (item "vault-lab-init" in $OP_VAULT); never to disk.
# 2. Unseals it and installs the LAB-ONLY auto-unseal key on lab-vault
# 3. Enables KV v2 at secret/ and Kubernetes auth (TokenReview via kube-system/vault-auth)
# 4. Creates the external-dns policy + role and seeds secret/external-dns/tsig
# 5. Builds the lab PKI (root CA -> intermediate CA) and the cert-manager role
# 6. Generates the Grafana admin login in Vault and the role VSO uses to sync it
# 7. Copies Backstage's GitHub token from 1Password into Vault, plus its role
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export VAULT_ADDR="${VAULT_ADDR:-http://10.10.10.25:8200}"
export KUBECONFIG="${KUBECONFIG:-$ROOT/.out/kubeconfig}"
VAULT_SSH="${VAULT_SSH:-anthony@10.10.10.25}"
OP_VAULT="${OP_VAULT:?set OP_VAULT to your 1Password vault name, e.g. OP_VAULT=Lab}"
OP_ITEM="${OP_ITEM:-vault-lab-init}"
LEGACY_INIT="$HOME/.vault-lab/init.json"   # earlier versions wrote keys here
K8S_HOST="${K8S_HOST:-https://10.10.10.21:6443}"

for bin in vault jq op; do
  command -v "$bin" >/dev/null || { echo "missing: $bin (brew install hashicorp/tap/vault jq 1password-cli)"; exit 1; }
done
op vault get "$OP_VAULT" >/dev/null || { echo "1Password vault '$OP_VAULT' not reachable (is CLI integration on in the 1Password app?)"; exit 1; }

op_has_item() { op item get "$OP_ITEM" --vault "$OP_VAULT" >/dev/null 2>&1; }
op_save_keys() {  # $1 = unseal key, $2 = root token
  op item create --vault "$OP_VAULT" --category password --title "$OP_ITEM" \
    --tags "proxmox-talos-lab,vault" \
    "password=$1" "root_token[password]=$2" "addr[url]=$VAULT_ADDR" >/dev/null
}

vault_status() { vault status -format=json 2>/dev/null || true; }

echo "==> Vault at $VAULT_ADDR"
until [ -n "$(vault_status)" ]; do echo "    waiting for Vault to answer..."; sleep 5; done

# --- 1. Init (first run only); keys live in 1Password --------------------------
if [ "$(vault_status | jq -r .initialized)" != "true" ]; then
  op_has_item && { echo "1Password already has '$OP_ITEM' but Vault is uninitialized. Rename/archive the old item first."; exit 1; }
  echo "==> Initializing; saving keys to 1Password ($OP_VAULT/$OP_ITEM)"
  INIT_JSON="$(vault operator init -key-shares=1 -key-threshold=1 -format=json)"
  op_save_keys "$(jq -r '.unseal_keys_b64[0]' <<<"$INIT_JSON")" "$(jq -r '.root_token' <<<"$INIT_JSON")"
  unset INIT_JSON
elif ! op_has_item && [ -s "$LEGACY_INIT" ]; then
  echo "==> Migrating $LEGACY_INIT into 1Password ($OP_VAULT/$OP_ITEM)"
  op_save_keys "$(jq -r '.unseal_keys_b64[0]' "$LEGACY_INIT")" "$(jq -r '.root_token' "$LEGACY_INIT")"
  echo "    Saved. After checking the item in 1Password: rm -P $LEGACY_INIT"
fi
op_has_item || { echo "Vault is initialized but 1Password has no '$OP_ITEM' item."; exit 1; }
UNSEAL_KEY="$(op read "op://$OP_VAULT/$OP_ITEM/password")"
export VAULT_TOKEN="${VAULT_TOKEN:-$(op read "op://$OP_VAULT/$OP_ITEM/root_token")}"

# --- 2. Unseal + lab auto-unseal ---------------------------------------------
if [ "$(vault_status | jq -r .sealed)" = "true" ]; then
  echo "==> Unsealing"
  vault operator unseal "$UNSEAL_KEY" >/dev/null
fi
if [ "${SKIP_SSH:-0}" != "1" ]; then
  echo "==> Installing lab auto-unseal key on $VAULT_SSH"
  printf '%s' "$UNSEAL_KEY" | ssh "$VAULT_SSH" \
    'sudo install -m 600 -o root -g root /dev/stdin /etc/vault.d/unseal.key && sudo systemctl start vault-unseal'
fi

# --- 3. Secrets engine + Kubernetes auth --------------------------------------
vault secrets list -format=json | jq -e '."secret/"' >/dev/null \
  || { echo "==> Enabling KV v2 at secret/"; vault secrets enable -path=secret kv-v2; }

vault auth list -format=json | jq -e '."kubernetes/"' >/dev/null \
  || { echo "==> Enabling Kubernetes auth"; vault auth enable kubernetes; }

if [ "${SKIP_K8S:-0}" != "1" ]; then
  command -v kubectl >/dev/null || { echo "missing: kubectl"; exit 1; }
  echo "==> Configuring Kubernetes auth ($K8S_HOST)"
  until kubectl -n kube-system get secret vault-auth-token -o jsonpath='{.data.token}' 2>/dev/null | grep -q .; do
    echo "    waiting for kube-system/vault-auth-token (vault-config app)..."; sleep 5
  done
  REVIEWER_JWT="$(kubectl -n kube-system get secret vault-auth-token -o jsonpath='{.data.token}' | base64 -d)"
  K8S_CA="$(kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d)"
  vault write auth/kubernetes/config \
    kubernetes_host="$K8S_HOST" \
    kubernetes_ca_cert="$K8S_CA" \
    token_reviewer_jwt="$REVIEWER_JWT" >/dev/null
fi

# --- 4. ExternalDNS: policy, role, secret -----------------------------------
echo "==> external-dns policy + role"
vault policy write external-dns - >/dev/null <<'EOF'
path "secret/data/external-dns/*" {
  capabilities = ["read"]
}
EOF
vault write auth/kubernetes/role/external-dns \
  bound_service_account_names=external-dns \
  bound_service_account_namespaces=external-dns \
  audience=vault \
  token_policies=external-dns \
  token_ttl=1h >/dev/null

if ! vault kv get -mount=secret external-dns/tsig >/dev/null 2>&1; then
  echo "==> Seeding secret/external-dns/tsig from OpenTofu state"
  TSIG="${TSIG:-$(cd "$ROOT/infra" && tofu output -raw externaldns_tsig_secret)}"
  vault kv put -mount=secret external-dns/tsig secret="$TSIG" >/dev/null
fi

# --- 5. Lab PKI: root CA -> intermediate CA -> one issuing role ---------------
# Pods reach Vault by IP (CoreDNS doesn't forward lab.internal), so URLs use the IP.
VAULT_IP_URL="${VAULT_IP_URL:-http://10.10.10.25:8200}"

if ! vault secrets list -format=json | jq -e '."pki/"' >/dev/null; then
  echo "==> Creating lab root CA (pki/, 10y)"
  vault secrets enable pki >/dev/null
  vault secrets tune -max-lease-ttl=87600h pki >/dev/null
  vault write pki/config/urls \
    issuing_certificates="$VAULT_IP_URL/v1/pki/ca" crl_distribution_points="$VAULT_IP_URL/v1/pki/crl" >/dev/null
  vault write -field=certificate pki/root/generate/internal \
    common_name="Talos Lab Root CA" issuer_name=lab-root ttl=87600h key_type=ec key_bits=384 >/dev/null
fi

if ! vault secrets list -format=json | jq -e '."pki_int/"' >/dev/null; then
  echo "==> Creating intermediate CA (pki_int/, 5y), signed by the root"
  vault secrets enable -path=pki_int pki >/dev/null
  vault secrets tune -max-lease-ttl=43800h pki_int >/dev/null
  vault write pki_int/config/urls \
    issuing_certificates="$VAULT_IP_URL/v1/pki_int/ca" crl_distribution_points="$VAULT_IP_URL/v1/pki_int/crl" >/dev/null
  CSR="$(vault write -format=json pki_int/intermediate/generate/internal \
    common_name="Talos Lab Intermediate CA" issuer_name=lab-int key_type=ec key_bits=256 | jq -r .data.csr)"
  SIGNED="$(vault write -format=json pki/root/sign-intermediate issuer_ref=lab-root \
    csr="$CSR" format=pem_bundle ttl=43800h | jq -r .data.certificate)"
  vault write pki_int/intermediate/set-signed certificate="$SIGNED" >/dev/null
fi

echo "==> pki_int role lab-internal (*.lab.internal, max 30d)"
vault write pki_int/roles/lab-internal \
  allowed_domains=lab.internal allow_subdomains=true allow_wildcard_certificates=true \
  allow_bare_domains=false enforce_hostnames=true \
  key_type=any ttl=720h max_ttl=720h >/dev/null

echo "==> cert-manager policy + role (ClusterIssuer lab-ca)"
vault policy write cert-manager - >/dev/null <<'POLICY'
path "pki_int/sign/lab-internal"  { capabilities = ["create", "update"] }
path "pki_int/issue/lab-internal" { capabilities = ["create", "update"] }
POLICY
vault write auth/kubernetes/role/cert-manager \
  bound_service_account_names=vault-issuer \
  bound_service_account_namespaces=cert-manager \
  audience="vault://lab-ca" \
  token_policies=cert-manager \
  token_ttl=20m >/dev/null

# --- 6. Grafana admin credentials (Vault is the source of truth) --------------
if ! vault kv get -mount=secret grafana/admin >/dev/null 2>&1; then
  echo "==> Generating Grafana admin password in secret/grafana/admin"
  GRAFANA_PW="$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | cut -c1-24)"
  vault kv put -mount=secret grafana/admin admin-user=admin admin-password="$GRAFANA_PW" >/dev/null
  unset GRAFANA_PW
fi

echo "==> grafana policy + role"
vault policy write grafana - >/dev/null <<'POLICY'
path "secret/data/grafana/*" {
  capabilities = ["read"]
}
POLICY
vault write auth/kubernetes/role/grafana \
  bound_service_account_names=grafana-vso \
  bound_service_account_namespaces=monitoring \
  audience=vault \
  token_policies=grafana \
  token_ttl=1h >/dev/null

echo "==> argocd policy + role"
vault policy write argocd - >/dev/null <<'POLICY'
path "secret/data/argocd/*" {
  capabilities = ["read"]
}
POLICY
vault write auth/kubernetes/role/argocd \
  bound_service_account_names=argocd-vso \
  bound_service_account_namespaces=argocd \
  audience=vault \
  token_policies=argocd \
  token_ttl=1h >/dev/null

# --- 7. Backstage GitHub token (1Password -> Vault -> VSO -> pod) --------------
BS_OP_ITEM="${BS_OP_ITEM:-backstage-github-token}"
if ! vault kv get -mount=secret backstage/github >/dev/null 2>&1; then
  if op item get "$BS_OP_ITEM" --vault "$OP_VAULT" >/dev/null 2>&1; then
    echo "==> Copying Backstage GitHub token from 1Password into secret/backstage/github"
    vault kv put -mount=secret backstage/github \
      GITHUB_TOKEN="$(op read "op://$OP_VAULT/$BS_OP_ITEM/credential")" >/dev/null
  else
    echo "    (skipped) no 1Password item '$BS_OP_ITEM' yet; Backstage runs without GitHub access until it exists"
  fi
fi

# Backstage session secret (cookie signing); the Keycloak client lands in
# secret/backstage/sso via identity/ (OpenTofu).
if ! vault kv get -mount=secret backstage/session >/dev/null 2>&1; then
  echo "==> Generating Backstage session secret in secret/backstage/session"
  vault kv put -mount=secret backstage/session AUTH_SESSION_SECRET="$(openssl rand -base64 48 | tr -d '\n')" >/dev/null
fi

# Backstage Argo CD plugin token (1Password -> Vault -> VSO -> pod). Read-only Argo CD account.
ARGO_OP_ITEM="${ARGO_OP_ITEM:-backstage-argocd-token}"
if ! vault kv get -mount=secret backstage/argocd >/dev/null 2>&1; then
  if op item get "$ARGO_OP_ITEM" --vault "$OP_VAULT" >/dev/null 2>&1; then
    echo "==> Copying Backstage Argo CD token from 1Password into secret/backstage/argocd"
    vault kv put -mount=secret backstage/argocd \
      ARGOCD_AUTH_TOKEN="$(op read "op://$OP_VAULT/$ARGO_OP_ITEM/credential")" >/dev/null
  else
    echo "    (skipped) no 1Password item '$ARGO_OP_ITEM' yet; the Argo CD plugin stays empty until it exists"
  fi
fi

echo "==> backstage policy + role"
vault policy write backstage - >/dev/null <<'POLICY'
path "secret/data/backstage/*" {
  capabilities = ["read"]
}
POLICY
vault write auth/kubernetes/role/backstage \
  bound_service_account_names=backstage-vso \
  bound_service_account_namespaces=backstage \
  audience=vault \
  token_policies=backstage \
  token_ttl=1h >/dev/null

echo
echo "Done. UI: http://vault.lab.internal:8200"
echo "Lab root CA: curl -s $VAULT_IP_URL/v1/pki/ca/pem > lab-root-ca.pem"
echo "Root token: op read \"op://$OP_VAULT/$OP_ITEM/root_token\""
echo "Grafana:    vault kv get -field=admin-password -mount=secret grafana/admin"
