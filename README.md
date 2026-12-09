# proxmox-talos-lab

Talos Linux Kubernetes on a single Proxmox VE 9 host. OpenTofu builds the VMs and the cluster, a short script installs Cilium and Argo CD, and Argo CD owns everything after that.

Target host: Dell Precision 3580 (i7-1370P, 40 GB RAM, 473 GB NVMe) at `192.168.68.20` on **Wi-Fi**.

Wi-Fi can't bridge VMs onto the LAN, so VMs live on `vmbr1` (`10.10.10.0/24`, no uplink) and the host NATs them out `wlp0s20f3`. Reach them from a workstation with a route:

```bash
sudo route -n add -net 10.10.10.0/24 192.168.68.20   # macOS, not persistent across reboots
```

```mermaid
flowchart LR
  subgraph PVE["Proxmox VE 9 @ 192.168.68.20"]
    subgraph VMBR1["vmbr1 10.10.10.0/24 (NAT)"]
      CP["talos-cp-01<br/>.21 · 4c / 6 GB"]
      W1["talos-w-01<br/>.22 · 4c / 10 GB"]
      W2["talos-w-02<br/>.23 · 4c / 10 GB"]
      ST["lab-storage (Debian)<br/>.24 · NFS"]
      LB["Cilium L2 LB pool<br/>.50 - .59"]
    end
  end
  MAC["Mac<br/>route 10.10.10.0/24 via .20"] -->|Wi-Fi LAN 192.168.68.0/24| PVE
  W1 & W2 -->|PVCs| ST
  LB -.ARP.- W1 & W2
```

## Layers

| Layer | Tool | What it does |
|---|---|---|
| 1. `infra/` | OpenTofu (bpg/proxmox + siderolabs/talos) | Talos image from Image Factory, VMs, machine config, bootstrap, kubeconfig |
| 2. `bootstrap/` | helm + kubectl | Cilium (CNI + kube-proxy replacement + L2 LB), Argo CD, root app |
| 3. `gitops/` | Argo CD app-of-apps | Cilium (adopted), LB pool, NFS StorageClass, metrics-server, cert-manager, kube-prometheus-stack |

## One-time Proxmox prep

Run on the Proxmox host:

```bash
# 1. Let the 'local' storage hold imported disk images and cloud-init snippets
pvesm set local --content iso,vztmpl,backup,import,snippets

# 2. API user + token for OpenTofu
pveum user add tofu@pve
pveum aclmod / -user tofu@pve -role PVEAdmin
pveum user token add tofu@pve lab --privsep 0   # copy the token value

# 3. Laptop host: keep running with the lid closed
sed -i 's/^#\?HandleLidSwitch=.*/HandleLidSwitch=ignore/' /etc/systemd/logind.conf
systemctl restart systemd-logind
```

From your Mac, make sure `ssh root@192.168.68.20` works with your key loaded in `ssh-agent`. OpenTofu uses it once, to upload the storage VM's cloud-init file.

## Build

Workstation tools: `tofu`, `talosctl`, `kubectl`, `helm`.

```bash
export PROXMOX_VE_ENDPOINT="https://192.168.68.20:8006/"
export PROXMOX_VE_API_TOKEN="tofu@pve!lab=<token-uuid>"

cd infra
cp terraform.tfvars.example terraform.tfvars   # set ssh_public_key, check pve_node
tofu init
tofu apply                                     # ~5-10 min

cd ..
./bootstrap/set-repo-url.sh https://github.com/<you>/proxmox-talos-lab.git
git add -A && git commit -m "Set GitOps repo URL" && git push

GIT_REPO_URL=https://github.com/<you>/proxmox-talos-lab.git ./bootstrap/bootstrap.sh
```

Check it:

```bash
export KUBECONFIG=$PWD/.out/kubeconfig TALOSCONFIG=$PWD/.out/talosconfig
talosctl health --nodes 10.10.10.21
kubectl get nodes -o wide
kubectl -n monitoring get svc kube-prometheus-stack-grafana   # EXTERNAL-IP from .50-.59
```

## Before the first apply: confirm the IP plan

| Use | Addresses |
|---|---|
| Proxmox host (Wi-Fi, static) | 192.168.68.20 (Deco DHCP pool is .100-.250) |
| VM gateway (vmbr1) | 10.10.10.1 |
| Talos nodes | 10.10.10.21 - .23 |
| lab-storage (NFS, BIND) | 10.10.10.24 |
| lab-vault | 10.10.10.25 |
| Cilium LoadBalancer pool | 10.10.10.50 - .59 |
| Gateway `lab-gw` (`*.lab.internal`, HTTPS + redirect) | 10.10.10.51 |

## DNS: `*.lab.internal`

BIND on `lab-storage` is authoritative for `lab.internal`. ExternalDNS (in-cluster) writes records to it with TSIG-signed RFC2136 updates, so any Service annotated with `external-dns.kubernetes.io/hostname: <name>.lab.internal` gets a name automatically.

One-time setup:

```bash
# TSIG secret for ExternalDNS (comes from OpenTofu state, never committed)
kubectl create namespace external-dns
cd infra && tofu output -raw externaldns_tsig_secret \
  | kubectl -n external-dns create secret generic external-dns-tsig --from-file=secret=/dev/stdin && cd ..

# macOS: send only lab.internal queries to BIND
sudo mkdir -p /etc/resolver
echo "nameserver 10.10.10.24" | sudo tee /etc/resolver/lab.internal
```

Check:

```bash
dig @10.10.10.24 grafana.lab.internal +short
kubectl -n external-dns logs deploy/external-dns | tail
```

## Ingress: Cilium Gateway API

One Gateway (`gateway/lab-gw`, `10.10.10.51`) takes HTTP for `*.lab.internal`. Each app adds an HTTPRoute with its hostname, and ExternalDNS (`gateway-httproute` source) creates the DNS record.

| URL | Backend |
|---|---|
| https://grafana.lab.internal | Grafana |
| https://argocd.lab.internal | Argo CD |
| https://hubble.lab.internal | Hubble UI (Cilium flows) |

Cilium only enables Gateway API if the CRDs exist when its operator starts. On a fresh cluster, after `gateway-api-crds` has synced:

```bash
kubectl -n kube-system rollout restart deploy/cilium-operator ds/cilium
```

To expose a new app, add an HTTPRoute with `parentRefs: [{name: lab-gw, namespace: gateway, sectionName: https}]` and a `*.lab.internal` hostname.

## Secrets: Vault + Vault Secrets Operator

Vault runs on its own VM (`lab-vault`, `10.10.10.25`, Raft storage) outside the cluster. The Vault Secrets Operator (VSO) logs in with Kubernetes auth and keeps Kubernetes Secrets in sync with Vault. The first consumer is ExternalDNS: its TSIG key now lives at `secret/external-dns/tsig`.

```bash
brew install hashicorp/tap/vault jq 1password-cli
export OP_VAULT=Lab                 # your 1Password vault for the lab
./vault/configure.sh                # init (first run), unseal, auth, policies; safe to re-run
export VAULT_ADDR=http://vault.lab.internal:8200
export VAULT_TOKEN=$(op read "op://$OP_VAULT/vault-lab-init/root_token")
vault status
```

Adding a secret for a new app:

1. `vault kv put -mount=secret <app>/<name> key=value`
2. A policy (read `secret/data/<app>/*`) and a role bound to the app's ServiceAccount and namespace, with `audience=vault`
3. A `VaultAuth` + `VaultStaticSecret` in `gitops/manifests/vault/`, using `gitops/manifests/vault/external-dns.yaml` as the template

**Lab-only trade-offs:** one unseal key, stored on the Vault VM for auto-unseal after reboots, and HTTP instead of TLS.

## HTTPS: Vault as the lab CA

Vault runs a two-tier PKI: `pki/` holds the **Talos Lab Root CA** (10 years) and `pki_int/` the intermediate (5 years) that signs everything. cert-manager's `ClusterIssuer lab-ca` logs in to Vault with Kubernetes auth and requests a `*.lab.internal` wildcard certificate (30 days, renewed at 20). The Gateway serves it on `:443`, and `:80` redirects to HTTPS.

Trust the root on your Mac once:

```bash
curl -s http://vault.lab.internal:8200/v1/pki/ca/pem -o ~/lab-root-ca.pem
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ~/lab-root-ca.pem
```

Check:

```bash
kubectl get clusterissuer lab-ca
kubectl -n gateway get certificate lab-wildcard
curl -sI https://grafana.lab.internal | head -1
```

New apps get HTTPS for free: add an HTTPRoute with `parentRefs: [{name: lab-gw, namespace: gateway, sectionName: https}]`.

## Logs: Loki + Alloy

Loki 3.6 runs as a single pod (`logging` namespace) with 7-day retention on a 20 GiB NFS volume. Alloy tails every pod's logs through the Kubernetes API, so it needs no host mounts and no PodSecurity exception, and it also ships cluster events. Grafana has Loki as a data source.

In Grafana, open **Explore → Loki** and try:

```logql
{namespace="argocd"}
{namespace="external-dns"} |= "Adding RR"
{job="integrations/kubernetes/eventhandler"} |= "Warning"
sum by (namespace) (count_over_time({namespace=~".+"}[5m]))
```

Labels on every line: `namespace`, `pod`, `container`, `node`, `app`.

Grafana's admin login lives in Vault (`secret/grafana/admin`) and VSO syncs it into Grafana:

```bash
vault kv get -field=admin-password -mount=secret grafana/admin
```

## Developer portal: Backstage

Backstage 1.57 runs at **https://backstage.lab.internal** from our own image (private repo `AMineer/lab-backstage`, public GHCR package `ghcr.io/amineer/lab-backstage`). Argo CD deploys it with the official chart; Postgres comes from CloudNativePG (`backstage/backstage-db`, schema-per-plugin).

The lab describes itself in [`catalog/all.yaml`](catalog/all.yaml): the `talos-lab` system, its components and resources, and their dependencies. Add an entity there and Backstage picks it up within a few minutes.

GitHub token path: 1Password item `backstage-github-token` → `vault/configure.sh` → Vault `secret/backstage/github` → VSO → `GITHUB_TOKEN` in the pod.

Roll out a new Backstage build: bump `backstage.image.tag` in `gitops/apps/backstage.yaml` to the short SHA from the CI run.

## Single sign-on: Keycloak (GitHub upstream)

Keycloak 26.8 (operator + CloudNativePG Postgres) runs at **https://keycloak.lab.internal**, realm `lab`. You sign in with GitHub; Keycloak issues OIDC tokens to every app, with a `groups` claim (`lab-admins`, `lab-viewers`) that each app maps to its own roles.

Only pre-linked accounts get in: your Keycloak user is linked to your GitHub user ID, and the GitHub broker's first-login flow is `deny-access-authenticator`, so any other GitHub account is refused instead of auto-created.

The realm, broker, groups, users, and clients are code in [`identity/`](identity/) (OpenTofu, `keycloak/keycloak` + `hashicorp/vault` providers). Each client secret is generated by Keycloak and written straight to Vault under the app's path, where VSO picks it up.

```bash
./identity/tofu.sh plan     # Keycloak admin from the cluster, Vault + GitHub creds from 1Password
./identity/tofu.sh apply
```

| App | Status | Redirect URI |
|---|---|---|
| Grafana | SSO (Admin/Viewer by group) | `/login/generic_oauth` |
| Argo CD | next | `/auth/callback` |
| Backstage | next | `/api/auth/oidc/handler/frame` |
| Vault | next | `/ui/vault/auth/oidc/oidc/callback` |

Supporting pieces: CoreDNS forwards `lab.internal` to BIND (`gitops/manifests/coredns`), and the lab root CA is published as ConfigMap `lab-ca` in namespaces whose apps call Keycloak server-side (`gitops/manifests/lab-ca`). Every app keeps its local admin login as break-glass.

## Operator secrets: 1Password

Credentials a human holds live in 1Password, never in files or shell history. Runtime secrets for workloads stay in Vault.

| 1Password item | Fields | Used by |
|---|---|---|
| `vault-lab-init` | `password` (unseal key), `root_token`, `addr` | `vault/configure.sh`, you |
| `proxmox-tofu-token` | `credential`, `hostname` | `op run --env-file=.env.op -- tofu ...` |
| `backstage-github-token` | `credential` (fine-grained PAT) | `vault/configure.sh` → Vault → Backstage |
| `github-oauth-keycloak` | `username` (client ID), `credential` (client secret) | `identity/tofu.sh` → Keycloak GitHub broker |
| `talos-lab tfstate` (document, optional) | `terraform.tfstate` backup | disaster recovery |

### Unattended runs: read-only service account

Interactive work uses the 1Password app (Touch ID, 10-minute idle window per terminal). For hands-off jobs there is a **read-only** service account, `talos-lab-readonly`, scoped to the `Local Lab` vault. Its token is in the macOS login Keychain (service `op-sa-talos-lab`), not in a file, and `scripts/op-sa.sh` exports it only for the one command it runs.

```bash
./scripts/op-sa.sh op vault list                                  # only "Local Lab"
./scripts/op-sa.sh sh -c 'cd infra && op run --env-file=.env.op -- tofu plan'
./scripts/drift-check.sh                                          # plan infra + identity, notify on drift
```

`scripts/com.talos-lab.drift-check.plist` runs the drift check daily at 07:47 via launchd. Logs are in `~/Library/Logs/talos-lab/`. Read-only means it can plan but never apply, and it cannot create or change 1Password items; `vault/configure.sh` stays interactive.

Run OpenTofu with the token injected only for that process:

```bash
cd infra
op run --env-file=.env.op -- tofu plan
```

## Day 2

| Task | How |
|---|---|
| Upgrade Talos | Bump `talos_version`, then `talosctl upgrade --nodes <ip> --image <installer image>` one node at a time |
| Upgrade Kubernetes | `talosctl upgrade-k8s --to <version> --nodes 10.10.10.21`, then bump `kubernetes_version` so a rebuild lands on the same version |
| Add a worker | Add an entry to `var.nodes`, then `tofu apply` |
| Rebuild everything | `tofu destroy && tofu apply`, then rerun `bootstrap.sh` |
| Add a platform component | Commit a new Application under `gitops/apps/` |

## Next components (from the k8s-provisioner stack)

Add one at a time and watch memory. The host has about 12 GB left over after these VMs.

1. ~~ExternalDNS + a `lab.internal` zone~~ (done)
2. ~~Ingress: Cilium Gateway API~~ (done)
3. ~~Vault + Vault Secrets Operator~~ (done; on its own VM, lab-vault)
4. ~~Keycloak~~ (done: Grafana); Argo CD, Backstage, Vault, kubectl OIDC next
5. ~~Loki~~ (done), then Tempo
6. KEDA, VPA

## Notes

- **CPU type is `x86-64-v3`, not `host`.** `host` caused TLS errors on this hybrid P/E-core CPU.
- **Ballooning is off on Talos VMs**, as Talos recommends.
- **PodSecurity:** Talos enforces `baseline` cluster-wide. Namespaces that need host access (node-exporter, log shippers, CNI agents) get `pod-security.kubernetes.io/enforce: privileged` via Argo CD `managedNamespaceMetadata`.
- **Talos 1.14 config:** patch the typed documents (`UnattendedInstallConfig`, `KubeProxyConfig`, `KubeFlannelCNIConfig`), not legacy `machine:`/`cluster:` fields. Mixing them is rejected.
- **Chart versions use ranges** (`1.20.*`, `*`) so the first sync works. Pin exact versions once it's green.
- **`.out/` holds the admin kubeconfig and talosconfig.** It's gitignored, so keep it that way. `terraform.tfstate` also contains cluster secrets: keep it local or move it to an encrypted remote backend.
