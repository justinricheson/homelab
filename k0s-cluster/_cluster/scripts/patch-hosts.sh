#!/usr/bin/env bash

# Patch the Debian hosts one at a time, leaving the sole controller until last.
set -euo pipefail

SSH_IDENTITY="$HOME/.ssh/k0s_cluster.pub"
SSH_OPTIONS=(-o BatchMode=yes -o ConnectTimeout=10 -i "$SSH_IDENTITY")
DEFAULT_HOSTS=(pi2 bl1 pi1)
active_node=""

usage() {
  echo "Usage: $0 [pi2] [bl1] [pi1]"
  echo "With no arguments, patches pi2, bl1, then pi1."
}

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  usage
  exit 0
fi

if [[ "$#" -eq 0 ]]; then
  hosts=("${DEFAULT_HOSTS[@]}")
else
  hosts=("$@")
fi
for node in "${hosts[@]}"; do
  case "$node" in
    pi1|pi2|bl1) ;;
    *) echo "ERROR: Unknown host: $node" >&2; usage >&2; exit 1 ;;
  esac
done

for command in kubectl ssh python3; do
  command -v "$command" >/dev/null || { echo "ERROR: $command is required." >&2; exit 1; }
done
[[ -f "$SSH_IDENTITY" ]] || { echo "ERROR: SSH public key not found: $SSH_IDENTITY" >&2; exit 1; }

on_exit() {
  if [[ -n "$active_node" ]]; then
    echo "Interrupted while patching $active_node. Inspect it before running kubectl uncordon $active_node." >&2
  fi
}
trap on_exit EXIT

unhealthy_volumes() {
  kubectl get volumes.longhorn.io -n longhorn-system -o json \
    | python3 -c 'import json,sys; print("\n".join(v["metadata"]["name"] for v in json.load(sys.stdin)["items"] if v.get("status", {}).get("robustness") != "healthy"))'
}

wait_for_storage() {
  local unhealthy attempt
  for ((attempt = 1; attempt <= 90; attempt++)); do
    if unhealthy="$(unhealthy_volumes 2>/dev/null)" && [[ -z "$unhealthy" ]]; then
      return 0
    fi
    if (( attempt % 6 == 0 )); then
      echo "Waiting for Longhorn volumes to become healthy..."
    fi
    sleep 10
  done
  echo "ERROR: Longhorn volumes did not become healthy within 15 minutes." >&2
  unhealthy_volumes >&2 || true
  return 1
}

echo "Kubernetes context: $(kubectl config current-context)"
echo "Host patch order: ${hosts[*]}"
unhealthy="$(unhealthy_volumes)"
if [[ -n "$unhealthy" ]]; then
  echo "ERROR: Longhorn volumes are not healthy; patching stopped:" >&2
  printf '%s\n' "$unhealthy" >&2
  exit 1
fi

for node in "${hosts[@]}"; do
  echo "Patching $node"
  kubectl wait --for=condition=Ready "node/$node" --timeout=2m
  if [[ "$(kubectl get node "$node" -o jsonpath='{.spec.unschedulable}')" == true ]]; then
    echo "ERROR: $node is already cordoned; inspect it before patching." >&2
    exit 1
  fi
  address="$(kubectl get node "$node" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
  boot_id="$(kubectl get node "$node" -o jsonpath='{.status.nodeInfo.bootID}')"
  [[ -n "$address" && -n "$boot_id" ]] || { echo "ERROR: Missing IP or boot ID for $node." >&2; exit 1; }
  ssh "${SSH_OPTIONS[@]}" "k0s@$address" 'command -v apt-get >/dev/null && sudo -n true'

  active_node="$node"
  kubectl drain "$node" --ignore-daemonsets --delete-emptydir-data --force \
    --grace-period=120 --timeout=10m
  ssh "${SSH_OPTIONS[@]}" "k0s@$address" \
    'sudo -n sh -c "export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get full-upgrade -y && apt-get autoremove -y"'
  echo "Rebooting $node"
  ssh "${SSH_OPTIONS[@]}" "k0s@$address" 'sudo -n shutdown -r now' || true

  restarted=0
  for ((attempt = 1; attempt <= 90; attempt++)); do
    new_boot_id="$(kubectl get node "$node" --request-timeout=5s -o jsonpath='{.status.nodeInfo.bootID}' 2>/dev/null || true)"
    if [[ -n "$new_boot_id" && "$new_boot_id" != "$boot_id" ]]; then
      restarted=1
      break
    fi
    if (( attempt % 6 == 0 )); then echo "Waiting for $node to reboot..."; fi
    sleep 10
  done
  if [[ "$restarted" -ne 1 ]]; then
    echo "ERROR: $node did not report a new boot ID within 15 minutes." >&2
    exit 1
  fi
  kubectl wait --for=condition=Ready "node/$node" --timeout=5m
  kubectl uncordon "$node"
  active_node=""
  wait_for_storage
  echo "$node is ready; Longhorn volumes are healthy."
done
