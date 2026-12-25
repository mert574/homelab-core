#!/usr/bin/env bash
# Join the Proxmox host to the tailnet and serve the guests as Tailscale
# Services from tailscale/serve.json. Run on the Proxmox host as root.
# Idempotent. See tailscale/README.md for the admin console side.
#
# No subnet routes on purpose: the LAN subnet is the Fritz!Box default and
# collides with most other networks, and a route to vmbr1 would let the
# untrusted ai box reach the tailnet.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVE_CFG="$REPO_ROOT/tailscale/serve.json"

if ! command -v tailscale >/dev/null; then
  curl -fsSL https://tailscale.com/install.sh | sh
fi
systemctl enable --now tailscaled

# the first run prints a login URL; open it as a tailnet admin
tailscale up --hostname=proxmox --advertise-tags=tag:homelab --advertise-routes=

tailscale serve set-config --all "$SERVE_CFG"
for svc in $(jq -r '.services | keys[]' "$SERVE_CFG"); do
  tailscale serve advertise "$svc"
done

# Proxmox web UI on the node's own name, with a real cert
tailscale serve --bg --https=443 https+insecure://localhost:8006

tailscale serve status
