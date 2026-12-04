#!/usr/bin/env bash
# Run one command as the read-only 1Password service account (no Touch ID).
# The token lives in the macOS login Keychain, never in a file or your shell history,
# and is exported only for the duration of this command.
#
#   ./scripts/op-sa.sh op vault list
#   ./scripts/op-sa.sh sh -c 'cd infra && op run --env-file=.env.op -- tofu plan'
set -euo pipefail
OP_SERVICE_ACCOUNT_TOKEN="$(security find-generic-password -a "$(id -un)" -s op-sa-talos-lab -w 2>/dev/null)" || {
  echo "No service-account token in Keychain (service: op-sa-talos-lab). See README > Unattended runs." >&2
  exit 2
}
export OP_SERVICE_ACCOUNT_TOKEN
exec "$@"
