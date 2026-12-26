#!/usr/bin/env bash
# Join the Proxmox host to the tailnet and serve the guests as Tailscale
# Services from tailscale/serve.json. Run on the Proxmox host as root.
# Safe to run again: a service that already matches serve.json is not touched.
# See tailscale/README.md for the admin console side.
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

# In serve.json a tcp:// target is a plain TCP forward and an http:// target is
# HTTPS on that port. Nothing else can be served, so stop before any change.
services="$(jq -r '.services | keys[]' "$SERVE_CFG")"
unsupported="$(jq -r '.services | to_entries[] | .key as $svc | .value.endpoints | to_entries[]
  | select(.value | test("^(tcp|http)://") | not) | "\($svc) \(.key) \(.value)"' "$SERVE_CFG")"
if [ -n "$unsupported" ]; then
  echo "only tcp:// and http:// targets can be served:" >&2
  echo "$unsupported" >&2
  exit 1
fi

# `tailscale serve set-config` can't apply serve.json. It reads an http:// target
# as plain HTTP, and get-config writes http:// for an HTTPS port too. So read the
# live state from `serve status`, in the form of serve.json, and compare.
live="$(tailscale serve status --json | jq -S '
  (.Services // {}) | map_values(. as $svc | (.TCP // {}) | with_entries(
    .key as $port | {
      key: "tcp:\($port)",
      value: (
        if .value.TCPForward then "tcp://\(.value.TCPForward)"
        elif .value.HTTPS then
          ($svc.Web // {} | to_entries | map(select(.key | endswith(":\($port)"))) | first | .value.Handlers["/"].Proxy)
        else "plain http" end)
    }))')"

for svc in $services; do
  want="$(jq -S --arg s "$svc" '.services[$s].endpoints' "$SERVE_CFG")"
  have="$(jq -S --arg s "$svc" '.[$s] // {}' <<<"$live")"
  if [ "$want" = "$have" ]; then
    echo "$svc: unchanged"
  else
    # the service is down from the clear until its last endpoint is set again
    echo "$svc: setting"
    [ "$have" = "{}" ] || tailscale serve clear "$svc" >/dev/null
    while read -r port target; do
      case "$target" in
        tcp://*) tailscale serve --service="$svc" --tcp="$port" "$target" >/dev/null ;;
        *)       tailscale serve --service="$svc" --https="$port" "$target" >/dev/null ;;
      esac
    done < <(jq -r --arg s "$svc" '.services[$s].endpoints | to_entries[] | "\(.key | sub("^tcp:"; "")) \(.value)"' "$SERVE_CFG")
  fi
  tailscale serve advertise "$svc"
done

# a service that left serve.json stays until it is cleared by hand
extra="$(jq -r --slurpfile cfg "$SERVE_CFG" 'keys - ($cfg[0].services | keys) | .[]' <<<"$live")"
for svc in $extra; do
  echo "$svc is served but not in serve.json. Remove it with: tailscale serve clear $svc"
done

# Proxmox web UI on the node's own name, with a real cert
tailscale serve --bg --https=443 https+insecure://localhost:8006

tailscale serve status
