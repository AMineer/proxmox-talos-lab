#!/usr/bin/env bash
# Hands-off drift check: `tofu plan` on infra/ and identity/ using the read-only
# 1Password service account. Writes a log per stack per day and raises a macOS
# notification if anything drifted or failed. Changes nothing.
#
# Exit: 0 = no drift, 1 = drift or error, 2 = setup problem
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export KUBECONFIG="$ROOT/.out/kubeconfig"
LOG_DIR="$HOME/Library/Logs/talos-lab"
mkdir -p "$LOG_DIR"

OP_SERVICE_ACCOUNT_TOKEN="$(security find-generic-password -a "$(id -un)" -s op-sa-talos-lab -w 2>/dev/null)" || {
  echo "No service-account token in Keychain (op-sa-talos-lab)"; exit 2; }
export OP_SERVICE_ACCOUNT_TOKEN

status=0
summary=""

# plan <name> <dir> <command...>  (the command must accept "plan <args>")
plan() {
  local name="$1" dir="$2"; shift 2
  local out="$LOG_DIR/$name-$(date +%F).log"
  ( cd "$dir" && "$@" plan -detailed-exitcode -input=false -no-color ) >"$out" 2>&1
  case $? in
    0) summary+="$name: no drift"$'\n' ;;
    2) summary+="$name: DRIFT - $(grep -m1 '^Plan:' "$out")"$'\n'; status=1 ;;
    *) summary+="$name: ERROR - see $out"$'\n'; status=1 ;;
  esac
}

plan infra    "$ROOT/infra"    op run --env-file=.env.op -- env PROXMOX_VE_ENDPOINT=https://10.10.10.1:8006/ tofu
plan identity "$ROOT/identity" ./tofu.sh

printf '%s' "$summary" | tee "$LOG_DIR/summary-$(date +%F).log"

if [ "$status" -ne 0 ]; then
  osascript -e "display notification \"$(printf '%s' "$summary" | tr '\n' ' ')\" with title \"Talos lab: drift check\" sound name \"Basso\"" 2>/dev/null || true
fi
exit "$status"
