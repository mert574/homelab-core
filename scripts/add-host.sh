#!/usr/bin/env bash
# Add a host to the LAN name map (nix/lan-hosts, which feeds /etc/hosts on the
# guests via inject-hosts.sh + networking.extraHosts, and Pi-hole via
# pihole-setup.sh).
#
#   ./scripts/add-host.sh vaultwarden.internal 192.168.178.112
#
# For `ssh <name>`, give the host a Tailscale Service in tailscale/serve.json and
# re-run scripts/ssh-config.sh.
set -euo pipefail

NAME="${1:?usage: add-host.sh <name> <ip>}"
IP="${2:?usage: add-host.sh <name> <ip>}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOSTS="$REPO_ROOT/nix/lan-hosts"

if grep -qE "[[:space:]]${NAME}([[:space:]]|\$)" "$HOSTS"; then
  echo "$NAME already in $HOSTS"
else
  printf '%s  %s\n' "$IP" "$NAME" >> "$HOSTS"
  echo "added to nix/lan-hosts: $IP $NAME"
fi

echo "done. commit + push nix/lan-hosts, then re-run inject-hosts.sh / pihole-setup.sh on the host."
