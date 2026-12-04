#!/usr/bin/env bash
# Day-0 bootstrap after `tofu apply`: Cilium (nodes go Ready), then Argo CD,
# then hand everything else to GitOps.
#
# Usage: GIT_REPO_URL=https://github.com/<you>/proxmox-talos-lab.git ./bootstrap/bootstrap.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export KUBECONFIG="${KUBECONFIG:-$ROOT/.out/kubeconfig}"
GIT_REPO_URL="${GIT_REPO_URL:?set GIT_REPO_URL to the clone URL of this repo}"
GIT_REVISION="${GIT_REVISION:-main}"

if grep -rq '__GIT_REPO_URL__' "$ROOT/gitops/apps"; then
  echo "gitops/apps still has placeholders: run ./bootstrap/set-repo-url.sh <url> and push first"; exit 1
fi

for bin in kubectl helm; do
  command -v "$bin" >/dev/null || { echo "missing: $bin"; exit 1; }
done

echo "==> Cilium"
helm repo add cilium https://helm.cilium.io >/dev/null
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo update >/dev/null
helm upgrade --install cilium cilium/cilium \
  --namespace kube-system \
  --values "$ROOT/bootstrap/cilium-values.yaml" \
  --wait --timeout 10m

echo "==> Waiting for nodes"
kubectl wait --for=condition=Ready nodes --all --timeout=10m

echo "==> Argo CD"
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  --values "$ROOT/bootstrap/argocd-values.yaml" \
  --wait --timeout 10m

echo "==> Root app (app-of-apps)"
sed -e "s|__GIT_REPO_URL__|${GIT_REPO_URL}|g" -e "s|__GIT_REVISION__|${GIT_REVISION}|g" \
  "$ROOT/gitops/root-app.yaml" | kubectl apply -f -

echo
echo "Argo CD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
echo "UI: kubectl -n argocd port-forward svc/argocd-server 8080:80  ->  http://localhost:8080"
