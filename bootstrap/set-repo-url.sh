#!/usr/bin/env bash
# One-time: stamp your Git repo URL into the GitOps manifests, then commit and push.
# Usage: ./bootstrap/set-repo-url.sh https://github.com/<you>/proxmox-talos-lab.git [main]
set -euo pipefail
URL="${1:?repo URL}"; REV="${2:-main}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
grep -rl '__GIT_REPO_URL__\|__GIT_REVISION__' "$ROOT/gitops/apps" | while read -r f; do
  sed -i.bak -e "s|__GIT_REPO_URL__|${URL}|g" -e "s|__GIT_REVISION__|${REV}|g" "$f" && rm -f "$f.bak"
  echo "updated ${f#$ROOT/}"
done
echo "Now: git add -A && git commit -m 'Set GitOps repo URL' && git push"
