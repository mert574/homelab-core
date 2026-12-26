#!/usr/bin/env bash
# The admin console side of Tailscale, done through its API.
#
#   scripts/tailscale-api.sh service knot   define the Tailscale Service svc:knot
#   scripts/tailscale-api.sh policy         send tailscale/policy.hujson
#
# `service` gives the service the ports it has in tailscale/serve.json and the
# tag tag:homelab-svc. `policy` replaces the tailnet policy with the file. Both
# print the difference to the live state (live on the left, repo on the right)
# and ask before they write. With no difference they write nothing.
#
# The API key is read from TAILSCALE_API_KEY, or from the sops env when that is
# not set. Off the Proxmox host, point SOPS_AGE_KEY_FILE at the age key first.
# The `-` in the URL means the tailnet the key belongs to, so the tailnet name
# stays out of this repo.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVE_CFG="$REPO_ROOT/tailscale/serve.json"
POLICY="$REPO_ROOT/tailscale/policy.hujson"

# shellcheck source=scripts/load-env.sh
[ -n "${TAILSCALE_API_KEY:-}" ] || TAILSCALE_API_KEY="$(. "$REPO_ROOT/scripts/load-env.sh"; printf '%s' "${TAILSCALE_API_KEY:-}")"
[ -n "$TAILSCALE_API_KEY" ] || { echo "TAILSCALE_API_KEY is not set and not in the sops env" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# api METHOD PATH [curl args] writes the response body to $tmp/body and prints
# the HTTP status. The key reaches curl on stdin, so it is never on a command line.
api() {
  local method="$1" path="$2"; shift 2
  printf 'header = "Authorization: Bearer %s"\n' "$TAILSCALE_API_KEY" |
    curl -sS --config - -X "$method" -o "$tmp/body" -w '%{http_code}' "$@" \
      "https://api.tailscale.com/api/v2/tailnet/-$path"
}
# fail MESSAGE prints the message and the last response body, then exits.
fail() { echo "$1" >&2; cat "$tmp/body" >&2; echo >&2; exit 1; }
# confirm QUESTION is true only for the answer y.
confirm() { local answer; read -r -p "$1 [y/N] " answer; [ "$answer" = y ]; }

case "${1:-} ${2:-}" in
  "service "?*)
    name="svc:$2"
    want="$(jq -S --arg s "$name" '.services[$s].endpoints | {ports: (keys | sort), tags: ["tag:homelab-svc"]}' "$SERVE_CFG")"
    code="$(api GET "/vip-services/$name")"
    case "$code" in
      200) ;;
      404) echo '{}' > "$tmp/body" ;;
      *) fail "reading $name failed with $code" ;;
    esac
    if diff <(jq -S '{ports: (.ports // [] | sort), tags}' "$tmp/body") <(echo "$want"); then
      echo "$name: unchanged"
      exit 0
    fi
    confirm "write $name as on the right?" || exit 1
    # keep what the live definition has besides ports and tags, like its comment
    jq --arg s "$name" --argjson want "$want" '. + {name: $s} + $want' "$tmp/body" > "$tmp/put"
    code="$(api PUT "/vip-services/$name" -H 'Content-Type: application/json' --data-binary @"$tmp/put")"
    [ "$code" = 200 ] || fail "writing $name failed with $code"
    echo "$name: written"
    ;;
  "policy ")
    code="$(api GET /acl -H 'Accept: application/hujson' -D "$tmp/headers")"
    [ "$code" = 200 ] || fail "reading the policy failed with $code"
    if diff "$tmp/body" "$POLICY"; then
      echo "policy: unchanged"
      exit 0
    fi
    etag="$(grep -i '^etag:' "$tmp/headers" | tr -d '\r' | cut -d' ' -f2)"
    code="$(api POST /acl/validate -H 'Content-Type: application/hujson' --data-binary @"$POLICY")"
    [ "$code" = 200 ] && jq -e 'length == 0' "$tmp/body" >/dev/null || fail "Tailscale refuses $POLICY ($code)"
    confirm "replace the live policy with $POLICY?" || exit 1
    # with If-Match the write is refused when the live policy changed since the read above
    code="$(api POST /acl -H "If-Match: $etag" -H 'Content-Type: application/hujson' --data-binary @"$POLICY")"
    [ "$code" = 200 ] || fail "writing the policy failed with $code"
    echo "policy: written"
    ;;
  *)
    echo "usage: $0 service NAME | policy" >&2
    exit 1
    ;;
esac
