# ${{ values.name }}

${{ values.description }}

Created from the Talos lab golden path.

- **Build:** every push to `main` builds `ghcr.io/amineer/${{ values.name }}:<sha>` (GitHub Actions).
- **Deploy:** the workflow writes the new tag into `deploy/kustomization.yaml`; Argo CD syncs it.
- **URL:** https://${{ values.name }}.lab.internal
- **First deploy:** merge the PR the template opened in `proxmox-talos-lab`.
- If the pod sits in `ImagePullBackOff`, make the GHCR package public (package settings).

## Monitoring

- **Metrics:** an nginx exporter sidecar exposes `:9113`; the `ServiceMonitor` in `deploy/` makes Prometheus scrape it.
- **Dashboard:** `deploy/dashboard.json` is loaded by Grafana automatically: https://grafana.lab.internal/d/svc-${{ values.name }}
- **Logs:** the dashboard's Logs panel reads Loki (`{namespace="${{ values.name }}"}`).
- Replace the sidecar if your service exposes its own `/metrics`, and edit the dashboard in Grafana, then export the JSON back into `deploy/dashboard.json`.
- **Warm-up traffic:** `deploy/warmup-job.yaml` runs once after the first deploy and sends about 8 minutes of requests through https://${{ values.name }}.lab.internal so the dashboard has data. Delete the file (and its line in `deploy/kustomization.yaml`) to turn it off.
