#!/usr/bin/env python3
"""Patch the lab repo for the Backstage Argo CD plugin. Run from the repo root.

Edits are anchored and idempotent: each one either applies, is already applied,
or stops the script with an error before anything is written for that file.
Nothing here touches the image tag in gitops/apps/backstage.yaml.
"""
import re, sys
from pathlib import Path

def patch(path, fn):
    p = Path(path)
    if not p.exists():
        sys.exit(f"ERROR: {path} not found (run from the repo root)")
    old = p.read_text()
    new = fn(old)
    if new == old:
        print(f"  = {path}: already applied")
    else:
        p.write_text(new)
        print(f"  + {path}: patched")

def insert_after(text, anchor, addition, marker):
    if marker in text:
        return text
    if text.count(anchor) != 1:
        sys.exit(f"ERROR: expected exactly one anchor, found {text.count(anchor)}:\n{anchor!r}")
    return text.replace(anchor, anchor + addition)

def insert_before(text, anchor, addition, marker):
    if marker in text:
        return text
    if text.count(anchor) != 1:
        sys.exit(f"ERROR: expected exactly one anchor, found {text.count(anchor)}:\n{anchor!r}")
    return text.replace(anchor, addition + anchor)

# 1. Argo CD: local account "backstage" (API key only, no login) with read access to applications.
def argocd_values(t):
    t = insert_after(t,
        "      requestedScopes: [openid, profile, email]\n",
        "    accounts.backstage: apiKey\n",
        "accounts.backstage")
    t = insert_after(t,
        "      g, lab-viewers, role:readonly\n",
        "      p, backstage, applications, get, */*, allow\n",
        "p, backstage, applications")
    return t
patch("bootstrap/argocd-values.yaml", argocd_values)

# 2. Vault: seed secret/backstage/argocd from 1Password (existing backstage policy already covers it).
SEED = '''# Backstage Argo CD plugin token (1Password -> Vault -> VSO -> pod). Read-only Argo CD account.
ARGO_OP_ITEM="${ARGO_OP_ITEM:-backstage-argocd-token}"
if ! vault kv get -mount=secret backstage/argocd >/dev/null 2>&1; then
  if op item get "$ARGO_OP_ITEM" --vault "$OP_VAULT" >/dev/null 2>&1; then
    echo "==> Copying Backstage Argo CD token from 1Password into secret/backstage/argocd"
    vault kv put -mount=secret backstage/argocd \\
      ARGOCD_AUTH_TOKEN="$(op read "op://$OP_VAULT/$ARGO_OP_ITEM/credential")" >/dev/null
  else
    echo "    (skipped) no 1Password item '$ARGO_OP_ITEM' yet; the Argo CD plugin stays empty until it exists"
  fi
fi

'''
patch("vault/configure.sh", lambda t: insert_before(
    t, 'echo "==> backstage policy + role"\n', SEED, "backstage/argocd"))

# 3. Backstage chart values: load the token Secret as env vars. Image tag is left alone.
patch("gitops/apps/backstage.yaml", lambda t: insert_after(
    t, "          - backstage-session\n", "          - backstage-argocd\n", "- backstage-argocd"))

# 4. Catalog: link each platform Component to its Argo CD Application.
APPS = {"cilium", "external-dns", "cert-manager", "vault-secrets-operator",
        "kube-prometheus-stack", "loki", "alloy", "cloudnative-pg", "backstage"}
def catalog(t):
    out, kind, name, done = [], None, None, set()
    lines = t.split("\n")
    for i, line in enumerate(lines):
        out.append(line)
        if line.startswith("kind: "):
            kind = line[6:].strip(); name = None
        elif line.startswith("  name: ") and kind == "Component":
            name = line[8:].strip()
        elif (line.startswith("    backstage.io/kubernetes-label-selector:")
              and kind == "Component" and name in APPS):
            nxt = lines[i + 1] if i + 1 < len(lines) else ""
            if not nxt.startswith("    argocd/app-name:"):
                out.append(f"    argocd/app-name: {name}")
            done.add(name)
    missing = APPS - done
    if missing:
        sys.exit(f"ERROR: no label-selector annotation found for components: {sorted(missing)}")
    return "\n".join(out)
patch("catalog/all.yaml", catalog)

print("done")
