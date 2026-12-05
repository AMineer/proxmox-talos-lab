# ${{ values.name }}

${{ values.description }}

Created from the Talos lab golden path.

- **Build:** every push to `main` builds `ghcr.io/amineer/${{ values.name }}:<sha>` (GitHub Actions).
- **Deploy:** the workflow writes the new tag into `deploy/kustomization.yaml`; Argo CD syncs it.
- **URL:** https://${{ values.name }}.lab.internal
- **First deploy:** merge the PR the template opened in `proxmox-talos-lab`.
- If the pod sits in `ImagePullBackOff`, make the GHCR package public (package settings).
